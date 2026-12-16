# RimoSpoof 1.7.0

## Recording and GPX

Stop simulating before you start recording. The map shows your drive in purple. After you resume moving, pauses of at least two seconds appear in the stop count. Each pause replays for up to five minutes, even with Target speed selected.

Recording saves a local snapshot every 30 seconds and when the app leaves the foreground. Reopen the app after an interruption to find a valid snapshot under **Recovered drive**. Saving or discarding clears the snapshot. Recording saves automatically at 40,000 accepted points. Long recordings and schedules simplify to 10,000 points, keeping stop anchors even if those alone exceed the limit.

Import a GPX track or route with increasing timestamps on at least 90% of points to replay its pace. Choose **Save to recordings** to keep it. Other imports use 10 m sampling. Recording and flight exports start at export time and include timestamps. Flights also include elevation in meters.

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

This branch builds two unsigned iPhone IPAs: RimoSpoof 1.7.0 and Locus Speed Helper. The experimental engine sends complete CLLocation readings with speed and course through a separately running XCTest helper. Windows starts that helper; no local Mac or jailbreak is required. The default Coordinates engine retains the original latitude/longitude simulation.

Use the two IPAs with `native-speed-helper/windows/Start-Native-Speed.cmd`; see [the setup steps](native-speed-helper/README.txt). Stop an existing spoof before switching engines. Native route and joystick movement send speed and course; holding a location and reaching the route endpoint send zero speed. Movement check distinguishes requested helper speed from actual iOS readings. The VPN check now recognizes LocalDevVPN's 10.7.1.1 interface separately from its 10.7.0.1 device endpoint.

For the original Locus 1.0.5 test kit, both native ARM64 builds, playback/payload/course/tunnel checks, and Windows launcher syntax passed in [run 37727953794](https://github.com/Blacktop4321/ImNoKid/actions/runs/37727953794). Downloaded IPAs passed archive, bundle, required-code, and license checks. Actual Windows launch, phone runtime behavior, speed-field forwarding, and Life360's car icon remain unverified. Core Motion simulation is not implemented.

Sources: Locus `83c8fb324983728e8f44759cfd834dc637ee38b5` (MIT) and Appium/WebDriverAgent `2e98ac0ad4dbc99ab7c8bb01b7216fde252afb54` (BSD). The helper exposes location-only routes on 127.0.0.1 and disables screenshot streaming.
