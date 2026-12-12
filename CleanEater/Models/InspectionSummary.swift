import Foundation

/// A business's King County inspection record: the lookback window, plus its whole
/// history for the clean age.
struct InspectionSummary: Hashable, Codable, Sendable {
    /// Inspection visits in the window (not rows — one visit has a row per violation).
    let inspectionCount: Int
    let violationCount: Int
    /// The most recent inspection on record, at any date.
    let mostRecentInspectionDate: Date?
    /// King County's grade on the most recent inspection on record, e.g. "Excellent".
    let mostRecentGrade: String?
    /// Closed by the health department at some point in the window.
    let wasClosed: Bool
    /// The earliest inspection King County has on record, at any date.
    let firstInspectionOnRecord: Date?
    /// The most recent inspection with a violation, at any date; nil if none on record.
    let lastViolationOnRecord: Date?
    /// The oldest inspection in the current run of zero-violation inspections: the first
    /// one after the last violation, or the first on record if there was never one. Nil
    /// when the latest inspection found violations.
    let cleanRunStart: Date?
    /// When the lookback window began. Nil in pins saved before it was recorded, until
    /// they're refreshed.
    let windowStart: Date?

    /// The latest inspection was graded "Excellent".
    var isExcellent: Bool {
        mostRecentGrade?.caseInsensitiveCompare("Excellent") == .orderedSame
    }

    /// Clean: no violations for at least the whole lookback window (the clean age covers
    /// it), and "Excellent" on the latest inspection. Without a clean age, not clean.
    var isClean: Bool {
        guard let cleanRunStart, let windowStart else { return false }
        return cleanRunStart <= windowStart && isExcellent
    }

    var standing: Standing {
        isClean ? .clean : isExcellent ? .excellent : .other
    }

    /// Clean includes Excellent: every clean restaurant is graded Excellent.
    enum Standing: Int, Comparable, Sendable {
        case clean, excellent, other

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// For a business not yet looked up.
    static let empty = InspectionSummary(rows: [], windowStart: .distantPast, history: nil)

    /// - Parameter rows: This business's rows; any outside the window are ignored.
    /// - Parameter history: Every inspection on record, for the clean age and latest grade.
    init(rows: [InspectionRow], windowStart: Date, history: InspectionHistory?) {
        let inWindow = rows.filter { $0.inspectionDate >= windowStart }
        // Group rows into visits by King County's visit ID, falling back to date + type.
        let visits = Set(inWindow.map { row in
            row.inspectionSerialNumber.flatMap { $0.isEmpty ? nil : $0 }
                ?? "\(row.inspectionDate.timeIntervalSince1970)|\(row.inspectionType ?? "")"
        })
        let mostRecentInWindow = inWindow.max { $0.inspectionDate < $1.inspectionDate }

        inspectionCount = visits.count
        violationCount = inWindow.filter(\.isViolation).count
        mostRecentInspectionDate = history?.latestInspection ?? mostRecentInWindow?.inspectionDate
        mostRecentGrade = history?.latestGrade ?? mostRecentInWindow?.grade
        wasClosed = inWindow.contains(where: \.closedBusiness)
        firstInspectionOnRecord = history?.firstInspection
        lastViolationOnRecord = history?.lastViolation
        cleanRunStart = history?.cleanRunStart
        self.windowStart = windowStart
    }
}

/// A business's inspection dates at any date, with how many violations each found.
struct InspectionHistory: Sendable {
    let firstInspection: Date?
    let latestInspection: Date?
    let latestGrade: String?
    let lastViolation: Date?
    let cleanRunStart: Date?

    init(visits: [(date: Date, violations: Int, grade: String?)]) {
        let dates = visits.map(\.date)
        let first = dates.min(), latest = dates.max()
        let lastViolation = visits.filter { $0.violations > 0 }.map(\.date).max()
        firstInspection = first
        latestInspection = latest
        latestGrade = visits.filter { $0.date == latest }.compactMap(\.grade).first
        self.lastViolation = lastViolation
        cleanRunStart = lastViolation.map { last in
            visits.filter { $0.date > last }.map(\.date).min()
        } ?? first
    }
}
