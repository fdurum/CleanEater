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
    static let empty = InspectionSummary(visits: [], windowStart: .distantPast)

    /// - Parameter visits: Every inspection on record for the business, at any date.
    init(visits: [InspectionVisit], windowStart: Date) {
        let inWindow = visits.filter { $0.date >= windowStart }
        let first = visits.map(\.date).min(), latest = visits.map(\.date).max()
        let lastViolation = visits.filter { $0.violations > 0 }.map(\.date).max()

        inspectionCount = inWindow.count
        violationCount = inWindow.reduce(0) { $0 + $1.violations }
        mostRecentInspectionDate = latest
        mostRecentGrade = visits.filter { $0.date == latest }.compactMap(\.grade).first
        wasClosed = inWindow.contains(where: \.closed)
        firstInspectionOnRecord = first
        lastViolationOnRecord = lastViolation
        cleanRunStart = lastViolation.map { last in
            visits.filter { $0.date > last }.map(\.date).min()
        } ?? first
        self.windowStart = windowStart
    }
}

/// One inspection visit, summarised: its date, King County's grade, how many violations
/// it found, and whether it closed the business.
struct InspectionVisit: Hashable, Codable, Sendable {
    let date: Date
    let grade: String?
    let violations: Int
    let closed: Bool
}
