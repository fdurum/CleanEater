import Foundation

/// A business's King County inspection record over the lookback window.
struct InspectionSummary: Hashable, Codable, Sendable {
    /// Inspection visits in the window (not rows — one visit has a row per violation).
    let inspectionCount: Int
    let violationCount: Int
    let mostRecentInspectionDate: Date?
    /// King County's grade on the most recent inspection, e.g. "Excellent".
    let mostRecentGrade: String?
    /// Closed by the health department at some point in the window.
    let wasClosed: Bool
    /// The earliest inspection King County has on record, at any date.
    let firstInspectionOnRecord: Date?
    /// Already being inspected before the window began, so the record covers all of
    /// it rather than just since the business opened.
    let historyCoversWindow: Bool

    /// At least one inspection in the window, no violations, never closed, and
    /// King County's "Excellent" grade on the most recent one.
    var isClean: Bool {
        inspectionCount > 0
            && violationCount == 0
            && !wasClosed
            && mostRecentGrade?.caseInsensitiveCompare("Excellent") == .orderedSame
    }

    /// For a business not yet looked up.
    static let empty = InspectionSummary(rows: [], windowStart: .distantPast, firstInspectionOnRecord: nil)

    /// - Parameter rows: This business's rows; any outside the window are ignored.
    init(rows: [InspectionRow], windowStart: Date, firstInspectionOnRecord: Date?) {
        let inWindow = rows.filter { $0.inspectionDate >= windowStart }
        // Group rows into visits by King County's visit ID, falling back to date + type.
        let visits = Set(inWindow.map { row in
            row.inspectionSerialNumber.flatMap { $0.isEmpty ? nil : $0 }
                ?? "\(row.inspectionDate.timeIntervalSince1970)|\(row.inspectionType ?? "")"
        })
        let mostRecent = inWindow.max { $0.inspectionDate < $1.inspectionDate }

        inspectionCount = visits.count
        violationCount = inWindow.filter(\.isViolation).count
        mostRecentInspectionDate = mostRecent?.inspectionDate
        mostRecentGrade = mostRecent?.grade
        wasClosed = inWindow.contains(where: \.closedBusiness)
        self.firstInspectionOnRecord = firstInspectionOnRecord
        historyCoversWindow = firstInspectionOnRecord.map { $0 <= windowStart } ?? false
    }
}
