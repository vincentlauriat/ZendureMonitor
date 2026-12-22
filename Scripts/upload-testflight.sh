#!/usr/bin/env bash
# Archive the iPhone app and upload it to TestFlight (internal testing only) with an
# App Store Connect API key, so the upload does not depend on the Apple account in Xcode.
#
# Usage: Scripts/upload-testflight.sh             archive the working copy, then upload
#        Scripts/upload-testflight.sh <xcarchive> upload an existing archive
#        Scripts/upload-testflight.sh --check     only check that the key is accepted
#
# The key is described by ~/.config/appstoreconnect/api-key.env (chmod 600), never by the repo:
#   ASC_KEY_ID=…  ASC_ISSUER_ID=…  ASC_KEY_PATH=/path/to/AuthKey_….p8
# It needs the Admin role: signing for the App Store is refused to lesser keys, the
# notarization key included. Raise phoneVersion / CURRENT_PROJECT_VERSION in project.yml
# before each upload: Apple refuses a build number it already has.
set -euo pipefail

TEAM_ID=KFLACS69T9
ENV_FILE="${ASC_ENV_FILE:-$HOME/.config/appstoreconnect/api-key.env}"
cd "$(dirname "$0")/.."

[ -f "$ENV_FILE" ] || { echo "✗ $ENV_FILE is missing (see the top of this script)" >&2; exit 1; }
. "$ENV_FILE"
: "${ASC_KEY_ID:?missing in $ENV_FILE}" "${ASC_ISSUER_ID:?missing in $ENV_FILE}" "${ASC_KEY_PATH:?missing in $ENV_FILE}"
KEY="${ASC_KEY_PATH/#\~/$HOME}"
[ -r "$KEY" ] || { echo "✗ Key file not readable: $KEY" >&2; exit 1; }
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

if [ "${1:-}" = "--check" ]; then
  xcrun notarytool history --key "$KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >/dev/null
  echo "✓ App Store Connect accepts the key (its role is only tested by an upload)"
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zendure-testflight.XXXXXX")"
trap 'rm -rf "${WORK:?}/dd"' EXIT   # build products only; the logs stay
ARCHIVE="${1:-}"
if [ -z "$ARCHIVE" ]; then
  [ -z "$(git status --porcelain)" ] || { echo "✗ Uncommitted changes: commit before uploading" >&2; exit 1; }
  # In Xcode's own folder: the archive shows up in the Organizer, with its symbols.
  ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%F)/ZendurePhone-$(date +%H%M%S).xcarchive"
  xcodegen generate --quiet
  echo "→ Archiving (log: $WORK/archive.log)"
  xcodebuild -project ZendureMonitor.xcodeproj -scheme ZendureMonitorPhone -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath "$WORK/dd" \
    "${AUTH[@]}" archive >"$WORK/archive.log" 2>&1 || {
      grep -E 'error:' "$WORK/archive.log" >&2 || true
      echo "✗ Archive failed (log: $WORK/archive.log)" >&2; exit 1; }
fi

INFO="$ARCHIVE/Products/Applications/ZendureMonitorPhone.app/Info.plist"
[ -f "$INFO" ] || { echo "✗ Not an archive of the iPhone app: $ARCHIVE" >&2; exit 1; }
echo "→ Uploading $(plutil -extract CFBundleShortVersionString raw "$INFO") ($(plutil -extract CFBundleVersion raw "$INFO"))"
cat >"$WORK/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
PLIST
if xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$WORK/export.plist" \
     -exportPath "$WORK/export" "${AUTH[@]}" >"$WORK/upload.log" 2>&1 && grep -q 'EXPORT SUCCEEDED' "$WORK/upload.log"; then
  echo "✓ Uploaded; Apple processes it for a few minutes before TestFlight offers it"
else
  grep -A1 -E 'error:' "$WORK/upload.log" >&2 || true
  echo "✗ Upload failed (log: $WORK/upload.log)" >&2
  exit 1
fi
