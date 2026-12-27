#!/bin/bash
# 署名なしの ipa を build/ に作る。署名は AltStore が端末に入れるときに行う
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build
xcodebuild -project WebClassMobile.xcodeproj -scheme WebClassMobile -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/dd \
  CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-1}" \
  PUSH_SERVER= PUSH_KEY= CODE_SIGN_ENTITLEMENTS= DEVELOPMENT_TEAM= DEPLOYMENT_POSTPROCESSING=YES build
app=build/dd/Build/Products/Release-iphoneos/WebClassMobile.app
test -f "$app/WebClassMobile"
mkdir -p build/Payload
cp -R "$app" build/Payload/
(cd build && zip -qry WebClassMobile.ipa Payload && rm -rf Payload)
ls -l build/WebClassMobile.ipa
