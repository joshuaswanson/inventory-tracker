import SwiftData
import SwiftUI

private enum PurchaseSortKey {
    case date, received, item, vendor, quantity, price, total, productNumber, expiration
}

private struct PurchaseExpiration: View {
    let expirationDate: String?

    var body: some View {
        if let expirationDate, let days = Day.days(from: Day.today, to: expirationDate) {
            switch days {
            case ..<0: Badge(text: "Expired", tone: .red)
            case 0...7: Badge(text: "\(days)d", tone: .red)
            case 8...30: Badge(text: "\(days)d", tone: .amber)
            default: Text(Format.shortDate(expirationDate)).foregroundStyle(Theme.textSecondary)
            }
        } else {
            Text(Format.missing)
        }
    }
}

private struct ReceivedDateCell: View {
    let purchase: Purchase
    @Environment(\.modelContext) private var modelContext
    @State private var isPicking = false

    var body: some View {
        TextLinkButton(
            title: purchase.receivedDate.map { Format.shortDate($0) } ?? "Add",
            color: purchase.receivedDate == nil ? Theme.textTertiary : Theme.text
        ) { isPicking = true }
        .popover(isPresented: $isPicking) {
            VStack(spacing: 10) {
                DatePicker("", selection: day, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.graphical)
                    .tint(Theme.primary)
                if purchase.receivedDate != nil {
                    Button("Clear") { set(nil) }
                        .buttonStyle(.themedSecondary)
                }
            }
            .padding(14)
        }
    }

    private var day: Binding<Date> {
        Binding(
            get: { purchase.receivedDate.flatMap { Day.localDate(from: $0) } ?? Date() },
            set: { set(Day.string(from: $0)) }
        )
    }

    private func set(_ received: String?) {
        purchase.receivedDate = received
        try? modelContext.save()
        isPicking = false
    }
}

struct TextLinkButton: View {
    let title: String
    var color: Color = Theme.text
    var weight: Font.Weight = .regular
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(weight)
                .foregroundStyle(isHovering ? Theme.primary : color)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

struct PurchasesView: View {
    @Query private var purchases: [Purchase]
    @Environment(Router.self) private var router
    @Environment(\.isWideLayout) private var isWide
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openURL) private var openURL
    @State private var search = ""
    @State private var sort = SortState(key: PurchaseSortKey.date, ascending: false)

