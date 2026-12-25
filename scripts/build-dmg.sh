#!/bin/zsh
# Builds a universal, ad hoc signed Release app and packages it as dist/Leaf-<version>.dmg.
set -euo pipefail
cd "${0:A:h}/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

xcodebuild -quiet -project Leaf.xcodeproj -scheme Leaf -configuration Release \
  -derivedDataPath "$work/dd" -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES build

app="$work/dd/Build/Products/Release/Leaf.app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")

mkdir -p "$work/stage" dist
ditto "$app" "$work/stage/Leaf.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname "Leaf" -srcfolder "$work/stage" -format UDZO -ov "dist/Leaf-$version.dmg"
shasum -a 256 "dist/Leaf-$version.dmg"
