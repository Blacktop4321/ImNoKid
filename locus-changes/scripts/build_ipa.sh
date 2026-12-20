#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null 2>&1; then
  echo "This build needs Xcode on macOS. Use the included GitHub Actions workflow from Windows."
  exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "Install XcodeGen first: brew install xcodegen"
  exit 1
fi

build_root="$repo_root/build-mph"
mkdir -p "$build_root" "$repo_root/dist"

bash scripts/check_all.sh

xcodegen generate
if ! xcodebuild \
  -project Locus.xcodeproj \
  -scheme Locus \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$build_root/DerivedData" \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' \
  DEVELOPMENT_TEAM='' \
  build > "$build_root/xcodebuild.log" 2>&1; then
  tail -n 120 "$build_root/xcodebuild.log"
  exit 1
fi

app_path="$build_root/DerivedData/Build/Products/Release-iphoneos/RimoSpoof.app"
test -f "$app_path/RimoSpoof"
test -f "$app_path/PlugIns/RouteActivity.appex/RouteActivity"
package_root="$(mktemp -d "$build_root/ipa.XXXXXX")"
trap 'rm -rf "$package_root"' EXIT
mkdir -p "$package_root/Payload"
cp -R "$app_path" "$package_root/Payload/RimoSpoof.app"
cp LICENSE "$package_root/Payload/RimoSpoof.app/LocusLicense.txt"
ditto -c -k --sequesterRsrc --keepParent \
  "$package_root/Payload" "$repo_root/dist/RimoSpoof-1.8.0-unsigned.ipa"
echo "Created dist/RimoSpoof-1.8.0-unsigned.ipa. Sign it with your sideloading tool before installing."
# A second package supports signing tools that cannot sign app extensions.
mv "$package_root/Payload/RimoSpoof.app/PlugIns/RouteActivity.appex" "$package_root/"
ditto -c -k --sequesterRsrc --keepParent \
  "$package_root/Payload" "$repo_root/dist/RimoSpoof-1.8.0-no-widget-unsigned.ipa"
