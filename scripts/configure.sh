#!/usr/bin/env bash
set -euo pipefail

# Usage:
#   ./scripts/configure.sh com.yourname.carlyrics [OPTIONAL_SPOTIFY_CLIENT_ID]

BUNDLE_PREFIX="${1:-com.leohsuith.carlyrics}"
SPOTIFY_CLIENT_ID="${2:-}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

python3 "${SCRIPT_DIR}/generate_xcodeproj.py" "${BUNDLE_PREFIX}"

if [[ -n "${SPOTIFY_CLIENT_ID}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :SpotifyClientID ${SPOTIFY_CLIENT_ID}" "${ROOT_DIR}/CarLyrics/Info.plist"
  echo "Configured SpotifyClientID in CarLyrics/Info.plist"
fi

echo "Done! Next step: open CarLyrics.xcodeproj in Xcode, select your Personal Team on both targets, and press Cmd+R."
