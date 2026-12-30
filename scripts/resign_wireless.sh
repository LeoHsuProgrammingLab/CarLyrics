#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# Rebuilds, re-signs (7-day Personal Team), and installs CarLyrics onto your paired iPhone
# over USB or Wi-Fi, then shows a macOS notification with the result.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DERIVED_DATA="/tmp/CarLyricsDerivedData"
DEVICES_JSON="/tmp/carlyrics_devices.json"

notify() {
  local title="$1"
  local msg="$2"
  osascript -e "display notification \"${msg}\" with title \"${title}\"" >/dev/null 2>&1 || true
}

if ! command -v xcodebuild >/dev/null 2>&1; then
  notify "CarLyrics Re-Sign Failed" "xcodebuild not found. Open Xcode once to finish setup."
  echo "ERROR: xcodebuild not found."
  exit 1
fi

echo "[$(date)] 1/3 Discovering paired iPhone..."
xcrun devicectl list devices --json-output "${DEVICES_JSON}" >/dev/null

DEVICE_INFO="$(python3 - "${DEVICES_JSON}" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
devices = data.get("result", {}).get("devices", [])
candidates = []
for d in devices:
    hw = d.get("hardwareProperties", {})
    if hw.get("platform") != "iOS" or hw.get("deviceType") != "iPhone":
        continue
    conn = d.get("connectionProperties", {})
    pairing = conn.get("pairingState", "")
    tunnel = conn.get("tunnelState", "")
    name = d.get("deviceProperties", {}).get("name", "iPhone")
    udid = hw.get("udid", "")
    cid = d.get("identifier", "")
    if udid and cid:
        score = (2 if tunnel == "connected" else 0) + (1 if pairing == "paired" else 0)
        candidates.append((score, name, udid, cid))
if not candidates:
    sys.exit(1)
candidates.sort(reverse=True)
_, name, udid, cid = candidates[0]
print(f"{name}\t{udid}\t{cid}")
PY
)" || {
  notify "CarLyrics Re-Sign Needs iPhone" "iPhone 13 not reachable. Connect to same Wi-Fi or USB and re-run."
  echo "ERROR: No paired iPhone detected over USB or Wi-Fi."
  exit 1
}

IFS=$'\t' read -r DEVICE_NAME HW_UDID COREDEVICE_ID <<< "${DEVICE_INFO}"
echo "[$(date)]     Target device: ${DEVICE_NAME} (${HW_UDID})"

echo "[$(date)] 2/3 Building & re-signing CarLyrics..."
if ! xcodebuild \
  -project "${PROJECT_DIR}/CarLyrics.xcodeproj" \
  -scheme CarLyrics \
  -configuration Debug \
  -destination "id=${HW_UDID}" \
  -derivedDataPath "${DERIVED_DATA}" \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  build; then
  notify "CarLyrics Build Failed" "Check /tmp/carlyrics_weekly_resign.log for details."
  exit 1
fi

APP_PATH="${DERIVED_DATA}/Build/Products/Debug-iphoneos/CarLyrics.app"
if [[ ! -d "${APP_PATH}" ]]; then
  notify "CarLyrics Build Failed" "Built CarLyrics.app was not found."
  exit 1
fi

echo "[$(date)] 3/3 Installing refreshed CarLyrics.app onto ${DEVICE_NAME}..."
if ! xcrun devicectl device install app --device "${COREDEVICE_ID}" "${APP_PATH}"; then
  notify "CarLyrics Install Failed" "Unlock ${DEVICE_NAME} or connect via USB/Wi-Fi and retry."
  exit 1
fi

notify "CarLyrics Refreshed!" "Re-signed & installed on ${DEVICE_NAME} for another 7 days."
echo "[$(date)] Done! CarLyrics refreshed on ${DEVICE_NAME} for another 7 days."
