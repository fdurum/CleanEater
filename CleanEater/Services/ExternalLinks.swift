import Foundation

/// Links out to other sites about a restaurant.
enum ExternalLinks {
    /// King County's inspection map, filtered and zoomed to this business. The part
    /// after `#` is read by the map page itself, so this only works in a browser.
    static func kingCountyReport(for restaurant: Restaurant) -> URL? {
        let id = restaurant.id.replacingOccurrences(of: "'", with: "''")
        let clause = "where:dataSource_4-19cdd730adc-layer-18:Business_Record_ID='\(id)'"
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_")
        guard let encoded = clause.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "https://experience.arcgis.com/experience/d7adc44a99e8406fbf86bdaf0a856136/page/Home-Page#data_s=\(encoded)&zoom_to_selection=true")
    }

    /// The place's own Google Maps page (rating, reviews) when Google gave us one,
    /// otherwise a Google Maps search for it. Kept short, since it ends up in messages.
    static func googleMaps(for restaurant: Restaurant) -> URL? {
        if let direct = restaurant.matchedGoogle?.googleMapsURL,
           var components = URLComponents(url: direct, resolvingAgainstBaseURL: false) {
            // Only the place ID matters; Google appends a long tracking parameter.
            components.queryItems = components.queryItems?.filter { $0.name == "cid" }
            return components.url ?? direct
        }
        // A readable search link: "https://maps.google.com/?q=Swel+Restaurant+3417+Evanston+Ave+N+Seattle+WA".
        let words = "\(restaurant.displayName) \(restaurant.displayAddress ?? "") WA"
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'-")).inverted)
            .filter { !$0.isEmpty }
        let query = words.compactMap { $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) }.joined(separator: "+")
        return URL(string: "https://maps.google.com/?q=\(query)")
    }

    /// A Yelp search, which usually puts the restaurant first. Yelp has no free way to
    /// link to a business directly.
    static func yelpSearch(for restaurant: Restaurant) -> URL? {
        var components = URLComponents(string: "https://www.yelp.com/search")!
        components.queryItems = [
            URLQueryItem(name: "find_desc", value: restaurant.publicName),
            URLQueryItem(name: "find_loc", value: restaurant.searchLocation),
        ]
        return components.url
    }
}
