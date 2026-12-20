import SwiftUI

/// Plot each height at the cumulative distance of its fix. GPX samples are often unevenly spaced.
struct ElevationProfile: View {
    let distances: [Double]
    let heights: [Double]

    var body: some View {
        if heights.count == distances.count, let length = distances.last, length > 0,
           let low = heights.min(), let high = heights.max() {
            VStack(alignment: .leading, spacing: 8) {
                Label("Elevation", systemImage: "mountain.2").font(.subheadline.weight(.semibold))
                HStack {
                    Text("Low \(low, specifier: "%.0f") m")
                    Spacer()
                    Text("High \(high, specifier: "%.0f") m")
                }
                .font(.caption.monospacedDigit())
                Canvas { context, size in
                    var line = Path()
                    for index in heights.indices {
                        let x = CGFloat(distances[index] / length) * size.width
                        let fraction = high > low ? (high - heights[index]) / (high - low) : 0.5
                        let point = CGPoint(x: x, y: 2 + CGFloat(fraction) * (size.height - 4))
                        if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
                    }
                    var area = line
                    area.addLine(to: CGPoint(x: size.width, y: size.height))
                    area.addLine(to: CGPoint(x: 0, y: size.height))
                    area.closeSubpath()
                    context.fill(area, with: .color(LocusTheme.accent.opacity(0.15)))
                    context.stroke(line, with: .color(LocusTheme.accent),
                                   style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
                .frame(height: 72)
                .accessibilityHidden(true)
                HStack {
                    Text("Start")
                    Spacer()
                    Text(RouteTiming.distanceText(length))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Text("Elevation comes from the recording or GPX file. Missing heights are estimated from nearby samples. Playback requires Native Speed helper v2 to send elevation.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

struct SpeedLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Planned speed on the map").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), alignment: .leading)], spacing: 6) {
                entry(.green, "Green", "Under 30 mph")
                entry(.blue, "Blue", "30 to <45 mph")
                entry(.orange, "Orange", "45 to <60 mph")
                entry(.red, "Red", "60+ mph")
            }
            .font(.caption.monospacedDigit())
            Text("Colors follow the selected speed profile. Routes with more than 300 color runs use a single line. See Movement check in Settings for iPhone readings.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func entry(_ color: Color, _ name: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(text)")
    }
}
