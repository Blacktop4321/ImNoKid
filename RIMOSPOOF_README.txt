RIMOSPOOF 1.9.0

IMPORT A PAST DRIVE
Use Routes > Import GPX, Timeline or CSV. Choose a file up to 64 MB in Files.
On iPhone, open your Google Maps profile > Settings > Location & Privacy >
Export Timeline data. Save the JSON to Files, then select a trip in RimoSpoof.
History needs actual path points. Apple Maps place links and Life360 trip
summaries cannot provide the path. A CSV can use the column names latitude,
longitude, timestamp, elevation_m and trip_id. Only coordinates are required.
For a timed example, use a timestamp like 2025-01-01T12:00:00Z.
Route timing comes from the exported samples. Missing or repeated times
fall back to a path. Sparse exports can miss turns or stops. Timeline and
CSV skip OpenStreetMap requests. Review before starting playback.

STOP AND RECOVERY
If Stop fails, reconnect and choose Retry clear. Check for a fresh location
in Movement check before relying on location sharing. An interrupted route
retains progress while the app remains open. Reconnect, then choose Resume.
Use the full app with its widget to enable Live Activity in Settings. If your
signer cannot install extensions, use the no-widget app instead. Both support
Siri actions for pause, resume, stop and status. Try saying "Pause the route
in RimoSpoof" or "Check simulation status in RimoSpoof".

FLIGHTS
Choose Fly and search for departure and arrival airports or use map pins.
Choose points at least 1 km apart, then Build flight and Start flight.
Fly uses its own speed and altitude profile. For Native Speed, use the v2
helper and Windows launcher. The v2 helper from 1.8.0 remains compatible.
Coordinates mode sends position only.

REALISTIC GPS
Enable Realistic GPS jitter under Speed for drifting position error during
routes and joystick movement. The new helper also varies horizontal accuracy.

INSTALL / UPDATE
Sign RimoSpoof-1.9.0-unsigned.ipa with your usual sideloading tool and install it.
Use the same Apple account and bundle identifier as the previous Locus install
to install as an update. Do not delete the old app first if you want to keep its
pairing file, favorites, and recents. The app now appears as RimoSpoof.

ROUTE OPTIONS AND EDITING
Set the destination pin, choose it as the end, and tap Find routes. Select
an alternative in the route sheet or from the map when available.
To choose a different turn, tap Change turns on map. Tap the desired road
past the intersection. Add further via points in travel order, then tap
Rebuild route. Undo removes the last point. Clear via points restores the
direct route options.
Use the pencil on the map to tap or drag your own path. Tap Use drawn path
to play or schedule it.
Use Apple Maps estimated pace to match the route's estimated average speed.
Moving the speed slider or stepper switches to manual speed. The estimate
does not provide posted limits or speed readings for individual roads.

ROAD-TYPE SPEEDS
Choose Drive and find a route. In Routes > Speed, Road type is selected by default. Adjust
the three speeds in 0.5 mph steps. Apple Maps turn directions help estimate
road types. These estimates do not indicate posted limits. Choose Target
to use one speed or the Apple Maps average. Schedules save your speed settings.

OPENSTREETMAP SPEED LIMITS AND STOPS
For a driving route, drawn path or untimed GPX, wait for Street data to
show road and limit coverage. Refresh road data retries the lookup. Use
Review limits and stops to check a location, mark a speed zone from A to B,
or add, change or remove a sign or light. Use Road type to apply limits.
New schedules keep corrections. Changing or rebuilding routes clears them.
Lights are simulated. About 40% are green. Stop at every traffic light
uses a 15-second pause per light. Map data may miss limits and controls.
Lookups send simplified coordinates to the public Overpass API. Disable
Use OpenStreetMap speed limits and stops before selecting a route to prevent
these lookups. Map data (c) OpenStreetMap contributors, ODbL.

RECORDING A REAL ROUTE
Stop simulating first. Before driving, open Routes > Record a real route
and tap Start recording. Allow Always location access and keep RimoSpoof
running. Once parked, enter a name and tap Stop and save, or choose Discard.
Tap Load to use the original points and recorded speeds. Choose Target to
override them. The app saves up to 20 drives locally and automatically saves
at 40,000 points. Recorded pauses replay for up to five minutes each.
Reopen the app after an interruption to recover the latest valid snapshot.
Timed GPX imports offer Save to recordings. Exports include timestamps
and available elevations for recordings and flights. Swipe a saved recording to delete it.

ROUTE TIME
Open Routes, build a road route, draw a path, or import GPX. The Route estimate
section shows distance, estimated duration, and arrival at your selected speed.
Following a route adds a map card with time left, distance left, progress,
pause/resume, and an end-route button. End route holds the current spoofed
location. The main Stop button clears spoofing.

SCHEDULES
In Routes > Schedule this route, enter a name and future start time, then tap
Schedule route. The saved schedule captures the route and current speed,
variation, travel mode, and location engine. Keep the app in the foreground,
the phone awake, and the required location connection available for auto-start.
If the app is inactive or another route/joystick is active, the schedule waits
for Start now. Schedules survive reopening and can be cancelled in Routes or
Settings > Scheduled routes. Allow notifications for reminders when closed.
Save up to 10 schedules. Long paths simplify to 10,000 points unless
stops, speeds or elevations require more points.

AUTO-STOP AND BIKE ROUTES
Choose a duration in Settings > Auto-stop before starting. The countdown
starts after the first successful simulated update and applies to held
locations, joystick movement, and route playback. Stop cancels it. If iOS
suspends the app past the deadline, reopen it so it can check the timer.
A working connection is required to clear the location.
Cycling requests Apple bike directions. Where cycling coverage is unavailable,
draw or import a bike path.

CELLULAR CHECK
Start the existing Coordinates connection in LocalDevVPN on Wi-Fi. Switch
Wi-Fi off in Settings, leave mobile data enabled, and try a new pin, a route,
and Stop while the tunnel remains connected. If they fail, reconnect on
Wi-Fi. The separate native speed helper uses a Windows launcher and USB.
Map search and generated routes use Apple Maps services.

DRIVE DETECTION DIAGNOSTICS
Open Settings > Movement check during route playback to compare selected
speed, helper-reported delivery, iOS speed and heading, and motion activity.
Coordinates mode sends latitude and longitude. The experimental helper is
intended to send speed and course as well. Phone motion is independent.

UPDATE LOG
Open Settings > Update log. Full release notes are also in CHANGELOG.md.

NATIVE SPEED HELPER
Route and joystick playback support 0.5 to 200 mph. The existing helper
supports this range. You can minimize the Windows window while it runs.
The existing Locus Speed Helper and Windows launcher remain compatible.
The helper is an XCTest runner. Opening its icon alone does not start the
testing service. Use Start-Native-Speed.cmd on Windows after sideloading both
IPAs. Keep the USB cable attached and the launcher window open. Stop spoofing
in RimoSpoof before closing the launcher. For native scheduled routes, leave
the Windows helper running before the scheduled start.

The launcher can check Python and dependencies offline. In its folder run
Start-Native-Speed.cmd -CheckOnly. This does not connect to a phone.
The app does not simulate Core Motion or guarantee Life360 Drive recognition.

LICENSES
RimoSpoof is based on ChrisMack32/Locus (MIT). The helper is based on
Appium/WebDriverAgent (BSD). The original license remains inside each IPA.
