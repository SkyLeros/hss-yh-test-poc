#!/usr/bin/env bash
# FIM PoC against a real system file (harmless edits)
# Default target: /etc/motd
# Usage: sudo bash fim_realfile_poc.sh [/path/to/real/file] [--perm] [--keep]
#   --perm : also performs a temporary permission change (restores it)
#   --keep : do NOT auto-restore the file; prints restore commands instead
#
# Safety: lab VM strongly recommended. Avoid sensitive files like /etc/shadow, /etc/sudoers.

set -Eeuo pipefail

TARGET="${1:-/etc/motd}"
DO_PERM_CHANGE="no"
KEEP_CHANGES="no"
for arg in "$@"; do
  [[ "$arg" == "--perm" ]] && DO_PERM_CHANGE="yes"
  [[ "$arg" == "--keep" ]] && KEEP_CHANGES="yes"
done

if [[ $EUID -ne 0 ]]; then
  echo "[!] Please run as root: sudo $0 [file] [--perm] [--keep]"
  exit 1
fi

# Block obviously dangerous targets
case "$TARGET" in
  "/etc/shadow"|"/etc/gshadow"|"/etc/sudoers")
    echo "[!] Refusing to modify $TARGET . Choose a safer file like /etc/motd, /etc/issue, or /etc/hosts."
    exit 1
    ;;
esac

if [[ ! -f "$TARGET" ]]; then
  echo "[!] File not found: $TARGET"
  exit 1
fi

TS="$(date +%Y%m%d_%H%M%S)"
BKDIR="/root/hss-fim-backups"
mkdir -p "$BKDIR"
BKP="$BKDIR/$(basename "$TARGET").${TS}.bak"

echo "[*] HSS FIM PoC against: $TARGET"
echo "[*] Backup: $BKP"
cp -a "$TARGET" "$BKP"

# Capture original meta
ORIG_MODE="$(stat -c '%a' "$TARGET")"
ORIG_OWNER="$(stat -c '%U' "$TARGET")"
ORIG_GROUP="$(stat -c '%G' "$TARGET")"
ORIG_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"

echo "[*] Original -> mode:$ORIG_MODE owner:$ORIG_OWNER group:$ORIG_GROUP sha256:$ORIG_SHA"

# --- Test A: content modification (harmless comment append) ---
echo "# HSS_FIM_POC $(date -u '+%Y-%m-%dT%H:%M:%SZ') — harmless comment" >> "$TARGET"
NEW_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"
echo "[*] Appended harmless comment; new sha256:$NEW_SHA"
echo ">>> EXPECT IN HSS: 'File content modified' for $TARGET"

# --- Test B: optional permission change ---
if [[ "$DO_PERM_CHANGE" == "yes" ]]; then
  echo "[*] Performing temporary permission change..."
  # Choose a safe temporary mode different from original
  TMP_MODE="0640"
  if [[ "$ORIG_MODE" == "640" || "$ORIG_MODE" == "0640" ]]; then
    TMP_MODE="0644"
  fi
  chmod "$TMP_MODE" "$TARGET"
  CUR_MODE="$(stat -c '%a' "$TARGET")"
  echo "[*] Current mode: $CUR_MODE"
  echo ">>> EXPECT IN HSS: 'Permission changed' for $TARGET"
fi

if [[ "$KEEP_CHANGES" == "yes" ]]; then
  cat <<EOF

[!] You used --keep. Not restoring automatically.
Restore manually with:
  cp -a "$BKP" "$TARGET"
  chmod $ORIG_MODE "$TARGET"
  chown "$ORIG_OWNER":"$ORIG_GROUP" "$TARGET"

Backup is at: $BKP
EOF
  exit 0
fi

# --- Restore original state ---
echo "[*] Restoring original file from backup..."
cp -a "$BKP" "$TARGET"
chmod "$ORIG_MODE" "$TARGET"
chown "$ORIG_OWNER":"$ORIG_GROUP" "$TARGET"

FINAL_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"
echo "[*] Restored. Final sha256:$FINAL_SHA (should match original: $ORIG_SHA)"
if [[ "$FINAL_SHA" != "$ORIG_SHA" ]]; then
  echo "[!] WARNING: final hash differs from original."
fi

echo ""
echo "Done. Evidence to capture in HSS:"
echo " - Events list filtered to host + timeframe"
echo " - Event details for: content modification $( [[ "$DO_PERM_CHANGE" == "yes" ]] && echo "and permission change" )"
echo "Backup kept at: $BKP"
