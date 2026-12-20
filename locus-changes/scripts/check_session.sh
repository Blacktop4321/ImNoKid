#!/usr/bin/env bash
# Exercise production session logic with no device, tunnel or network calls.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/rimo-session.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT

# Keep real control flow and movement math. Only the platform imports change.
for source in Locus/Engine/SpoofSession.swift Locus/Support/SavedPlace.swift; do
    sed -E '/^import (CoreLocation|MapKit|UIKit|UserNotifications)$/d' "$source" >"$work/${source##*/}"
done
swiftc -swift-version 5 "$work"/*.swift \
    Locus/Support/{InjectionMode,MovementSpeed,PlaybackProgress,RouteTiming,RouteSpeedProfile}.swift \
    Locus/Support/{NativeLocationPayload,DrivingDynamics,FlightPlan,OSMRouteMatcher,RouteThinning,ScheduledRoute}.swift \
    scripts/session_test_fakes.swift scripts/check_session.swift -o "$work/session-tests"
"$work/session-tests"
