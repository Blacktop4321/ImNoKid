# RimoSpoof 1.9.0

## Import an earlier drive

In **Routes → Import GPX, Timeline or CSV**, choose a file from Files, then select one trip or segment. Filter the list by date or name. Files up to 64 MiB are parsed on the phone. You can export the selected track as GPX. Timed routes also offer **Save to recordings**.

- [Google Maps on iPhone](https://support.google.com/maps/answer/6258979?hl=en&co=GENIE.Platform%3DiOS) offers **Profile → Settings → Location & Privacy → Export Timeline data**. Save the JSON file to Files. [On Android](https://support.google.com/maps/answer/6258979?hl=en&co=GENIE.Platform%3DAndroid), use **Settings → Location → Location services → Timeline → Export Timeline data**. Transfer the file to your iPhone privately. The importer accepts on-device Timeline paths, older Takeout activity paths and dated Location History records. Google must have collected the points at the time.
- [Apple Maps Visited Places](https://support.apple.com/guide/iphone/view-visited-places-iph0c2597c4f/ios) documents sharing places. A place or directions link has no timestamped driving history. You can build a new route between places.
- [Life360](https://support.life360.com/hc/en-us/articles/23053602225559-Location-Drive-History) says the app cannot export driving records. Its separate [personal information request](https://support.life360.com/hc/en-us/articles/23053465742743-Privacy-Center) may provide data in other formats. Only an export with successive coordinates can supply a path.

For a generic export use a UTF-8 CSV with one point per row in travel order. Only latitude and longitude are required. Elevation is in meters. Use ISO 8601 timestamps with Z or an offset. Unix seconds and milliseconds can use timestamp_s and timestamp_ms. Change trip_id or insert a blank row between drives.

```csv
trip_id,latitude,longitude,timestamp,elevation_m
A,0.0000,0.0000,2025-01-01T12:00:00Z,25
A,0.0010,0.0000,2025-01-01T12:00:10Z,30
```

Timeline and CSV skip Overpass queries. The map and airport searches still use Apple services. History imports split reversed times, gaps over 15 minutes, implied speeds over 200 mph and untimed jumps over 10 km. Sparse histories can miss turns and stops. Recorded speeds are estimates between samples. Missing or repeated times fall back to path-only playback. For future drives, **Record a real route** can capture more detail.

## Stop and reconnect

Use **Stop** to clear a simulated location. **End route** holds the last position. A failed clear stays visible across relaunch and blocks new simulations until **Retry clear** succeeds. Reconnect the original engine, retry, then check for a fresh location in **Settings → Movement check**. This screen flags readings older than 15 seconds. An engine acknowledgement alone cannot establish the phone's actual location.

If a running route loses its connection, it pauses at the last acknowledged position. Reconnect the helper or tunnel and tap **Reconnect** or wait for the health check. Tap **Resume** once ready. This retains progress and parked waits while the app process remains alive.

## Siri and Live Activities

Sign the full IPA with its widget to enable **Settings → Live Activity**. The Lock Screen shows status and progress without route names or coordinates. Status goes stale after one minute without updates. If the signer cannot install extensions, use the **no-widget** IPA. Sign and install only one main app variant. Siri actions open the app and are available in both variants. Try “Pause the route in RimoSpoof”, “Resume the route in RimoSpoof”, “Check simulation status in RimoSpoof” or “Stop simulation in RimoSpoof”.

## Recording and GPX

Stop simulating before you start recording. Pauses of two seconds or longer replay for up to five minutes each, including a final stop when you save while parked. RimoSpoof checkpoints changed data every five seconds and on leaving the foreground. A failed save keeps the draft for retry or explicit discard. The local library keeps the 20 most recent recordings. Recording saves automatically at 40,000 accepted points. Long recordings and schedules target 10,000 points, retaining speed changes, stop anchors and elevation features even if the target is exceeded.

GPX imports keep separate track segments and routes apart. Choose one segment when prompted. At least 90% of its points need increasing timestamps for recorded pace. Direct re-export keeps original sample times and heights. Saved drives use their retained points, timestamps, elevation readings and stop durations. The elevation profile fills gaps for playback. Native Speed v2 can send altitude to the phone.

On the map, green means under 30 mph, blue 30 to under 45, orange 45 to under 60 and red 60 or more. Flights and routes with over 300 color runs use one line color. Markers show traffic lights, stop signs and recorded pauses.

## Flights

Choose **Fly**, search for the departure and arrival airports in Apple Maps or use the pin menu, then tap **Build flight → Start flight**. Endpoints must be at least 1 km apart. Short routes scale the flight profile for testing. Speed and altitude are modeled over a great circle. They do not represent an actual flight plan, runway elevation or air traffic. Flight playback selects its own speeds automatically and skips road lookups, driving acceleration limits and GPS jitter.

**Coordinates** sends position only. In **Native Speed**, use helper v2 and the Windows launcher for full speed and altitude. The app checks compatibility before takeoff and when reconnecting. The 1.8.0 v2 helper and launcher remain compatible.

## Realistic GPS

Turn on **Realistic GPS jitter** in the planner’s **Speed** section to add a few meters of drifting error during route and joystick movement. The new helper also reports varying horizontal accuracy. The setting is off by default and remembered between launches. Jitter leaves route progress, course and saved points unchanged.

## OpenStreetMap speed limits and stops

In Drive mode, Apple Maps routes, drawn paths and untimed GPX imports can use OpenStreetMap data. Wait for **Street data** to show the share of the route matched to roads, sampled numeric limit coverage and counts of signals and signs. Use **Refresh road data** to retry. Partial matches are retained. Heading, one-way restrictions and approach direction help distinguish side streets, ramps and intersections. The app cannot verify current legal limits, construction, school hours or light phases.

Choose **Road type** for manual limits first, then mapped limits, then road-class defaults. Speed variation never raises a numeric limit target. Tap **Review limits and stops** to inspect the limit at a point. Tap the map or use the slider, mark A, move to B and apply a limit. **Stops & lights** adds, changes or removes individual controls. Corrections stay with this path and new schedules. Switching or rebuilding paths clears them. **Export GPX** preserves the original imported samples, without manual street corrections.

Stop signs trigger a full stop. Simulated signals are about 40% green, with reds lasting 5–40 seconds. **Stop at every traffic light** uses a fixed 15-second stop at each detected or manually added signal. The estimate and new schedules include this choice.

**Privacy.** Lookups are on by default and send simplified route coordinates, including endpoints, to the public Overpass API at overpass-api.de. Turn off **Use OpenStreetMap speed limits and stops** before selecting a driving route to prevent those lookups. Recordings, timed GPX, Timeline and CSV imports skip this lookup.

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the [Open Database License (ODbL)](https://opendatacommons.org/licenses/odbl/1-0/).

## Native Speed setup

This branch builds RimoSpoof 1.9.0 in two unsigned variants and a separate unsigned Locus Speed Helper. The experimental engine sends complete CLLocation readings with speed and course through a separately running XCTest helper. Windows starts that helper. The default Coordinates engine retains the original latitude/longitude simulation.

Use the two IPAs with `native-speed-helper/windows/Start-Native-Speed.cmd`; see [the setup steps](native-speed-helper/README.txt). Stop an existing spoof before switching engines. Native route and joystick movement send speed and course; holding a location and reaching the route endpoint send zero speed. Movement check distinguishes requested helper speed from actual iOS readings. The VPN check now recognizes LocalDevVPN's 10.7.1.1 interface separately from its 10.7.0.1 device endpoint.

Use a test phone where no one relies on the simulated location. Core Motion simulation is not implemented. Third-party Drive recognition and behavior after unplugging, rebooting or locking the phone need independent on-device testing.

## Build and test

The GitHub Actions workflow applies `locus-changes` to the pinned Locus release. For a local build on macOS, copy the contents of that directory over the upstream checkout and run `bash scripts/build_ipa.sh` with Xcode and XcodeGen. The helper build uses `bash native-speed-helper/build_helper.sh PATH_TO_WDA OUTPUT_DIRECTORY` with a clean checkout of the pinned WebDriverAgent revision.

Run `bash locus-changes/scripts/check_all.sh` with Swift on Linux or macOS. It exercises real session logic with test transports. Run `python3 -B -m unittest discover -s native-speed-helper/tests` using Python 3.12+ and PowerShell Core on a POSIX host to include the interpreter selection tests. On Windows use `Start-Native-Speed.cmd -CheckOnly` for a local environment check without connecting to a phone.

Sources: Locus `83c8fb324983728e8f44759cfd834dc637ee38b5` (MIT) and Appium/WebDriverAgent `2e98ac0ad4dbc99ab7c8bb01b7216fde252afb54` (BSD). The helper exposes location-only routes on 127.0.0.1 and disables screenshot streaming.
