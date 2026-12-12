import Foundation

/// A King County food business: where it is, its inspection record, and what Google
/// adds (cuisine, rating, price).
struct Restaurant: Identifiable, Hashable, Codable, Sendable {
    let listing: BusinessListing
    var inspections: InspectionSummary
    /// Nil until Google has been asked; an empty `GoogleDetails` means Google had nothing.
    var google: GoogleDetails?

    /// King County's business ID.
    var id: String { listing.id }
    var name: String { listing.name }
    var address: String? { listing.address }
    var city: String? { listing.city }
    var coordinate: Coordinate { listing.coordinate }
    var riskCategory: Int? { listing.riskCategory }

    var cuisine: String? { google?.cuisine }
    var rating: Double? { google?.rating }
    var ratingCount: Int? { google?.ratingCount }
    var priceLevel: Int? { google?.priceLevel }

    /// The name people know it by, for searching other sites: Google's when available,
    /// otherwise King County's without chain store numbers.
    var publicName: String {
        if let name = google?.name, !name.isEmpty { return name }
        return kingCountyName
    }

    /// For display: Google's name, or King County's all-caps name in title case without
    /// legal suffixes ("EL GAUCHO SEATTLE LLC" → "El Gaucho Seattle").
    var displayName: String {
        if let name = google?.name, !name.isEmpty { return name }
        return kingCountyName.localizedCapitalized
    }

    /// "3650 WALLINGFORD AVE N, SEATTLE" → "3650 Wallingford Ave N, Seattle": title case,
    /// keeping compass directions in capitals and ordinals like "45th" lowercase.
    var displayAddress: String? {
        guard let address else { return nil }
        let street = address.split(separator: " ").map { word -> String in
            let text = String(word)
            let bare = text.trimmingCharacters(in: .punctuationCharacters).uppercased()
            if ["N", "S", "E", "W", "NE", "NW", "SE", "SW"].contains(bare) { return text.uppercased() }
            if text.contains(where: \.isNumber) { return text.lowercased() }
            return text.localizedCapitalized
        }.joined(separator: " ")
        return [street, city?.localizedCapitalized].compactMap { $0 }.joined(separator: ", ")
    }

    /// King County's name without chain store numbers or legal suffixes:
    /// "#807 TUTTA BELLA" → "TUTTA BELLA", "SHAKE SHACK #1264" → "SHAKE SHACK",
    /// "EL GAUCHO SEATTLE LLC" → "EL GAUCHO SEATTLE".
    private var kingCountyName: String {
        name.replacingOccurrences(of: #"^#\s*\d+\s+|\s+#\s*[\d-]+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[,.]?\s+(LLC|L\.L\.C\.|INC|CORP|CO|LTD)\.?$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
    }

    /// "4336 Roosevelt Way NE, Seattle, WA"-style location for searches.
    var searchLocation: String {
        [address, city, "WA"]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}

/// A business as listed on King County's map: identity and location, no inspections.
struct BusinessListing: Hashable, Codable, Sendable {
    let id: String
    let name: String
    let address: String?
    let city: String?
    let coordinate: Coordinate
    /// 1 (lowest risk) to 3 (highest).
    let riskCategory: Int?
}

/// What Google Places knows about a restaurant.
struct GoogleDetails: Hashable, Codable, Sendable {
    var cuisine: String?
    /// Average user rating, 1.0–5.0.
    var rating: Double?
    var ratingCount: Int?
    /// 0 (free) to 4 (very expensive).
    var priceLevel: Int?
    /// The place's own Google Maps page.
    var googleMapsURL: URL?
    /// The name it goes by publicly.
    var googleName: String?

    var name: String? { googleName }

    /// Saved before the app asked Google for the name and link.
    var hasOutdatedCacheFormat: Bool { rating != nil && googleName == nil }
}
