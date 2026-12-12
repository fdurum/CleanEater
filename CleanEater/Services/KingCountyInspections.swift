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

    /// Each business's earliest inspection on record, at any date.
    func firstInspectionDates(for businessIDs: [String]) async throws -> [String: Date] {
        let rows: [FirstInspection] = try await fetchInChunks(businessIDs) { list in
            [
                URLQueryItem(name: "$select", value: "business_id, min(inspection_date) as first_inspection"),
                URLQueryItem(name: "$where", value: "business_id in (\(list))"),
                URLQueryItem(name: "$group", value: "business_id"),
                URLQueryItem(name: "$limit", value: "50000"),
            ]
        }
        return Dictionary(rows.map { ($0.business_id, $0.first_inspection) }, uniquingKeysWith: min)
    }

    /// Each business's most recent inspection with a violation, at any date. Businesses
    /// with no violation on record are missing from the result.
    func lastViolationDates(for businessIDs: [String]) async throws -> [String: Date] {
        let rows: [LastViolation] = try await fetchInChunks(businessIDs) { list in
            [
                URLQueryItem(name: "$select", value: "business_id, max(inspection_date) as last_violation"),
                URLQueryItem(name: "$where", value: "(violation_type IS NOT NULL OR violation_description IS NOT NULL) AND business_id in (\(list))"),
                URLQueryItem(name: "$group", value: "business_id"),
                URLQueryItem(name: "$limit", value: "50000"),
            ]
        }
        return Dictionary(rows.map { ($0.business_id, $0.last_violation) }, uniquingKeysWith: max)
    }

    private struct LastViolation: Decodable {
        let business_id: String
        let last_violation: Date
    }

    private struct FirstInspection: Decodable {
        let business_id: String
        let first_inspection: Date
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
