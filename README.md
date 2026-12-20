# RimoSpoof 1.8.0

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

Choose **Fly**, place the start and end pins on airports at least 20 km apart, then tap **Build flight**. Review the distance, duration, cruise speed and altitude. Keep **Flight** selected as the speed source to follow the takeoff, climb, cruise, descent and landing profile. You can play the route now or schedule it. Flights follow a great circle and make no Apple Maps directions or OpenStreetMap requests.

After updating RimoSpoof, re-sign and install the new Native Speed helper for flight speed and altitude. Start it with the Windows launcher and choose **Native Speed**. The older helper caps readings at 100 m/s (about 224 mph) and omits altitude. **Coordinates** sends position only.

## Realistic GPS

Turn on **Realistic GPS jitter** in the planner’s **Speed** section to add a few meters of drifting error during route and joystick movement. The new helper also reports varying horizontal accuracy. The setting is off by default and remembered between launches. Jitter leaves route progress, course and saved points unchanged.

## OpenStreetMap speed limits and stops

In Drive mode, Apple Maps routes, drawn paths and untimed GPX imports can use OpenStreetMap data. Wait for the coverage report before starting or scheduling a drive. Choose **Road type** to use posted limits where available and your road-class speeds elsewhere. Coverage varies. If the request fails or less than 20% of the route matches, the planner uses its previous speed options. Recordings never trigger a lookup.

Both Target and Road type playback brake for mapped stop signs and simulated red lights. About 40% of lights are green. Reds last 5–40 seconds. Trip estimates include average waits, and schedules save the data available when created.

**Privacy.** Lookups are on by default and send simplified route coordinates, including endpoints, to the public Overpass API at overpass-api.de. To prevent lookups, turn off **Use OpenStreetMap speed limits and stops** in the planner’s **Speed** section before selecting a driving route.

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright), available under the [Open Database License (ODbL)](https://opendatacommons.org/licenses/odbl/1-0/).

## Native Speed setup

This branch builds RimoSpoof 1.8.0 in two unsigned variants and a separate unsigned Locus Speed Helper. The experimental engine sends complete CLLocation readings with speed and course through a separately running XCTest helper. Windows starts that helper; no local Mac or jailbreak is required. The default Coordinates engine retains the original latitude/longitude simulation.

Use the two IPAs with `native-speed-helper/windows/Start-Native-Speed.cmd`; see [the setup steps](native-speed-helper/README.txt). Stop an existing spoof before switching engines. Native route and joystick movement send speed and course; holding a location and reaching the route endpoint send zero speed. Movement check distinguishes requested helper speed from actual iOS readings. The VPN check now recognizes LocalDevVPN's 10.7.1.1 interface separately from its 10.7.0.1 device endpoint.

Use a test phone where no one relies on the simulated location. Core Motion simulation is not implemented. Third-party Drive recognition and behavior after unplugging, rebooting or locking the phone need independent on-device testing.

## Build and test

The GitHub Actions workflow applies `locus-changes` to the pinned Locus release. For a local build on macOS, copy the contents of that directory over the upstream checkout and run `bash scripts/build_ipa.sh` with Xcode and XcodeGen. The helper build uses `bash native-speed-helper/build_helper.sh PATH_TO_WDA OUTPUT_DIRECTORY` with a clean checkout of the pinned WebDriverAgent revision.

Run `bash locus-changes/scripts/check_all.sh` with Swift on Linux or macOS. It exercises real session logic with test transports. Run `python3 -B -m unittest discover -s native-speed-helper/tests` using Python 3.12+ and PowerShell Core on a POSIX host to include the interpreter selection tests. On Windows use `Start-Native-Speed.cmd -CheckOnly` for a local environment check without connecting to a phone.

Sources: Locus `83c8fb324983728e8f44759cfd834dc637ee38b5` (MIT) and Appium/WebDriverAgent `2e98ac0ad4dbc99ab7c8bb01b7216fde252afb54` (BSD). The helper exposes location-only routes on 127.0.0.1 and disables screenshot streaming.
