import Foundation

/// The ArcGIS layer behind King County's public inspection map: every food business, with
/// its location (which the inspection dataset lacks) and risk category.
struct KingCountyBusinessMap: Sendable {
    private static let endpoint = URL(string: "https://services.arcgis.com/Ej0PsM5Aw677QF1W/arcgis/rest/services/EPL_BusinessPoint/FeatureServer/0/query")!

    var session: URLSession = .shared

    /// Every active business in King County. The layer returns at most 2,000 per
    /// request, so this pages through them in order.
    func allActiveBusinesses() async throws -> [BusinessListing] {
        var all: [BusinessListing] = []
        while true {
            let page = try await query([
                URLQueryItem(name: "where", value: "Business_Status = 'Active'"),
                URLQueryItem(name: "orderByFields", value: "OBJECTID"),
                URLQueryItem(name: "resultOffset", value: String(all.count)),
                URLQueryItem(name: "resultRecordCount", value: String(Self.pageSize)),
            ])
            all += page.listings
            if !page.truncated || page.listings.isEmpty { return all }
        }
    }

    private static let pageSize = 2000

    /// Active businesses at a street address, whatever their suite: "4106 STONE WAY N".
    func businesses(atStreet street: String) async throws -> [BusinessListing] {
        let escaped = street.uppercased().replacingOccurrences(of: "'", with: "''")
            .replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "")
        return try await query([
            URLQueryItem(name: "where", value: "Business_Status = 'Active' AND UPPER(Business_Address) LIKE '\(escaped)%'"),
        ]).listings
    }

    /// Upper-cased letters and digits only, which also keeps quotes and wildcards out of the query.
    static func searchWords(in text: String) -> [String] {
        text.uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private func query(_ items: [URLQueryItem]) async throws -> (listings: [BusinessListing], truncated: Bool) {
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = items + [
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "outFields", value: "Business_Record_ID,Business_Name,Business_Address,Business_City,Business_Establishment_Descr"),
            URLQueryItem(name: "returnGeometry", value: "true"),
        ]
        let (data, response) = try await session.data(from: components.url!)
        try KingCountyError.check(response)

        let decoded = try JSONDecoder().decode(QueryResponse.self, from: data)
        let listings = decoded.features.compactMap { feature -> BusinessListing? in
            let attributes = feature.attributes
            guard let id = attributes.Business_Record_ID,
                  let name = attributes.Business_Name,
                  let point = feature.geometry else { return nil }
            return BusinessListing(
                id: id,
                name: name,
                address: attributes.Business_Address,
                city: attributes.Business_City,
                coordinate: Coordinate(latitude: point.y, longitude: point.x),
                riskCategory: Self.riskCategory(in: attributes.Business_Establishment_Descr)
            )
        }
        return (listings, decoded.exceededTransferLimit ?? false)
    }

    /// From descriptions like "Seating 13-50 - Risk Category III" or "School Lunch
    /// Program - Risk II".
    static func riskCategory(in description: String?) -> Int? {
        guard let description,
              let match = description.range(of: #"Risk (Category )?I{1,3}\b"#, options: [.regularExpression, .caseInsensitive]),
              let numeral = description[match].split(separator: " ").last
        else { return nil }
        return ["I": 1, "II": 2, "III": 3][numeral.uppercased()]
    }

    private struct QueryResponse: Decodable {
        let features: [Feature]
        let exceededTransferLimit: Bool?

        struct Feature: Decodable {
            let attributes: Attributes
            let geometry: Point?
        }

        struct Attributes: Decodable {
            let Business_Record_ID: String?
            let Business_Name: String?
            let Business_Address: String?
            let Business_City: String?
            let Business_Establishment_Descr: String?
        }

        struct Point: Decodable {
            let x: Double
            let y: Double
        }
    }
}
