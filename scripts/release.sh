#!/bin/bash
# Builds Tympan for distribution: a Release build signed with a Developer ID certificate, in a
# signed disk image.
#
#   scripts/release.sh                      build, sign, make dist/Tympan-<version>.dmg
#   scripts/release.sh --notarize PROFILE   also send the image to Apple's notary service and
#                                           staple the ticket
#
# PROFILE is a keychain profile made once with:
#   xcrun notarytool store-credentials PROFILE --apple-id ... --team-id ...
#
# Without --notarize nothing is sent to Apple, and Gatekeeper warns on other Macs.
# The signing identity is found in the keychain; TYMPAN_SIGN_IDENTITY overrides it.
set -euo pipefail
cd "$(dirname "$0")/.."

profile=""
case "${1:-}" in
  "") ;;
  --notarize)
    profile="${2:?usage: scripts/release.sh [--notarize PROFILE]}"
    ;;
  *)
    echo "usage: scripts/release.sh [--notarize PROFILE]" >&2
    exit 2
    ;;
esac

identity="${TYMPAN_SIGN_IDENTITY:-$(security find-identity -v -p codesigning \
  | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)}"
if [ -z "$identity" ]; then
  echo "No Developer ID Application certificate in the keychain." >&2
  exit 1
fi
team="$(echo "$identity" | sed -n 's/.*(\([A-Z0-9]*\))$/\1/p')"

# The build number is the date and time of the commit being built, in UTC: it grows with every
# release and the same commit always gives the same number.
number="$(TZ=UTC git log -1 --date=format-local:%Y%m%d.%H%M --format=%cd)"

build=.build/release
app="$build/Build/Products/Release/Tympan.app"

xcodegen generate >/dev/null
# The timestamp and the absence of the debugging entitlement are what notarization requires.
xcodebuild -project Tympan.xcodeproj -scheme Tympan -configuration Release \
  -destination "platform=macOS,arch=arm64" -derivedDataPath "$build" -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" \
  CURRENT_PROJECT_VERSION="$number" \
  OTHER_CODE_SIGN_FLAGS=--timestamp CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  clean build 2>&1 | grep -E "error:|warning: " | grep -v appintentsmetadataprocessor || true
[ -d "$app" ] || { echo "The build failed." >&2; exit 1; }

codesign --verify --deep --strict "$app"
if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q get-task-allow; then
  echo "The app carries the debugging entitlement." >&2
  exit 1
fi

version="$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")"
image="dist/Tympan-$version.dmg"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/Tympan.app"
ln -s /Applications "$staging/Applications"

mkdir -p dist
rm -f "$image"
hdiutil create -quiet -volname "Tympan $version" -srcfolder "$staging" -fs HFS+ \
  -format UDZO "$image"
codesign --sign "$identity" --timestamp "$image"

if [ -n "$profile" ]; then
  xcrun notarytool submit "$image" --keychain-profile "$profile" --wait
  xcrun stapler staple "$image"
  spctl --assess --type open --context context:primary-signature --verbose "$image"
  echo "Notarized: $image"
else
  echo "Signed, not notarized: $image"
fi
