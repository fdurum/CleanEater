import Foundation

/// King County's Socrata inspection dataset (`r878-4sxa`, 2021 onward).
struct KingCountyInspections: Sendable {
    private static let endpoint = URL(string: "https://data.kingcounty.gov/resource/r878-4sxa.json")!
    /// Business IDs per request, keeping URLs a sane length. Chunks run in parallel.
    private static let chunkSize = 250

    var session: URLSession = .shared

    /// Every inspection row for these businesses on or after `windowStart`.
    func rows(for businessIDs: [String], since windowStart: Date) async throws -> [InspectionRow] {
        let start = Self.timestamp(windowStart)
        return try await fetchInChunks(businessIDs) { list in
            [
                // Only the columns InspectionRow decodes, which halves the download.
                URLQueryItem(name: "$select", value: "business_id,inspection_serial_num,inspection_date,inspection_type,inspection_closed_business,violation_type,violation_description,grade"),
                URLQueryItem(name: "$where", value: "inspection_date >= '\(start)' AND business_id in (\(list))"),
                URLQueryItem(name: "$limit", value: "50000"),
            ]
        }
    }

    /// Each business's full record of inspection dates, at any date, with how many
    /// violations each one found.
    func history(for businessIDs: [String]) async throws -> [String: InspectionHistory] {
        let rows: [Visit] = try await fetchInChunks(businessIDs) { list in
            [
                URLQueryItem(name: "$select", value: "business_id, inspection_date, grade, count(violation_type) as violations, count(violation_description) as descriptions"),
                URLQueryItem(name: "$where", value: "business_id in (\(list))"),
                URLQueryItem(name: "$group", value: "business_id, inspection_date, grade"),
                URLQueryItem(name: "$limit", value: "50000"),
            ]
        }
        return Dictionary(grouping: rows, by: \.business_id).mapValues { visits in
            InspectionHistory(visits: visits.map {
                (date: $0.inspection_date, violations: max(Int($0.violations) ?? 0, Int($0.descriptions) ?? 0), grade: $0.grade)
            })
        }
    }

    /// One inspection date; Socrata returns the counts as strings.
    private struct Visit: Decodable {
        let business_id: String
        let inspection_date: Date
        let grade: String?
        let violations: String
        let descriptions: String
    }

    private func fetchInChunks<Row: Decodable & Sendable>(
        _ businessIDs: [String],
        query: @escaping @Sendable (_ quotedIDList: String) -> [URLQueryItem]
    ) async throws -> [Row] {
        let ids = Array(Set(businessIDs.filter { !$0.isEmpty }))
        let chunks = stride(from: 0, to: ids.count, by: Self.chunkSize).map {
            ids[$0..<min($0 + Self.chunkSize, ids.count)]
                .map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" }
                .joined(separator: ",")
        }
        return try await withThrowingTaskGroup(of: [Row].self) { group in
            for list in chunks {
                var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
                components.queryItems = query(list)
                let url = components.url!
                group.addTask { try await fetch(url) }
            }
            var all: [Row] = []
            for try await rows in group { all += rows }
            return all
        }
    }

    private func fetch<Row: Decodable>(_ url: URL) async throws -> [Row] {
        let (data, response) = try await session.data(from: url)
        try KingCountyError.check(response)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            // Socrata floating timestamps, e.g. "2024-03-05T00:00:00.000".
            guard let date = Self.responseFormatter.date(from: String(text.prefix(19))) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized date: \(text)")
            }
            return date
        }
        return try decoder.decode([Row].self, from: data)
    }

    private static func timestamp(_ date: Date) -> String {
        responseFormatter.string(from: date)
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
