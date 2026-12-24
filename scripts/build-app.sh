#!/bin/sh
# Builds build/Kanban.app for macOS (universal) in release mode; with "ios" as argument, build/Kanban.ipa.
# VERSION=1.2.3 sets the app's version.
# The Mac app is signed ad hoc. The .ipa is not signed at all: tools like AltStore or Sideloadly do that
# with your Apple Account when they install it.
set -eu
cd "$(dirname "$0")/.."

build() {
    xcodebuild build -project Kanban.xcodeproj -scheme Kanban -configuration Release \
        -derivedDataPath build/derived ${VERSION:+MARKETING_VERSION="$VERSION"} -quiet "$@"
}

if [ "${1:-mac}" = ios ]; then
    build -destination "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO
    rm -rf build/ipa build/Kanban.ipa
    mkdir -p build/ipa/Payload
    ditto build/derived/Build/Products/Release-iphoneos/Kanban.app build/ipa/Payload/Kanban.app
    ditto -c -k --keepParent build/ipa/Payload build/Kanban.ipa
    echo "Built build/Kanban.ipa"
else
    build -destination "generic/platform=macOS"
    rm -rf build/Kanban.app
    ditto build/derived/Build/Products/Release/Kanban.app build/Kanban.app
    echo "Built build/Kanban.app ($(lipo -archs build/Kanban.app/Contents/MacOS/Kanban))"
fi
