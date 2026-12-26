import SwiftUI

/// Every answer from Google the app has saved, which won't be paid for again until it expires.
struct GoogleCacheView: View {
    static let windowID = "google-cache"

    @Environment(RestaurantStore.self) private var store
    @Environment(PinnedStore.self) private var pins
    @State private var rows: [Row] = []
    @State private var query = ""
    @State private var sortOrder = [KeyPathComparator(\Row.fetched, order: .reverse)]
    @State private var requestsToday = GoogleUsage.today

    var body: some View {
        let shown = rows.filter(matches).sorted(using: sortOrder)
        Table(shown, sortOrder: $sortOrder) {
            TableColumn("King County Name", value: \.kingCountyName)
            TableColumn("Google Name", value: \.googleName) { row in
                Text(row.googleName.isEmpty ? "No match" : row.googleName)
                    .foregroundStyle(row.googleName.isEmpty ? .secondary : .primary)
            }
            TableColumn("Cuisine", value: \.cuisine)
            TableColumn("Rating", value: \.rating) { row in
                Text(row.rating > 0 ? Format.rating(row.rating) : "\u{2014}")
            }
            .width(55)
            TableColumn("Price", value: \.price) { row in
                Text(row.price > 0 ? Format.priceSymbol(row.price) : "\u{2014}")
            }
            .width(45)
            TableColumn("Looked Up", value: \.fetched) { row in
                Text(row.fetched.formatted(date: .abbreviated, time: .shortened))
            }
            TableColumn("Expires", value: \.expires) { row in
                Text(row.expires.formatted(date: .abbreviated, time: .omitted))
            }
        }
        .searchable(text: $query, prompt: "Name or Cuisine")
        .navigationTitle("Saved Google Places")
        .navigationSubtitle(subtitle(shown.count))
        .toolbar {
            Button {
                Task { await reload() }
            } label: {
                Label("Reload", systemImage: "arrow.clockwise")
            }
            .help("Reload the saved answers")
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView("Nothing Saved Yet", systemImage: "tray",
                                       description: Text("Answers from Google are saved here for 30 days."))
            }
        }
        .task { await reload() }
    }

    private func subtitle(_ shown: Int) -> String {
        let unmatched = rows.filter { $0.googleName.isEmpty }.count
        let count = shown < rows.count ? "\(shown) of \(rows.count) saved" : "\(rows.count) saved"
        return "\(count), \(unmatched) with no Google match \u{00b7} \(requestsToday) of \(GoogleUsage.dailyLimit) Google requests used today"
    }

    private func matches(_ row: Row) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return true }
        return [row.kingCountyName, row.googleName, row.cuisine].contains { $0.localizedCaseInsensitiveContains(text) }
    }

    private func reload() async {
        let answers = await GoogleDetailsCache.shared.allAnswers()
        rows = answers.map { answer in
            let restaurant = store.restaurant(answer.id) ?? pins.restaurant(answer.id)
            return Row(
                id: answer.id,
                kingCountyName: restaurant?.name.capitalized ?? answer.id,
                googleName: answer.details.googleName ?? "",
                cuisine: answer.details.cuisine ?? "",
                rating: answer.details.rating ?? 0,
                price: answer.details.priceLevel ?? 0,
                fetched: answer.fetched,
                expires: answer.expires
            )
        }
        requestsToday = GoogleUsage.today
    }

    private struct Row: Identifiable {
        let id: String
        let kingCountyName: String
        let googleName: String
        let cuisine: String
        let rating: Double
        let price: Int
        let fetched: Date
        let expires: Date
    }
}
