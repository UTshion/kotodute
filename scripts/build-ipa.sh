#!/bin/sh
# Builds build/ipa/kotodute.ipa for sideloading with AltStore Classic.
#
# AltStore re-signs the app with the installing person's Apple ID, reading the entitlements
# (app group, inter-app audio) from this build's signature, so the build is signed normally.
set -eu
cd "$(dirname "$0")/.."

derived=build/ipa-DerivedData
out=build/ipa

xcodebuild \
    -project LocalVoiceKeyboard.xcodeproj \
    -scheme LocalVoiceKeyboard \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived" \
    -allowProvisioningUpdates \
    -quiet \
    build

rm -rf "$out"
mkdir -p "$out/Payload"
cp -R "$derived/Build/Products/Release-iphoneos/LocalVoiceKeyboard.app" "$out/Payload/"
(cd "$out" && zip -qry kotodute.ipa Payload && rm -rf Payload)
echo "$out/kotodute.ipa"
