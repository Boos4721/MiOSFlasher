#!/bin/bash
# Shared macOS CI build: unsigned + adhoc-hotspot IPA (GitHub/Codemagic/CircleCI).
set -euo pipefail
cd "$(dirname "$0")/.."
APP_VERSION="$(awk -F'"' '/MARKETING_VERSION:/{print $2; exit}' project.yml)"
BUILD_NUMBER="$(awk -F'"' '/CURRENT_PROJECT_VERSION:/{print $2; exit}' project.yml)"
echo "MiOSFlasher ${APP_VERSION} build${BUILD_NUMBER}"
xcodebuild -version; swift --version
python3 .github/scripts/upstream_assets.py fetch --manifest assets.json \
  --assets-dir App/Resources \
  --fixtures-dir Packages/MiOSFlasherCore/Tests/MiOSFlasherCoreTests/Fixtures
if command -v node >/dev/null 2>&1; then node scripts/test-native-gfx-colors.js; fi
command -v xcodegen >/dev/null 2>&1 || brew install xcodegen
xcodegen --version
( cd Packages/MiOSFlasherCore && swift test --parallel 2>&1 | tee /tmp/swift-test.log
  ! grep -q "Test skipped -" /tmp/swift-test.log )
xcodegen generate
build_app() { # scheme config derived
  xcodebuild -project MiOSFlasher.xcodeproj -scheme "$1" -configuration "$2" \
    -sdk iphoneos -derivedDataPath "$3" CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build
}
build_app MiOSFlasher Release build
build_app MiOSFlasher-Hotspot Hotspot build-hotspot
rm -rf out adhoc-hotspot && mkdir -p out/Payload adhoc-hotspot/Payload
cp -R "$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -n1)" out/Payload/
cp -R "$(find build-hotspot/Build/Products/Hotspot-iphoneos -maxdepth 1 -name '*.app' | head -n1)" adhoc-hotspot/Payload/
for d in out adhoc-hotspot; do
  xcrun strip "$d/Payload/MiOSFlasher.app/MiOSFlasher" \
    "$d/Payload/MiOSFlasher.app/PlugIns/MiOSFlasherWidgets.appex/MiOSFlasherWidgets"
done
APP="adhoc-hotspot/Payload/MiOSFlasher.app"
for APPEX in "$APP"/PlugIns/*.appex; do
  [ -d "$APPEX" ] && codesign --force --sign - --timestamp=none "$APPEX"
done
codesign --force --sign - --timestamp=none \
  --entitlements Support/MiOSFlasher.entitlements "$APP"
codesign -d --entitlements :- "$APP" > /tmp/entitlements.xml 2>/dev/null
grep -q HotspotConfiguration /tmp/entitlements.xml
( cd out && zip -X -9 -qry "MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-unsigned.ipa" Payload )
( cd adhoc-hotspot && zip -X -9 -qry "MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-adhoc-hotspot.ipa" Payload )
mkdir -p ci-artifacts
cp "out/MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-unsigned.ipa" \
   "adhoc-hotspot/MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-adhoc-hotspot.ipa" ci-artifacts/
for IPA in ci-artifacts/*.ipa; do
  unzip -l "$IPA" > /tmp/ipa-list.txt
  grep -q 'MiOSFlasherWidgets.appex/' /tmp/ipa-list.txt
  ! grep -q '__MACOSX' /tmp/ipa-list.txt
  ls -lh "$IPA"; shasum -a 256 "$IPA"
done
python3 .github/scripts/upstream_assets.py release-notes --manifest assets.json > /tmp/release-notes.md
python3 .github/scripts/update_manifest.py generate \
  --tag "v${APP_VERSION}-build${BUILD_NUMBER}" \
  --version "${APP_VERSION}" \
  --build "${BUILD_NUMBER}" \
  --notes-file /tmp/release-notes.md \
  --out ci-artifacts/update.json \
  --asset "ci-artifacts/MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-unsigned.ipa" \
  --asset "ci-artifacts/MiOSFlasher-${APP_VERSION}-build${BUILD_NUMBER}-adhoc-hotspot.ipa"
cat ci-artifacts/update.json
echo "OK ${APP_VERSION} build${BUILD_NUMBER}"
