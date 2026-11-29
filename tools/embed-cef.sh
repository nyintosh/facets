#!/bin/sh
# Xcode build phase: copies the Chromium Embedded Framework into Facets.app and signs it with the app's identity.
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
# The build's own signing flags too, so a release build's secure timestamp reaches CEF as notarization requires.
for library in "$DESTINATION/Libraries/"*.dylib; do
  codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} "$library"
done
codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} "$DESTINATION"
