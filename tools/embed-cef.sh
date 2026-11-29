#!/bin/sh
# Xcode build phase: copies the Chromium Embedded Framework into Facets.app with its licences and signs it with the app's identity.
# CEF's framework keeps its Info.plist in Resources, which Xcode's own Embed Frameworks phase doesn't accept.
set -eu

SOURCE="$SRCROOT/Vendor/CEF/Release/Chromium Embedded Framework.framework"
DESTINATION="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/Chromium Embedded Framework.framework"

if [ ! -d "$SOURCE" ]; then
  echo "error: CEF is missing. Run tools/fetch-cef.sh first."
  exit 1
fi

rm -rf "$DESTINATION"
mkdir -p "$(dirname "$DESTINATION")"
ditto "$SOURCE" "$DESTINATION"
# CEF's licence and Chromium's credits go with the binaries they cover.
cp "$SRCROOT/Vendor/CEF/LICENSE.txt" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/CEF-LICENSE.txt"
cp "$SRCROOT/Vendor/CEF/CREDITS.html" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Chromium-CREDITS.html"
# The build's own signing flags too, so a release build's secure timestamp reaches CEF as notarization requires.
for library in "$DESTINATION/Libraries/"*.dylib; do
  codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} "$library"
done
codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} "$DESTINATION"
