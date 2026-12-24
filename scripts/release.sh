#!/bin/bash
# Builds Tympan for distribution: a Release build signed with a Developer ID certificate, in a
# signed disk image, with everything a release needs beside it.
#
#   scripts/release.sh                      build, sign, fill dist/
#   scripts/release.sh --notarize PROFILE   also send the image to Apple's notary service and
#                                           staple the ticket
#   scripts/release.sh --notarize PROFILE --site DIR
#                                           also copy latest.json into the website's folder
#   scripts/release.sh --notarize PROFILE --publish
#                                           also create the GitHub release v<version>
#
# dist/ receives:
#   Tympan-<version>.dmg   the disk image
#   Tympan.dmg             the same image under the name the website's permanent link expects
#   latest.json            version, build, date, size, checksum, address and where the notes
#                          are, for the website
#   Tympan-<version>.dSYM.zip   the names of the app's functions, to read a crash report of this
#                          version; kept here, never published
#
# PROFILE is a keychain profile made once with:
#   xcrun notarytool store-credentials PROFILE --apple-id ... --team-id ...
#
# Without --notarize nothing is sent to Apple, and Gatekeeper warns on other Macs.
# --publish needs --notarize, a clean working tree and a commit that is origin/main; it refuses
# a version that already has a release. Nothing is committed or pushed by this script.
# The signing identity is found in the keychain; TYMPAN_SIGN_IDENTITY overrides it.
set -euo pipefail
cd "$(dirname "$0")/.."

usage="usage: scripts/release.sh [--notarize PROFILE] [--site DIR] [--publish]"
repository="GurYN/tympan"
profile=""
site=""
publish=""
while [ $# -gt 0 ]; do
  case "$1" in
    --notarize)
      profile="${2:?$usage}"
      shift 2
      ;;
    --site)
      site="${2:?$usage}"
      shift 2
      ;;
    --publish)
      publish=yes
      shift
      ;;
    *)
      echo "$usage" >&2
      exit 2
      ;;
  esac
done

if [ -n "$site" ] && [ ! -f "$site/latest.json" ]; then
  echo "No latest.json in $site: not the website's folder." >&2
  exit 2
fi

# What can refuse a publication is checked before the minutes of building and notarizing.
if [ -n "$publish" ]; then
  [ -n "$profile" ] || { echo "--publish needs --notarize: only a notarized image is released." >&2; exit 2; }
  [ -z "$(git status --porcelain)" ] || { echo "The working tree has changes." >&2; exit 1; }
  git fetch --quiet origin main
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" ] \
    || { echo "The commit to release is not origin/main." >&2; exit 1; }
  planned="$(sed -n 's/^MARKETING_VERSION *= *//p' App/Config/Base.xcconfig)"
  if gh release view "v$planned" --repo "$repository" >/dev/null 2>&1; then
    echo "Version $planned already has a release: raise MARKETING_VERSION first." >&2
    exit 1
  fi
fi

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

# A build that fails must not leave the app of an earlier release to be signed in its place.
rm -rf "$app"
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
wanted="$(sed -n 's/^MARKETING_VERSION *= *//p' App/Config/Base.xcconfig)"
[ "$version" = "$wanted" ] \
  || { echo "The app built is version $version, not $wanted." >&2; exit 1; }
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
  state="Notarized"
else
  state="Signed, not notarized"
fi

# The app is stripped of the names of its functions: they are kept beside the image, since a
# crash report of this version cannot be read without them.
symbols="$build/Build/Products/Release/Tympan.app.dSYM"
[ -d "$symbols" ] || { echo "No dSYM beside the app." >&2; exit 1; }
rm -f "dist/Tympan-$version.dSYM.zip"
ditto -c -k --keepParent "$symbols" "dist/Tympan-$version.dSYM.zip"

# The image under its permanent name, and what the website says about it.
cp "$image" dist/Tympan.dmg
size="$(stat -f %z dist/Tympan.dmg)"
checksum="$(shasum -a 256 dist/Tympan.dmg | cut -d' ' -f1)"
system="$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" "$app/Contents/Info.plist")"
cat >dist/latest.json <<EOF
{
  "version": "$version",
  "build": "$number",
  "date": "$(TZ=UTC git log -1 --date=format-local:%Y-%m-%d --format=%cd)",
  "minimumSystem": "macOS ${system%%.*}",
  "architecture": "Apple silicon",
  "size": $size,
  "sha256": "$checksum",
  "url": "https://github.com/$repository/releases/latest/download/Tympan.dmg",
  "notes": "https://github.com/$repository/releases/tag/v$version"
}
EOF

echo "$state: $image (build $number)"
echo "Also in dist/: Tympan.dmg, latest.json, Tympan-$version.dSYM.zip"

if [ -n "$site" ]; then
  cp dist/latest.json "$site/latest.json"
  echo "Copied latest.json to $site: commit and push it there once the release is public."
fi

if [ -n "$publish" ]; then
  notes="$staging/notes.md"
  cat >"$notes" <<EOF
## Install

1. Download \`Tympan.dmg\` below.
2. Open it and drag Tympan to Applications, replacing an earlier version.
3. Launch Tympan.

Tympan needs a Mac with Apple silicon, on macOS ${system%%.*} or later. The disk image is signed and
notarized by Apple.

Build $number

SHA-256 of \`Tympan.dmg\`: \`$checksum\`
EOF
  gh release create "v$version" dist/Tympan.dmg --repo "$repository" --target main \
    --title "Tympan $version" --notes-file "$notes" --generate-notes --latest
fi
