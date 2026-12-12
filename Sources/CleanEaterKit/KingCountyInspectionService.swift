import Foundation

public enum KingCountyInspectionServiceError: Error, Equatable {
    case invalidQuery
    case badResponse(statusCode: Int)
}

public protocol KingCountyInspectionServiceProtocol: Sendable {
    /// Fetches inspection rows for businesses whose name contains `name` (case
    /// insensitive), inspected on or after `cutoff`. Returns raw rows that still need
    /// to be narrowed down with `RestaurantMatcher`, since name search can return
    /// multiple locations of a chain.
    func fetchInspections(matchingName name: String, since cutoff: Date, limit: Int) async throws -> [FoodEstablishmentInspection]

    /// Fetches inspection rows for the given King County `business_id`s, inspected on
    /// or after `cutoff`, mixed together.
    func fetchInspections(businessIDs: [String], since cutoff: Date) async throws -> [FoodEstablishmentInspection]

    /// The date of each business's earliest inspection on record (any date), keyed by
    /// `business_id`.
    func fetchFirstInspectionDates(businessIDs: [String]) async throws -> [String: Date]
}

/// Client for King County's Socrata "Food Establishment Inspection Data" API
/// (current dataset id `r878-4sxa`, https://data.kingcounty.gov/resource/r878-4sxa.json).
///
/// See the note on `FoodEstablishmentInspection` regarding field-name verification.
public final class KingCountyInspectionService: KingCountyInspectionServiceProtocol, @unchecked Sendable {
    public static let currentDatasetID = "r878-4sxa"

    private let baseURL: URL
    private let session: URLSession

    public init(datasetID: String = KingCountyInspectionService.currentDatasetID, session: URLSession = .shared) {
        self.baseURL = URL(string: "https://data.kingcounty.gov/resource/\(datasetID).json")!
        self.session = session
    }

