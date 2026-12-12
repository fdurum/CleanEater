import SwiftUI

/// "Clean" or "3 violations", colored to match.
struct StatusBadge: View {
    let inspections: InspectionSummary

    var body: some View {
        Label {
            if inspections.isClean {
                Text("Clean")
            } else {
                Text("\(inspections.violationCount) violation\(inspections.violationCount == 1 ? "" : "s")")
            }
        } icon: {
            Image(systemName: inspections.isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(inspections.isClean ? Color.green : Color.orange)
    }
}
