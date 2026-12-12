import Foundation

/// One row of King County's "Food Establishment Inspection Data" (Socrata dataset
/// `r878-4sxa`). An inspection produces one row per violation, or a single row with no
/// violation when it was clean. Only the columns the app uses are decoded.
struct InspectionRow: Decodable, Sendable {
    /// King County's ID for the business location, e.g. "PFE-PR-3147569".
    let businessID: String?
    /// King County's ID for the inspection visit, shared by all of its violation rows.
    let inspectionSerialNumber: String?
    let inspectionDate: Date
    let inspectionType: String?
    let closedBusiness: Bool
    let violationType: String?
    let violationDescription: String?
    /// King County's grade for the inspection, e.g. "Excellent".
    let grade: String?

    var isViolation: Bool {
        [violationType, violationDescription].contains { value in
            !(value?.trimmingCharacters(in: .whitespaces).isEmpty ?? true)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case businessID = "business_id"
        case inspectionSerialNumber = "inspection_serial_num"
        case inspectionDate = "inspection_date"
        case inspectionType = "inspection_type"
        case closedBusiness = "inspection_closed_business"
        case violationType = "violation_type"
        case violationDescription = "violation_description"
        case grade
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        businessID = try container.decodeIfPresent(String.self, forKey: .businessID)
        inspectionSerialNumber = try container.decodeIfPresent(String.self, forKey: .inspectionSerialNumber)
        inspectionDate = try container.decode(Date.self, forKey: .inspectionDate)
        inspectionType = try container.decodeIfPresent(String.self, forKey: .inspectionType)
        violationType = try container.decodeIfPresent(String.self, forKey: .violationType)
        violationDescription = try container.decodeIfPresent(String.self, forKey: .violationDescription)
        grade = try container.decodeIfPresent(String.self, forKey: .grade)
        // Comes back as "Yes"/"No" text; accept a real boolean too.
        if let flag = try? container.decodeIfPresent(Bool.self, forKey: .closedBusiness) {
            closedBusiness = flag
        } else {
            let text = try container.decodeIfPresent(String.self, forKey: .closedBusiness) ?? ""
            closedBusiness = ["yes", "true", "y", "1"].contains(text.lowercased())
        }
    }
}