    public func fetchInspections(matchingName name: String, since cutoff: Date, limit: Int = 1000) async throws -> [FoodEstablishmentInspection] {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw KingCountyInspectionServiceError.invalidQuery
        }
        let escapedName = Self.soqlEscaped(trimmedName)
        let whereClause = "upper(name) like upper('%\(escapedName)%')"
        let url = try Self.buildURL(baseURL: baseURL, whereClause: whereClause, since: cutoff, limit: limit)
        return try await fetch(url)
    }

    public func fetchInspections(businessIDs: [String], since cutoff: Date) async throws -> [FoodEstablishmentInspection] {
        let ids = Array(Set(businessIDs.filter { !$0.isEmpty }))
        guard !ids.isEmpty else { return [] }

        // Chunked so each request's URL stays a sane length; chunks run in parallel.
        let chunkSize = 250
        let urls = try stride(from: 0, to: ids.count, by: chunkSize).map { start in
            let chunk = ids[start..<min(start + chunkSize, ids.count)]
            let list = chunk.map { "'\(Self.soqlEscaped($0))'" }.joined(separator: ",")
            return try Self.buildURL(baseURL: baseURL, whereClause: "business_id in (\(list))", since: cutoff, limit: 50000)
        }
        return try await withThrowingTaskGroup(of: [FoodEstablishmentInspection].self) { group in
            for url in urls {
                group.addTask { try await self.fetch(url) }
            }
            var rows: [FoodEstablishmentInspection] = []
            for try await chunkRows in group {
                rows.append(contentsOf: chunkRows)
            }
            return rows
        }
    }

    public func fetchFirstInspectionDates(businessIDs: [String]) async throws -> [String: Date] {
        let ids = Array(Set(businessIDs.filter { !$0.isEmpty }))
        guard !ids.isEmpty else { return [:] }

        let chunkSize = 250
        let urls = try stride(from: 0, to: ids.count, by: chunkSize).map { start -> URL in
            let chunk = ids[start..<min(start + chunkSize, ids.count)]
            let list = chunk.map { "'\(Self.soqlEscaped($0))'" }.joined(separator: ",")
            guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
                throw KingCountyInspectionServiceError.invalidQuery
            }
            components.queryItems = [
                URLQueryItem(name: "$select", value: "business_id, min(inspection_date) as first_inspection"),
                URLQueryItem(name: "$where", value: "business_id in (\(list))"),
                URLQueryItem(name: "$group", value: "business_id"),
                URLQueryItem(name: "$limit", value: "50000"),
            ]
            guard let url = components.url else { throw KingCountyInspectionServiceError.invalidQuery }
            return url
        }

        return try await withThrowingTaskGroup(of: [FirstInspectionRow].self) { group in
            for url in urls {
                group.addTask { try await self.fetchRows(url, as: FirstInspectionRow.self) }
            }
            var dates: [String: Date] = [:]
            for try await rows in group {
                for row in rows { dates[row.businessID] = row.firstInspection }
            }
            return dates
        }
    }

    private struct FirstInspectionRow: Decodable {
        let businessID: String
        let firstInspection: Date

        enum CodingKeys: String, CodingKey {
            case businessID = "business_id"
            case firstInspection = "first_inspection"
        }
    }

    private func fetch(_ url: URL) async throws -> [FoodEstablishmentInspection] {
        try await fetchRows(url, as: FoodEstablishmentInspection.self)
    }

    private func fetchRows<Row: Decodable>(_ url: URL, as _: Row.Type) async throws -> [Row] {
        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw KingCountyInspectionServiceError.badResponse(statusCode: -1)
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw KingCountyInspectionServiceError.badResponse(statusCode: httpResponse.statusCode)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(Self.decodeSocrataDate)
        return try decoder.decode([Row].self, from: data)
    }

    /// Builds a SoQL query of the form:
    /// `?$where=(WHERE_CLAUSE) AND inspection_date >= 'CUTOFF'&$limit=...&$order=inspection_date DESC`
    static func buildURL(baseURL: URL, whereClause: String, since cutoff: Date, limit: Int) throws -> URL {
        guard limit > 0 else {
            throw KingCountyInspectionServiceError.invalidQuery
        }

        let cutoffLiteral = floatingTimestampFormatter.string(from: cutoff)
        let fullWhereClause = "(\(whereClause)) AND inspection_date >= '\(cutoffLiteral)'"

        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw KingCountyInspectionServiceError.invalidQuery
        }
        components.queryItems = [
            URLQueryItem(name: "$where", value: fullWhereClause),
            URLQueryItem(name: "$order", value: "inspection_date DESC"),
            URLQueryItem(name: "$limit", value: String(limit)),
        ]
        guard let url = components.url else {
            throw KingCountyInspectionServiceError.invalidQuery
        }
        return url
    }

    /// SoQL string literals are single-quoted; escape embedded quotes by doubling
    /// them (e.g. `O'Brien's` -> `O''Brien''s`) to avoid breaking out of the literal.
    private static func soqlEscaped(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "''")
    }

    private static let floatingTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    private static let responseDateFormatters: [DateFormatter] = {
        let withFraction = DateFormatter()
        withFraction.locale = Locale(identifier: "en_US_POSIX")
        withFraction.timeZone = TimeZone(identifier: "UTC")
        withFraction.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS"

        let withoutFraction = DateFormatter()
        withoutFraction.locale = Locale(identifier: "en_US_POSIX")
        withoutFraction.timeZone = TimeZone(identifier: "UTC")
        withoutFraction.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"

        let dateOnly = DateFormatter()
        dateOnly.locale = Locale(identifier: "en_US_POSIX")
        dateOnly.timeZone = TimeZone(identifier: "UTC")
        dateOnly.dateFormat = "yyyy-MM-dd"

        return [withFraction, withoutFraction, dateOnly]
    }()

    static func decodeSocrataDate(_ decoder: Decoder) throws -> Date {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        for formatter in responseDateFormatters {
            if let date = formatter.date(from: string) {
                return date
            }
        }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unrecognized Socrata date format: \(string)")
    }
}

public struct GeoBounds: Sendable {
    public let minLatitude: Double
    public let minLongitude: Double
    public let maxLatitude: Double
    public let maxLongitude: Double

    public init(minLatitude: Double, minLongitude: Double, maxLatitude: Double, maxLongitude: Double) {
        self.minLatitude = minLatitude
        self.minLongitude = minLongitude
        self.maxLatitude = maxLatitude
        self.maxLongitude = maxLongitude
    }
}

