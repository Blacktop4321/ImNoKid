#!/usr/bin/env bash
# Foundation-only checks run on both Linux and macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
build_root="$(mktemp -d "${TMPDIR:-/tmp}/rimo-tests.XXXXXXXX")"
trap 'rm -rf "$build_root"' EXIT
swiftc Locus/Support/MovementSpeed.swift Locus/Support/PlaybackProgress.swift scripts/check_movement_speed.swift \
  -o "$build_root/check-movement-speed"
"$build_root/check-movement-speed"
swiftc Locus/Support/MovementSpeed.swift Locus/Support/NativeLocationPayload.swift \
  Locus/Support/TunnelAddressMatcher.swift scripts/check_native_speed.swift \
  -o "$build_root/check-native-speed"
"$build_root/check-native-speed"
for check in route_features gpx recordings history drive_csv road_edits route_import; do
  swiftc Locus/Support/{MovementSpeed,PlaybackProgress,RouteTiming,RouteSpeedProfile,OSMRouteMatcher}.swift \
    Locus/Support/{RouteThinning,GPXCodec,RecordedRoute,ScheduledRoute,RoadEdits}.swift \
    Locus/Support/{DriveHistory,DriveCSV,RouteImport}.swift Locus/Engine/OverpassClient.swift "scripts/check_${check}.swift" \
    -o "$build_root/check-$check"
  "$build_root/check-$check"
done
swiftc Locus/Support/MovementSpeed.swift Locus/Support/RouteTiming.swift \
  Locus/Support/RouteSpeedProfile.swift Locus/Support/OSMRouteMatcher.swift \
  scripts/check_osm_matching.swift -o "$build_root/check-osm-matching"
"$build_root/check-osm-matching"

swiftc Locus/Support/MovementSpeed.swift Locus/Support/RouteTiming.swift \
  Locus/Support/NativeLocationPayload.swift Locus/Support/RouteSpeedProfile.swift \
  Locus/Support/DrivingDynamics.swift Locus/Support/FlightPlan.swift \
  scripts/check_dynamics.swift -o "$build_root/check-dynamics"
"$build_root/check-dynamics"

bash scripts/check_session.sh
