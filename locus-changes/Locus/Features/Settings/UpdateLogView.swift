import SwiftUI

struct UpdateLogView: View {
    var body: some View {
        List {
            Section("1.9.0") {
                item("Street data", "Check mapped limits, edit speed zones and correct stop signs and traffic lights. Choose a pause at every light.", "road.lanes")
                item("Past drives", "Import Google Maps Timeline JSON or a coordinate CSV from Files. Choose a trip and export GPX or save a timed drive.", "square.and.arrow.down")
                item("Flights", "Search for airports, try routes from 1 km and follow automatic flight speeds. Native Speed checks helper v2 before takeoff.", "airplane")
            }
            Section("1.8.0") {
                item("Connection recovery", "Retry an unconfirmed clear. Reconnect and resume an interrupted route from the last confirmed point.", "arrow.clockwise")
                item("Recordings", "Keep your final parked stop and speed changes. Retry a failed save without losing the draft.", "record.circle")
                item("GPX and elevation", "Choose a continuous segment and preview elevation from recordings and GPX.", "mountain.2")
                item("Siri and Live Activities", "Use Shortcuts for pause, resume, status and Stop. Show progress on the Lock Screen when the widget is installed.", "waveform")
            }
            Section("1.7.0") {
                item("Drive recording", "Replay real stops, see your route as you drive and recover unfinished recordings. Record up to 40,000 points.", "record.circle")
                item("GPX timing", "Save timed imports as recordings and export speeds as timestamps with flight elevations.", "clock")
                item("Route map", "See speed bands and stop markers. Long routes simplify automatically for scheduling.", "map")
            }
            Section("1.6.0") {
                item("Flights", "Build and schedule flights between airports. Install the updated Native Speed helper for altitude and speeds up to 350 m/s.", "airplane")
                item("Smoother routes", "Slow down before curves and slower roads. Speed variation now changes gradually.", "speedometer")
                item("Realistic GPS", "Turn on drifting position error and varying accuracy in the planner.", "location")
                item("Responsive controls", "The map and controls stay responsive while location updates are in progress.", "hand.tap")
            }
            Section("1.5.0") {
                item("OpenStreetMap road data", "Drive using mapped speed limits and road types on Apple Maps routes, drawn paths, and GPX imports. Turn off public Overpass queries in the Speed section.", "map")
                item("Traffic lights and stop signs", "Brake for mapped stops and simulated red lights. Trip estimates and scheduled drives include expected waits.", "stop.circle")
            }
            Section("1.4.0") {
                Text("Set residential, main road, and highway speeds for driving routes.")
                Text("Record a drive with real GPS and replay it at recorded speeds.")
                Text("Route estimates and schedules now use your selected speed source.")
            }
            Section("1.3.1") {
                Text("Raised the route and joystick speed cap to 200 mph.")
            }
            Section("1.3.0") {
                Text("Choose alternate routes and add via points to change turns.")
                Text("Draw paths by tapping or dragging on the map.")
                Text("Use the estimated route pace or set your own speed.")
            }
            Section("1.2.0") {
                Text("Added an auto-stop timer and countdown.")
                Text("Added MapKit cycling directions where available.")
                Text("Movement check now shows speed accuracy and heading.")
            }
            Section("1.1.0 · October 8, 2026") {
                item("RimoSpoof", "New app name and face photo icon.", "person.crop.square")
                item("Route timing", "Preview travel time and arrival before starting. Watch remaining time, distance, and progress while following a route.", "clock")
                item("Scheduled routes", "Save a route with its start time, speed, travel mode, and location engine. Auto-start while the app is open; otherwise receive a reminder and use Start now.", "calendar.badge.clock")
                item("Pause and resume", "Hold your current position without losing route progress. Resume when ready, or end the route and hold the location.", "pause.circle")
                item("Update log", "See the changes in each release from Settings.", "list.bullet.rectangle")
            }
            Section("1.0.5") {
                item("Native speed experiment", "Added a separate Windows-launched testing helper for location, speed, and direction. Phone behavior and Life360 compatibility remain unverified.", "speedometer")
                item("Tunnel status", "Recognizes LocalDevVPN’s separate tunnel and device addresses.", "network")
            }
            Section("1.0.4") {
                item("Movement check", "Displays iOS-reported speed and motion activity separately from the selected playback speed.", "waveform.path")
                item("Playback timing", "Accounts for location-send time and limits jumps after an app suspension.", "timer")
            }
            Section("1.0.3") {
                item("MPH controls", "Added a target speed from 0.5 to 100 mph and optional speed variation for routes and joystick movement.", "slider.horizontal.3")
            }
            Section {
                Text("Core Motion spoofing is not implemented. A selected route speed or schedule does not guarantee another app will show a drive or car icon.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("RimoSpoof is based on ChrisMack32/Locus, licensed under MIT. The native speed helper is based on Appium/WebDriverAgent, licensed under BSD.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Update log")
    }

    private func item(_ title: String, _ detail: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
        } icon: {
            Image(systemName: icon).foregroundStyle(LocusTheme.accent)
        }
    }
}
