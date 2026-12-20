import CoreLocation
import MapKit
import SwiftUI

struct AirportSearchView: View {
    let title: String
    let onSelect: (CLLocationCoordinate2D) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var query = ""
    @State private var search: MKLocalSearch?
    @State private var results: [MKMapItem] = []
    @State private var message: String?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Airport name, city or code", text: $query)
                            .focused($editing)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(findAirports)
                            .onChange(of: query) { _, _ in resetSearch() }
                        Button("Search", action: findAirports)
                            .buttonStyle(.borderless)
                            .disabled(term.isEmpty || search != nil)
                    }
                } footer: {
                    Text("Search Apple Maps by name, city, IATA code (JFK) or ICAO code (KJFK).")
                }

                if search != nil {
                    ProgressView("Searching for airports…")
                } else if let message {
                    Text(message).foregroundStyle(.secondary)
                } else if !results.isEmpty {
                    Section("Choose an airport") {
                        ForEach(results, id: \.self) { airport in
                            airportRow(airport)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { editing = true }
            .onDisappear(perform: resetSearch)
        }
    }

    private func airportRow(_ item: MKMapItem) -> some View {
        let place = item.placemark
        let region = [place.locality, place.administrativeArea, place.country]
            .compactMap { $0 }.joined(separator: ", ")
        let coordinate = place.coordinate
        return Button {
            onSelect(coordinate)
            dismiss()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name ?? "Airport").foregroundStyle(.primary)
                    if !region.isEmpty {
                        Text(region).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "airplane")
            }
        }
    }

    private func resetSearch() {
        search?.cancel()
        search = nil
        results = []
        message = nil
    }

    private func findAirports() {
        guard !term.isEmpty, search == nil else { return }
        editing = false
        resetSearch()
        let request = MKLocalSearch.Request()
        let isCode = (3...4).contains(term.count) && term.allSatisfy { $0.isASCII && $0.isLetter }
        let keyword = isCode ? term.uppercased() : term
        request.naturalLanguageQuery = keyword.localizedCaseInsensitiveContains("airport")
            ? keyword : "\(keyword) airport"
        request.resultTypes = .pointOfInterest
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.airport])

        let pending = MKLocalSearch(request: request)
        search = pending
        Task { @MainActor in
            guard search === pending else { return }
            do {
                let response = try await pending.start()
                guard search === pending else { return }
                results = response.mapItems.filter { CLLocationCoordinate2DIsValid($0.placemark.coordinate) }
            } catch {
                guard search === pending else { return }
                if (error as? MKError)?.code != .placemarkNotFound {
                    message = "Apple Maps couldn’t complete the search. Check your connection and try again."
                }
            }
            search = nil
            if results.isEmpty && message == nil {
                message = "No airports found. Try the full airport name or a nearby city."
            }
        }
    }
}
