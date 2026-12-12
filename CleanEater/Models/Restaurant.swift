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

    /// Google's details, unless Google's name shows they describe a different place,
    /// such as the apartment building a restaurant is in.
    var matchedGoogle: GoogleDetails? {
        guard let google else { return nil }
        // Answers from older rules can be for the building, or a neighbour, not the restaurant.
        if google.isFromOlderRules, let googleName = google.googleName,
           !BusinessName.plausiblySame(kingCounty: name, google: googleName) {
            return nil
        }
        return google
    }

    /// Google hasn't been asked yet, or its saved answer should be asked for again.
    var needsGoogleLookup: Bool {
        guard let google else { return true }
        return google.needsRecheck || matchedGoogle == nil
    }

    var cuisine: String? { matchedGoogle?.cuisine }
    var rating: Double? { matchedGoogle?.rating }
    var ratingCount: Int? { matchedGoogle?.ratingCount }
    var priceLevel: Int? { matchedGoogle?.priceLevel }

    /// The name people know it by, for searching other sites: Google's when available,
    /// otherwise King County's without chain store numbers.
    var publicName: String {
        if let name = matchedGoogle?.name, !name.isEmpty { return name }
        return kingCountyName
    }

    /// For display: Google's name, or King County's all-caps name in title case without
    /// legal suffixes ("EL GAUCHO SEATTLE LLC" → "El Gaucho Seattle").
    var displayName: String {
        if let name = matchedGoogle?.name, !name.isEmpty { return name }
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
    /// Which version of the matching rules chose this answer; nil for answers saved
    /// before Google's results were checked against King County's name and address.
    var matchVersion: Int?

    var name: String? { googleName }

    static let currentMatchVersion = 3

    /// Chosen by older matching rules.
    var isFromOlderRules: Bool { matchVersion != Self.currentMatchVersion }

    /// Chosen by older rules and too thin to check: "nothing found", or saved before the
    /// app asked Google for the name. Worth asking again.
    var needsRecheck: Bool { isFromOlderRules && googleName == nil }
}

/// Whether Google's name for a place is plausibly the business King County inspected.
/// Google sometimes answers an address search with the building instead, such as
/// "Vin Apartments" for "FREMONT HARVEST" at the same address.
enum BusinessName {
    static func plausiblySame(kingCounty: String, google: String) -> Bool {
        let county = words(kingCounty), place = words(google)
        guard !county.isEmpty, !place.isEmpty else { return false }
        // "KOKKA KU" vs "Kokka Ku Japanese Steak House"; "PETOSKEYS" vs "Petoskey's".
        let countyJoined = county.joined(), placeJoined = place.joined()
        if countyJoined.contains(placeJoined) || placeJoined.contains(countyJoined) { return true }
        // "ELIPS LLC DBA PHO WORLD" vs "Pho World": a distinctive word in common.
        return !Set(county.filter(isDistinctive)).isDisjoint(with: place.filter(isDistinctive))
    }

    /// The same street number and street: "4106 STONE WAY N, 104" and
    /// "4106 Stone Way N Ste 104, Seattle, WA 98103, USA".
    static func sameStreet(kingCounty: String?, google: String?) -> Bool {
        guard let kingCounty, let google else { return false }
        let countyStreet = kingCounty.split(separator: ",", maxSplits: 1).first.map(String.init) ?? kingCounty
        let county = words(countyStreet), place = words(google)
        return county.count >= 2 && place.count >= 2 && county[0].allSatisfy(\.isNumber)
            && county[0] == place[0] && county[1] == place[1]
    }

    /// Whether the suites match; nil when either address doesn't give one.
    static func sameSuite(kingCounty: String?, google: String?) -> Bool? {
        guard let kingCounty, let google,
              let countyUnit = unit(inKingCounty: kingCounty), let placeUnit = unit(inGoogle: google) else { return nil }
        return countyUnit == placeUnit
    }

    /// "4106 STONE WAY N, 104" → "104"; "4336 ROOSEVELT WAY NE, #E" → "E".
    private static func unit(inKingCounty address: String) -> String? {
        let parts = address.split(separator: ",", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return words(String(parts[1])).last
    }

    /// The word after "#", "Suite", "Ste", "Unit" or "Apt".
    private static func unit(inGoogle address: String) -> String? {
        let street = address.split(separator: ",").first.map(String.init) ?? address
        let spaced = street.replacingOccurrences(of: "#", with: " UNIT ")
        let parts = words(spaced)
        guard let index = parts.firstIndex(where: { ["UNIT", "SUITE", "STE", "APT"].contains($0) }),
              index + 1 < parts.count else { return nil }
        return parts[index + 1]
    }

    /// Upper-cased letters and digits, with apostrophes dropped so "Petoskey's" is one word.
    private static func words(_ name: String) -> [String] {
        name.uppercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func isDistinctive(_ word: String) -> Bool {
        word.count >= 3 && !genericWords.contains(word)
    }

    private static let genericWords: Set<String> = [
        "THE", "AND", "LLC", "INC", "CORP", "LTD", "DBA", "COMPANY",
        "RESTAURANT", "RESTAURANTS", "CAFE", "BAR", "GRILL", "KITCHEN", "FOOD", "FOODS",
        "SEATTLE", "BELLEVUE", "STORE", "SHOP", "HOUSE", "MARKET",
    ]
}
