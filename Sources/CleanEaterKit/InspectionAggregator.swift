import Foundation

/// Collapses the multi-row-per-inspection shape of the King County dataset into a
/// single compliance summary for one business.
public enum InspectionAggregator {
    /// - Parameters:
    ///   - rows: All inspection rows already known to belong to one business
    ///     (see `RestaurantMatcher`), in any order, any date range.
    ///   - cutoff: Only rows on or after this date count toward the summary.
    public static func summarize(rows: [FoodEstablishmentInspection], since cutoff: Date) -> RestaurantComplianceSummary {
        let inWindow = rows.filter { $0.inspectionDate >= cutoff }

        // The dataset repeats a row per violation, so one inspection "event" is
        // identified by King County's own per-visit serial number rather than by row
        // count. Fall back to date + type if a row is ever missing that field.
        let inspectionEvents = Set(inWindow.map { row -> InspectionEventKey in
            if let serial = row.inspectionSerialNumber, !serial.isEmpty {
                return .serial(serial)
            }
            return .dateAndType(date: row.inspectionDate, type: row.inspectionType ?? "")
        })

        let violationCount = inWindow.filter { $0.isViolationRow }.count
        let mostRecentRow = inWindow.max { $0.inspectionDate < $1.inspectionDate }
        let wasEverClosed = inWindow.contains { $0.inspectionClosedBusiness }
        // Business ID doesn't depend on the lookback window, so pull it from any row
        // that has one rather than just the ones that fall inside `cutoff`.
        let businessID = rows.lazy.compactMap(\.businessID).first

        return RestaurantComplianceSummary(
            inspectionCount: inspectionEvents.count,
            violationCount: violationCount,
            mostRecentInspectionDate: mostRecentRow?.inspectionDate,
            wasEverClosed: wasEverClosed,
            businessID: businessID,
            lastGrade: mostRecentRow?.grade
        )
    }

    /// Splits a pool of rows spanning many different businesses (e.g. everything King
    /// County has in a set of zip codes) into one `summarize` call per business, using
    /// `businessID` to tell them apart — falling back to name+address for the rare row
    /// missing one. Order is unspecified; callers sort as needed.
    public static func groupedByBusiness(rows: [FoodEstablishmentInspection], since cutoff: Date) -> [GroupedInspection] {
        Dictionary(grouping: rows, by: businessKey).values.map { groupRows in
            let representative = groupRows.max { $0.inspectionDate < $1.inspectionDate } ?? groupRows[0]
            return GroupedInspection(
                name: representative.name,
                address: representative.address,
                city: representative.city,
                summary: summarize(rows: groupRows, since: cutoff)
            )
        }
    }

    private static func businessKey(_ row: FoodEstablishmentInspection) -> String {
        if let businessID = row.businessID, !businessID.isEmpty {
            return businessID
        }
        return "\(row.name)|\(row.address ?? "")"
    }

    private enum InspectionEventKey: Hashable {
        case serial(String)
        case dateAndType(date: Date, type: String)
    }
}

/// One business's rows, already narrowed out of a larger pool by `groupedByBusiness`,
/// plus its compliance summary. Still needs a coordinate (from geocoding the address)
/// before it can become a `PlaceCandidate`.
public struct GroupedInspection: Sendable {
    public let name: String
    public let address: String?
    public let city: String?
    public let summary: RestaurantComplianceSummary
}
