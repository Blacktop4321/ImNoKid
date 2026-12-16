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

xcrun swiftc Locus/Support/MovementSpeed.swift Locus/Support/PlaybackProgress.swift scripts/check_movement_speed.swift \
  -o "$build_root/check-movement-speed"
"$build_root/check-movement-speed"
xcrun swiftc Locus/Support/MovementSpeed.swift Locus/Support/NativeLocationPayload.swift \
  Locus/Support/TunnelAddressMatcher.swift scripts/check_native_speed.swift \
  -o "$build_root/check-native-speed"
"$build_root/check-native-speed"
xcrun swiftc Locus/Support/MovementSpeed.swift Locus/Support/PlaybackProgress.swift \
  Locus/Support/RouteTiming.swift Locus/Support/RouteSpeedProfile.swift \
  Locus/Support/OSMRouteMatcher.swift Locus/Support/RouteThinning.swift Locus/Support/GPXCodec.swift \
  Locus/Support/RecordedRoute.swift Locus/Support/ScheduledRoute.swift scripts/check_route_features.swift \
  -o "$build_root/check-route-features"
"$build_root/check-route-features"
xcrun swiftc Locus/Support/MovementSpeed.swift Locus/Support/RouteTiming.swift \
  Locus/Support/RouteSpeedProfile.swift Locus/Support/OSMRouteMatcher.swift \
  scripts/check_osm_matching.swift -o "$build_root/check-osm-matching"
"$build_root/check-osm-matching"

xcrun swiftc Locus/Support/MovementSpeed.swift Locus/Support/RouteTiming.swift \
  Locus/Support/NativeLocationPayload.swift Locus/Support/RouteSpeedProfile.swift \
  Locus/Support/DrivingDynamics.swift Locus/Support/FlightPlan.swift \
  scripts/check_dynamics.swift -o "$build_root/check-dynamics"
"$build_root/check-dynamics"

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
package_root="$(mktemp -d "$build_root/ipa.XXXXXX")"
trap 'rm -rf "$package_root"' EXIT
mkdir -p "$package_root/Payload"
cp -R "$app_path" "$package_root/Payload/RimoSpoof.app"
cp LICENSE "$package_root/Payload/RimoSpoof.app/LocusLicense.txt"
ditto -c -k --sequesterRsrc --keepParent \
  "$package_root/Payload" "$repo_root/dist/RimoSpoof-1.7.0-unsigned.ipa"
echo "Created dist/RimoSpoof-1.7.0-unsigned.ipa. Sign it with your sideloading tool before installing."
