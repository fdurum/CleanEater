import Foundation

/// King County's Socrata inspection dataset (`r878-4sxa`, 2021 onward), downloaded whole
/// as one summary row per inspection visit.
struct KingCountyInspections: Sendable {
    private static let endpoint = URL(string: "https://data.kingcounty.gov/resource/r878-4sxa.json")!
    /// Rows per request when paging through the dataset.
    private static let pageSize = 50_000

    var session: URLSession = .shared

    /// When King County last changed the dataset, to skip downloads when nothing's new.
    func lastChanged() async throws -> Date? {
        let rows: [LastChanged] = try await fetch([
            URLQueryItem(name: "$select", value: "max(:updated_at) as changed"),
        ])
        return rows.first?.changed
    }

    /// Every inspection visit on record, by business ID, oldest first. One visit has a row
    /// per violation in the dataset; these are grouped back into visits.
    func allVisits() async throws -> [String: [InspectionVisit]] {
        var rows: [Visit] = []
        while true {
            let page: [Visit] = try await fetch([
                URLQueryItem(name: "$select", value: "business_id, inspection_date, grade, max(inspection_closed_business) as closed, count(violation_type) as violations, count(violation_description) as descriptions"),
                URLQueryItem(name: "$group", value: "business_id, inspection_date, grade"),
                URLQueryItem(name: "$order", value: "business_id, inspection_date, grade"),
                URLQueryItem(name: "$limit", value: String(Self.pageSize)),
                URLQueryItem(name: "$offset", value: String(rows.count)),
            ])
            rows += page
            if page.count < Self.pageSize { break }
        }
        return Dictionary(grouping: rows, by: \.business_id).mapValues { visits in
            visits.map { visit in
                InspectionVisit(
                    date: visit.inspection_date,
                    grade: visit.grade,
                    // A violation row normally has both a type and a description; count either.
                    violations: max(Int(visit.violations) ?? 0, Int(visit.descriptions) ?? 0),
                    closed: visit.closed?.caseInsensitiveCompare("Yes") == .orderedSame
                )
            }
        }
    }

    /// Socrata returns aggregates as strings.
    private struct Visit: Decodable, Sendable {
        let business_id: String
        let inspection_date: Date
        let grade: String?
        let closed: String?
        let violations: String
        let descriptions: String
    }

    private struct LastChanged: Decodable, Sendable {
        let changed: Date?
    }

    private func fetch<Row: Decodable>(_ items: [URLQueryItem]) async throws -> [Row] {
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = items
        let (data, response) = try await session.data(from: components.url!)
        try KingCountyError.check(response)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            // Socrata timestamps: "2024-03-05T00:00:00.000" (floating) or with a "Z".
            guard let date = Self.responseFormatter.date(from: String(text.prefix(19))) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date: \(text)")
            }
            return date
        }
        return try decoder.decode([Row].self, from: data)
    }

    private static let responseFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()
}

enum KingCountyError: LocalizedError {
    case badResponse(statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .badResponse(let statusCode):
            return "King County's data service returned an error (\(statusCode)). Try again in a moment."
        }
    }

    static func check(_ response: URLResponse) throws {
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(statusCode) else { throw badResponse(statusCode: statusCode) }
    }
}