public struct KingCountyBusinessPoint: Sendable {
    public let businessID: String
    public let name: String
    public let address: String?
    public let city: String?
    public let coordinate: Coordinate
    /// King County's risk category, 1 (lowest) to 3 (highest).
    public let riskCategory: Int?

    public init(businessID: String, name: String, address: String?, city: String?, coordinate: Coordinate, riskCategory: Int?) {
        self.businessID = businessID
        self.name = name
        self.address = address
        self.city = city
        self.coordinate = coordinate
        self.riskCategory = riskCategory
    }
}

/// King County's own geocoded point for every food business — the ArcGIS feature layer
/// behind its public inspection map. Unlike the Socrata dataset, this has coordinates,
/// so a map region can be queried directly by bounding box.
public final class KingCountyBusinessMapService: @unchecked Sendable {
    private static let queryURL = URL(string: "https://services.arcgis.com/Ej0PsM5Aw677QF1W/arcgis/rest/services/EPL_BusinessPoint/FeatureServer/0/query")!

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// - Returns: Active businesses inside `bounds`, and whether the layer's per-request
    ///   cap (2000) cut the list short.
    public func fetchBusinesses(in bounds: GeoBounds) async throws -> (businesses: [KingCountyBusinessPoint], truncated: Bool) {
        var components = URLComponents(url: Self.queryURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "geometry", value: "\(bounds.minLongitude),\(bounds.minLatitude),\(bounds.maxLongitude),\(bounds.maxLatitude)"),
            URLQueryItem(name: "geometryType", value: "esriGeometryEnvelope"),
            URLQueryItem(name: "inSR", value: "4326"),
            URLQueryItem(name: "outSR", value: "4326"),
            URLQueryItem(name: "spatialRel", value: "esriSpatialRelIntersects"),
            URLQueryItem(name: "where", value: "Business_Status = 'Active'"),
            URLQueryItem(name: "outFields", value: "Business_Record_ID,Business_Name,Business_Address,Business_City,Business_Establishment_Descr"),
            URLQueryItem(name: "returnGeometry", value: "true"),
        ]
        let (data, response) = try await session.data(from: components.url!)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(statusCode) else {
            throw KingCountyInspectionServiceError.badResponse(statusCode: statusCode)
        }

        let decoded = try JSONDecoder().decode(QueryResponse.self, from: data)
        let businesses = decoded.features.compactMap { feature -> KingCountyBusinessPoint? in
            guard let id = feature.attributes.Business_Record_ID,
                  let name = feature.attributes.Business_Name,
                  let geometry = feature.geometry else { return nil }
            return KingCountyBusinessPoint(
                businessID: id,
                name: name,
                address: feature.attributes.Business_Address,
                city: feature.attributes.Business_City,
                coordinate: Coordinate(latitude: geometry.y, longitude: geometry.x),
                riskCategory: Self.riskCategory(fromDescription: feature.attributes.Business_Establishment_Descr)
            )
        }
        return (businesses, decoded.exceededTransferLimit ?? false)
    }

    /// Pulls the category out of descriptions like "Seating 13-50 - Risk Category III"
    /// or "School Lunch Program - Risk II".
    static func riskCategory(fromDescription description: String?) -> Int? {
        guard let description,
              let match = description.range(of: #"Risk (Category )?I{1,3}\b"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let numeral = description[match].split(separator: " ").last.map { $0.uppercased() }
        switch numeral {
        case "I": return 1
        case "II": return 2
        case "III": return 3
        default: return nil
        }
    }

    private struct QueryResponse: Decodable {
        let features: [Feature]
        let exceededTransferLimit: Bool?

        struct Feature: Decodable {
            let attributes: Attributes
            let geometry: Geometry?
        }

        struct Attributes: Decodable {
            let Business_Record_ID: String?
            let Business_Name: String?
            let Business_Address: String?
            let Business_City: String?
            let Business_Establishment_Descr: String?
        }

        struct Geometry: Decodable {
            let x: Double
            let y: Double
        }
    }
}
