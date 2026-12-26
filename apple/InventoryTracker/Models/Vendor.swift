import Foundation
import SwiftData

@Model
final class Vendor {
    var id: String = UUID().uuidString.lowercased()
    var name: String = ""
    var contactName: String = ""
    var phone: String = ""
    var email: String = ""
    var address: String = ""
    var notes: String = ""
    var createdAt: String = ""
    /// Names this entry absorbed when duplicates were combined, one per line.
    var otherNamesText: String = ""
    /// What each absorbed duplicate looked like, kept so it can be separated again.
    var absorbedJSON: String = ""
    var website: String = ""
    @Attribute(.externalStorage) var logoData: Data?
    /// The website the current logo was looked up from.
    var logoWebsite: String = ""

    @Relationship(deleteRule: .nullify, inverse: \Purchase.vendor)
    var purchases: [Purchase]? = []

    init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        contactName: String = "",
        phone: String = "",
        email: String = "",
        address: String = "",
        notes: String = "",
        createdAt: String = Day.today
    ) {
        self.id = id
        self.name = name
        self.contactName = contactName
        self.phone = phone
        self.email = email
        self.address = address
        self.notes = notes
        self.createdAt = createdAt
    }

    var absorbed: [AbsorbedEntry] {
        get { AbsorbedEntry.decode(absorbedJSON) }
        set { absorbedJSON = AbsorbedEntry.encode(newValue) }
    }

    var otherNames: [String] {
        get { otherNamesText.split(separator: "\n").map(String.init) }
        set { otherNamesText = newValue.joined(separator: "\n") }
    }

    var orderCount: Int { Set((purchases ?? []).map(\.orderKey)).count }

    var lastOrderDate: String? {
        (purchases ?? []).map(\.date).max()
    }
}
