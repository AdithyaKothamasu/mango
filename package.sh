#!/bin/bash
# Builds Mango.dmg — a drag-to-Applications installer.
#
# Two outcomes, depending on what is installed on this Mac:
#
# Notarized: a "Developer ID Application" certificate is in the keychain and a
#   notarytool profile is stored (default name "mango-notary", override with
#   NOTARY_PROFILE). The app is signed with the hardened runtime, sent to Apple's
#   notary service, and the ticket is stapled to both the app and the DMG, so
#   Gatekeeper opens it with no warning, even offline. One-time setup:
#
#     xcrun notarytool store-credentials mango-notary \
#       --apple-id <apple id> --team-id <team id> --password <app-specific password>
#
# Ad-hoc: no Developer ID certificate. Gatekeeper warns on first launch and the
#   user has to approve it in Privacy & Security.
set -e
cd "$(dirname "$0")"

VERSION="${1:-1.0}"
STAGE="$(mktemp -d)"
DMG="Mango-$VERSION.dmg"
NOTARY_PROFILE="${NOTARY_PROFILE:-mango-notary}"

DEVID=$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/')

NOTARIZE=0
if [ -n "$DEVID" ]; then
  if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    NOTARIZE=1
  else
    echo "error: found '$DEVID' but no notarytool profile named '$NOTARY_PROFILE'." >&2
    echo "Store one with: xcrun notarytool store-credentials $NOTARY_PROFILE ..." >&2
    exit 1
  fi
fi

notarize() {
  # Submits a file and waits; on rejection prints Apple's log and stops.
  local file="$1" out id
  out=$(xcrun notarytool submit "$file" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1) || true
  echo "$out"
  if ! echo "$out" | grep -q "status: Accepted"; then
    id=$(echo "$out" | awk '/^  id:/ {print $2; exit}')
    [ -n "$id" ] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE"
    echo "error: notarization of $file was not accepted" >&2
    exit 1
  fi
}

# Build only; do not touch the installed copy or the running app.
# --dist signs with Developer ID when available, otherwise ad-hoc. Never the
# Development certificate: it only validates on the developer's own provisioned
# Macs and is killed at launch on anyone else's.
./build.sh --no-install --dist

if [ "$NOTARIZE" = 1 ]; then
  # Notarize the app on its own first so its ticket can be stapled into the
  # bundle. Users drag it out of the DMG, and a stapled app passes Gatekeeper
  # without needing to reach Apple.
  ZIP="$STAGE/Mango.zip"
  ditto -c -k --keepParent Mango.app "$ZIP"
  echo "notarizing Mango.app (usually a few minutes)..."
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple Mango.app
fi

# ditto preserves the code signature; cp -R can break the seal.
ditto Mango.app "$STAGE/Mango.app"
ln -s /Applications "$STAGE/Applications"

# Short install note travels with the disk image.
if [ "$NOTARIZE" = 1 ]; then
  OPEN_STEP='2. Open it. macOS asks once whether to open an app downloaded
   from the internet; click Open.'
else
  OPEN_STEP='2. Open it. macOS will refuse the first time and may warn about malware.
   This build is not notarised, which is why -- there is nothing to
   download or scan, macOS simply cannot verify an app it has not seen.

   To allow it:
     System Settings -> Privacy & Security
     scroll to Security, find the message about Mango,
     click "Open Anyway", then confirm.

   If that option is not there, right-click Mango in Applications,
   choose Open, then Open again in the dialog.'
fi

cat > "$STAGE/READ ME FIRST.txt" <<NOTE
Installing Mango
================

1. Drag Mango.app onto the Applications folder.

$OPEN_STEP

3. A short setup window opens. Grant Accessibility permission when asked. This is what lets the
   brightness and volume keys work:
     System Settings -> Privacy & Security -> Accessibility -> enable Mango

Mango lives in the menu bar, not the Dock -- look for the mango icon at
the top right. Click it for the controls; the Options button there shows
the version, checks for updates and lists what Mango sees of your monitor.

If the monitor's brightness does not respond, turn on "DDC/CI" in the
monitor's own on-screen menu (often under General or System settings).

Requires an Apple Silicon Mac (M1 or later) running macOS 14 or later.
Intel Macs are not supported: the display control path does not exist there.
NOTE

rm -f "$DMG"
hdiutil create -volname "Mango" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

if [ "$NOTARIZE" = 1 ]; then
  codesign --force --timestamp --sign "$DEVID" "$DMG"
  echo "notarizing $DMG..."
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
  spctl --assess --type execute -v Mango.app
  echo "built $DMG (notarized and stapled)"
else
  echo "built $DMG (ad-hoc, not notarized)"
fi