    var body: some View {
        let visible = visiblePurchases

        Screen(title: "Orders", searchPrompt: "Search by item, vendor or product #...", search: $search) {
            if isWide {
                Button("Spending") { router.sheet = .spending }
                    .buttonStyle(.themedSecondary)
                Button("Import Orders") { router.sheet = .importOrders }
                    .buttonStyle(.themedSecondary)
            } else {
                Button {
                    router.sheet = .spending
                } label: {
                    Label("Spending", systemImage: "chart.pie")
                }
                Button {
                    router.sheet = .importOrders
                } label: {
                    Label("Import Orders", systemImage: "square.and.arrow.down")
                }
            }
            HeaderButton(title: "+ Add Order", compactImage: "plus") { router.sheet = .purchase(nil, itemID: nil) }
        } content: {
            if purchases.isEmpty {
                EmptyState(
                    systemImage: "cart.fill",
                    title: "No orders recorded",
                    message: "Record your first supply order to start tracking costs."
                )
            } else if isWide {
                DataTable(rows: visible, columns: columns, sort: $sort)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(visible) { compactRow($0) }
                }
            }
        }
    }

    private var visiblePurchases: [Purchase] {
        let query = search.lowercased()
        let compactQuery = Self.compact(search)
        return purchases
            .filter { purchase in
                query.isEmpty
                    || (purchase.item?.name.lowercased().contains(query) ?? false)
                    || (purchase.vendor?.name.lowercased().contains(query) ?? false)
                    || purchase.productNumber.lowercased().contains(query)
                    || (!compactQuery.isEmpty && Self.compact(purchase.productNumber).contains(compactQuery))
            }
            .sorted(by: isOrdered)
    }

    private static func compact(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private func isOrdered(_ first: Purchase, _ second: Purchase) -> Bool {
        let ascending = sort.ascending
        switch sort.key {
        case .date: return ordered(first.date, second.date, ascending: ascending)
        case .received: return ordered(first.receivedDate ?? "", second.receivedDate ?? "", ascending: ascending)
        case .item: return orderedText(first.item?.name ?? "", second.item?.name ?? "", ascending: ascending)
        case .vendor: return orderedText(first.vendor?.name ?? "", second.vendor?.name ?? "", ascending: ascending)
        case .quantity: return ordered(first.quantity, second.quantity, ascending: ascending)
        case .price: return ordered(first.pricePerUnit, second.pricePerUnit, ascending: ascending)
        case .total: return ordered(first.totalCost, second.totalCost, ascending: ascending)
        case .productNumber: return orderedText(first.productNumber, second.productNumber, ascending: ascending)
        case .expiration: return ordered(first.expirationDate ?? "", second.expirationDate ?? "", ascending: ascending)
        }
    }

    private var columns: [DataColumn<Purchase, PurchaseSortKey>] {
        [
            DataColumn("Order Date", sortKey: .date, weight: 1.15, isNumeric: true) { purchase in
                Text(Format.longDate(purchase.date))
            },
            DataColumn("Received", sortKey: .received, weight: 0.85) { purchase in
                ReceivedDateCell(purchase: purchase)
            },
            DataColumn("Product #", sortKey: .productNumber, weight: 1) { purchase in
                Text(purchase.productNumber.isEmpty ? Format.missing : purchase.productNumber)
                    .foregroundStyle(Theme.textSecondary)
            },
            DataColumn("Item", sortKey: .item, weight: 2.8) { purchase in
                if let item = purchase.item {
                    TextLinkButton(title: item.name, weight: .medium) { router.open(.item(item.id)) }
                } else {
                    Text("Unknown")
                }
            },
            DataColumn("Vendor", sortKey: .vendor, weight: 1.4) { purchase in
                if let vendor = purchase.vendor {
                    TextLinkButton(title: vendor.name, color: Theme.textSecondary) { router.open(.vendor(vendor.id)) }
                } else {
                    Text(Format.missing).foregroundStyle(Theme.textSecondary)
                }
            },
            DataColumn("Qty", sortKey: .quantity, weight: 0.6, isNumeric: true) { purchase in
                Text("\(purchase.quantity) \(purchase.item?.unitAbbreviation ?? UnitOfMeasure.each.abbreviation)")
            },
            DataColumn("Price/Unit", sortKey: .price, weight: 0.95, isNumeric: true) { purchase in
                Text(Format.currency(purchase.pricePerUnit))
            },
            DataColumn("Total", sortKey: .total, weight: 0.8, isNumeric: true) { purchase in
                Text(Format.currency(purchase.totalCost)).fontWeight(.medium)
            },
            DataColumn("Expires", sortKey: .expiration, weight: 0.7) { purchase in
                PurchaseExpiration(expirationDate: purchase.expirationDate)
            },
            DataColumn("", weight: 1) { purchase in
                HStack(spacing: 2) {
                    Spacer(minLength: 0)
                    if let link = ProductLink.link(for: purchase) {
                        RowIconButton(systemImage: "safari", label: "View on \(link.vendorName)") { openURL(link.url) }
                    }
                    RowIconButton(systemImage: "pencil", label: "Edit") { router.sheet = .purchase(purchase, itemID: nil) }
                    RowIconButton(systemImage: "trash.fill", isDestructive: true, label: "Delete") { confirmDelete(purchase) }
                }
            },
        ]
    }

    private func compactRow(_ purchase: Purchase) -> some View {
        CompactRowCard {
            router.sheet = .purchase(purchase, itemID: nil)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                Text(purchase.item?.name ?? "Unknown")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading)
                Text([Format.longDate(purchase.date), purchase.vendor?.name].compactMap { $0 }.joined(separator: ", "))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack {
                    Text("\(purchase.quantity) \(purchase.item?.unitAbbreviation ?? UnitOfMeasure.each.abbreviation) at \(Format.currency(purchase.pricePerUnit))")
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                    Text(Format.currency(purchase.totalCost))
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                }
                .font(.system(size: 13))
            }
        }
        .contextMenu {
            if let item = purchase.item {
                Button("Go to Item", systemImage: "archivebox") { router.open(.item(item.id)) }
            }
            if let vendor = purchase.vendor {
                Button("Go to Vendor", systemImage: "building.2") { router.open(.vendor(vendor.id)) }
            }
            if let link = ProductLink.link(for: purchase) {
                Button("View on \(link.vendorName)", systemImage: "safari") { openURL(link.url) }
            }
            Button("Edit", systemImage: "pencil") { router.sheet = .purchase(purchase, itemID: nil) }
            Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete(purchase) }
        }
    }

    private func confirmDelete(_ purchase: Purchase) {
        router.pendingDelete = PendingDelete(message: "Delete this order?") {
            BatchOperations.delete(purchase, in: modelContext)
            try? modelContext.save()
        }
    }
}
