#!/bin/zsh
# Builds a universal, ad hoc signed Release app and packages it as dist/CoverFlow-<version>.dmg.
set -euo pipefail
cd "${0:A:h}/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

xcodebuild -quiet -project CoverFlow.xcodeproj -scheme CoverFlow -configuration Release \
  -derivedDataPath "$work/dd" -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build

app="$work/dd/Build/Products/Release/CoverFlow.app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")

mkdir -p "$work/stage" dist
ditto "$app" "$work/stage/CoverFlow.app"
ln -s /Applications "$work/stage/Applications"
hdiutil create -quiet -volname "Cover Flow" -srcfolder "$work/stage" -format UDZO -ov "dist/CoverFlow-$version.dmg"
shasum -a 256 "dist/CoverFlow-$version.dmg"
