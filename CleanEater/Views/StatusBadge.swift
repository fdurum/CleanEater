import SwiftUI

/// "Clean", "Excellent", or the violations, colored to match.
struct StatusBadge: View {
    let inspections: InspectionSummary

    var body: some View {
        Label {
            Text(Self.title(inspections))
        } icon: {
            Image(systemName: Self.symbol(inspections.standing))
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(Self.color(inspections.standing))
    }

    static func title(_ inspections: InspectionSummary) -> String {
        switch inspections.standing {
        case .clean: return "Clean"
        case .excellent: return "Excellent"
        case .other:
            let count = inspections.violationCount
            if count > 0 { return "\(count) violation\(count == 1 ? "" : "s")" }
            return inspections.mostRecentGrade ?? "Not graded"
        }
    }

    static func symbol(_ standing: InspectionSummary.Standing) -> String {
        switch standing {
        case .clean: return "checkmark.seal.fill"
        case .excellent: return "star.fill"
        case .other: return "exclamationmark.triangle.fill"
        }
    }

    static func color(_ standing: InspectionSummary.Standing) -> Color {
        switch standing {
        case .clean: return .green
        case .excellent: return .blue
        case .other: return .orange
        }
    }
}
