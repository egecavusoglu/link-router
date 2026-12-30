#!/bin/bash
# Tests, builds, signs and installs Link Router into ~/Applications using xcodebuild.
# Xcode doesn't need to be open. Output is also saved to build.log.
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee build.log) 2>&1
trap 'echo "BUILD FAILED at line $LINENO"' ERR

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
sw_vers -productVersion
xcodebuild -version

XCODE=(xcodebuild -project LinkRouter.xcodeproj -scheme LinkRouter
       -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath .xcode-build/DerivedData -quiet)
"${XCODE[@]}" test
echo "TESTS OK"
"${XCODE[@]}" -configuration Release build

BUILT=".xcode-build/Release/Link Router.app"
APP="$HOME/Applications/Link Router.app"
pkill -x LinkRouter || true
mkdir -p "$HOME/Applications"
rm -rf "$APP"
ditto "$BUILT" "$APP"

# A real identity keeps the Automation permission across rebuilds; ad-hoc signing makes macOS ask again.
IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}' || true)"
codesign --force --sign "${IDENTITY:--}" "$APP"

# Register only the installed copy, so macOS doesn't send links to a build folder.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for copy in "$BUILT" "dist/Link Router.app"; do
    [[ -d "$copy" ]] && "$LSREGISTER" -u "$PWD/$copy" || true
done
"$LSREGISTER" -f "$APP"
open "$APP"
echo "BUILD OK: installed $APP"
