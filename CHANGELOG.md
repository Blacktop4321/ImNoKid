# RimoSpoof update log

## 1.9.0 (build 16)

- Match directional limits and controls to the route, retain partial matches and show numeric limit coverage separately from road coverage.
- Inspect and correct speed zones, signs and traffic lights. Choose a 15-second pause at every light or simulated phases.
- Import Google Maps Timeline JSON and coordinate CSV from Files. Search by date, select a segment, save timed drives or export GPX.
- Search for airports, preview flights from 1 km, use flight speeds automatically and check Native Speed v2 on departure and reconnect.

## 1.8.0 (build 15)

- Keep Retry clear visible after a failed Stop, including after relaunch. Check fresh iOS readings separately from the engine acknowledgement.
- Pause interrupted routes at the last confirmed position and wait for explicit resume after reconnecting.
- Retain final stops and verify writes before clearing drafts. Checkpoint changed recordings every five seconds.
- Separate GPX segments and routes, retain timestamps and heights, and preserve speed changes in long drives.
- Show elevation profiles, add four Siri actions and offer a Live Activity with status and progress.
- Detect private or fallback Python installations and signed helpers. Add an offline Windows launcher check.

## 1.7.0 (build 14)

- Record up to 40,000 fixes with measured stops, a live trace and automatic recovery from local snapshots.
- Simplify long recordings and schedules while retaining stop locations and segment speed data.
- Import timed GPX tracks and routes, save them as recordings and export timestamps and flight elevations.
- Show planned speed bands, signals, signs and recorded pauses on the map. Stops apply to every speed source.

## 1.6.0 (build 13)

- Location sends and clears run in the background so slow connections leave the controls responsive.
- Routes brake before slower roads and tight curves. Speed variation now changes gradually.
- Added optional GPS drift and varying horizontal accuracy for playback and joystick movement.
- Added great-circle flights with runway rolls, climb, cruise and descent. Scheduled flights retain speed and altitude.
- Native Speed protocol v2 accepts altitude, accuracy and speeds through 350 m/s. Older helpers still work up to 100 m/s.

## 1.5.0

- Added optional OpenStreetMap speed limits, road classes, stop signs and simulated traffic lights for driving routes, drawn paths and GPX imports.
- Scheduled drives save road data. Trip estimates include expected waits, and older schedules still load.

## 1.4.0

- Set separate speeds for residential streets, main roads, and highways on driving routes. Playback changes speed gradually.
- Record drives with the phone's GPS and replay them at recorded speeds or a target speed.
- Include segment speeds in estimates and schedules. Existing schedules keep their target speed.
- Read GPX coordinates in either attribute order with single or double quotes.

## 1.3.1

- Raised the route and joystick playback speed cap to 200 mph.

## 1.3.0

- Display alternative routes with distance and duration when Apple Maps returns them.
- Add ordered via points on the map to rebuild a route through a different turn or street.
- Draw by tapping or dragging on the map, with an undo control.
- Use Apple Maps' estimated average pace or override it with a custom speed.

## 1.2.0

- Added an on-device auto-stop setting and session countdown. Clearing needs a working connection. If iOS suspends the app, the expiration is checked when it can run again.
- Requests MapKit cycling directions where available. Draw or import a bike path in areas without coverage.
- Movement check now shows reported speed accuracy and heading.

## 1.1.0 — October 8, 2026

- Renamed the main app to RimoSpoof and prepared its supplied face photo icon for local IPA packaging; the photo is not uploaded to this repository.
- Added route distance, travel time, and estimated arrival before playback.
- Added live remaining time, remaining distance, and a progress bar on the map.
- Added pause/resume without discarding route progress; ending a route holds the current simulated location.
- Added up to 10 persisted scheduled routes. Each saves its path, start time, speed, variation, travel mode, and location engine.
- Added local reminders, Start now, and cancellation for scheduled routes.
- Scheduled routes auto-start while the app is in the foreground with a working location connection. Past-due routes wait for Start now after reopening; schedules do not replace an active route or joystick.
- Added Settings > Update log and Settings > Scheduled routes.
- Kept the existing app identifier, preference keys, pairing type, and URL scheme for updates.
- The speed helper is unchanged. Start it through the Windows launcher; tapping its app icon alone does not start its testing service. The reported direct-launch closure has not been diagnosed from a crash log.

Core Motion spoofing is not implemented. Native speed forwarding and Life360 driving indicators still require a physical-phone test. Scheduling does not create reliable background or force-quit auto-starts.

## 1.0.5

- Added the experimental Windows-launched native speed helper.
- Fixed recognition of LocalDevVPN's separate tunnel and device IPs.

## 1.0.4

- Added Movement check with actual iOS speed, location source, and motion readings.
- Accounted for send latency and limited movement after app suspension.

## 1.0.3

- Added target mph, optional speed variation, and route/joystick movement controls.
