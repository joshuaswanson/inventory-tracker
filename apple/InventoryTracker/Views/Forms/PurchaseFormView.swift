import SwiftData
import SwiftUI

struct PurchaseFormView: View {
    private let purchase: Purchase?
    @Query private var items: [Item]
    @Query private var vendors: [Vendor]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var itemID: String
    @State private var vendorID: String
    @State private var date: String
    @State private var quantity: String
    @State private var price: String
    @State private var productNumber: String
    @State private var expirationDate: String?
    @State private var receivedDate: String?
    @State private var notes: String
    @State private var errorMessage: String?

    init(purchase: Purchase?, preselectedItemID: String?) {
        self.purchase = purchase
        _itemID = State(initialValue: purchase?.item?.id ?? preselectedItemID ?? "")
        _vendorID = State(initialValue: purchase?.vendor?.id ?? "")
        _date = State(initialValue: purchase?.date ?? Day.today)
        _quantity = State(initialValue: "\(purchase?.quantity ?? 1)")
        _price = State(initialValue: purchase.map { "\($0.pricePerUnit)" } ?? "")
        _productNumber = State(initialValue: purchase?.productNumber ?? "")
        _expirationDate = State(initialValue: purchase?.expirationDate)
        _receivedDate = State(initialValue: purchase?.receivedDate)
        _notes = State(initialValue: purchase?.notes ?? "")
    }

    private var sortedItems: [Item] {
        items.sorted { orderedText($0.name, $1.name, ascending: true) }
    }

    private var sortedVendors: [Vendor] {
        vendors.sorted { orderedText($0.name, $1.name, ascending: true) }
    }

    private var parsedQuantity: Int? {
        Int(quantity.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil }
    }

    private var quantityError: String? {
        guard let purchase, let quantity = parsedQuantity, quantity < purchase.unitsTaken else { return nil }
        return "\(purchase.unitsTaken) from this batch are already used or counted."
    }

    private var parsedPrice: Double? {
        Double(price.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 0 ? $0 : nil }
    }

    var body: some View {
        FormSheet(
            title: purchase == nil ? "New Order" : "Edit Order",
            canSave: !itemID.isEmpty && parsedQuantity != nil && parsedPrice != nil && quantityError == nil,
            fitsContentOnMac: true,
            errorMessage: quantityError ?? errorMessage,
            onSave: save
        ) {
            if let purchase {
                shortcuts(for: purchase)
            }
            LabeledField(title: "Item", isRequired: true) {
                ItemSearchField(items: sortedItems, itemID: $itemID)
            }
            .zIndex(1)
            LabeledField(title: "Vendor") {
                ThemedPicker(selection: $vendorID) {
                    Text("None").tag("")
                    ForEach(sortedVendors) { Text($0.name).tag($0.id) }
                }
            }
            FieldRow {
                LabeledField(title: "Order Date") {
                    DayField(day: $date)
                }
                LabeledField(title: "Received") {
                    PastDayButton(day: receivedDate, emptyTitle: "Not yet", fillsField: true) { receivedDate = $0 }
                }
            }
            FieldRow {
                LabeledField(title: "Quantity", isRequired: true) {
                    ThemedTextField(text: $quantity, keyboard: .number)
                }
                LabeledField(title: "Price per Unit", isRequired: true) {
                    ThemedTextField("0.00", text: $price, keyboard: .decimal)
                }
            }
            FieldRow {
                LabeledField(title: "Product Number") {
                    ThemedTextField("Optional", text: $productNumber)
                }
                LabeledField(title: "Expiration Date") {
                    OptionalDayField(day: $expirationDate)
                }
            }
            LabeledField(title: "Notes") {
                ThemedTextArea(placeholder: "Optional notes", text: $notes)
            }
        }
    }

    private func shortcuts(for purchase: Purchase) -> some View {
        HStack(spacing: 8) {
            if let item = purchase.item {
                Button { go(to: .item(item.id)) } label: { Label("Go to Item", systemImage: "archivebox") }
                    .buttonStyle(.themedSecondary)
            }
            if let vendor = purchase.vendor {
                Button { go(to: .vendor(vendor.id)) } label: { Label("Go to Vendor", systemImage: "building.2") }
                    .buttonStyle(.themedSecondary)
            }
            if let link = ProductLink.link(for: purchase) {
                Button { openURL(link.url) } label: { Label("View on \(link.vendorName)", systemImage: "safari") }
                    .buttonStyle(.themedSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func go(to route: AppRoute) {
        router.sheet = nil
        router.open(route)
    }

    private func save() {
        guard let quantity = parsedQuantity, let price = parsedPrice, let item = items.first(where: { $0.id == itemID }) else {
            return
        }
        let target = purchase ?? Purchase(date: date, item: nil, quantity: quantity, pricePerUnit: price)
        if purchase == nil { modelContext.insert(target) }
        if let purchase, purchase.item?.id != item.id {
            BatchOperations.release(purchase, in: modelContext)
        }
        target.date = date
        target.item = item
        target.vendor = vendors.first { $0.id == vendorID }
        target.quantity = quantity
        target.pricePerUnit = price
        target.productNumber = productNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        target.expirationDate = expirationDate
        target.receivedDate = receivedDate
        target.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
