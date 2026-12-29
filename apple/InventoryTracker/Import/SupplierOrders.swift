import Foundation
import SwiftData

nonisolated struct RawOrderLine: Decodable {
    var date: String
    var vendor: String
    var suborderNumber: String
    var name: String
    var manuCode: String
    var quantity: String
    var unitPrice: String
    var status: String
    var productNumber: String? = nil
    var productURL: String? = nil
    var imageURL: String? = nil
}

/// What a supplier's product page says about one of its catalog numbers.
nonisolated struct ProductInfo: Decodable, Equatable {
    var number: String?
    var url: String?
    var image: String?
    /// Catalogs and flyers that ship free in the box.
    var isMailer: Bool?
}

/// Some sites answer a page number past the end with their last page again.
nonisolated struct OrderPaging {
    private var seenPages: Set<String> = []

    mutating func isNewPage(_ lines: [OrderLine]) -> Bool {
        !lines.isEmpty && seenPages.insert(String(describing: lines)).inserted
    }
}

nonisolated struct CollectedOrders: Decodable {
    var signedOut: Bool?
    var ordersFound: Int
    var lines: [RawOrderLine]
    var products: [String: ProductInfo]?
    var checkedOrders: [CheckedOrder]?
}

nonisolated struct CheckedOrder: Decodable, Equatable {
    var number: String
    var date: String
}

nonisolated struct OrderLine: Equatable {
    var date: String?
    var vendor: String
    var suborderNumber: String
    var name: String
    var manuCode: String
    var productNumber: String
    var productURL: String
    var imageURL: String
    var quantity: Int?
    var unitPrice: Double?
    var status: String

    init(raw: RawOrderLine) {
        date = OrderText.date(raw.date)
        vendor = OrderText.decodingEntities(OrderText.stripping(raw.vendor, labels: ["Items from"]))
        suborderNumber = OrderText.stripping(raw.suborderNumber, labels: ["#"])
        name = OrderText.decodingEntities(raw.name)
        manuCode = OrderText.stripping(raw.manuCode, labels: ["Manu Code:"])
        productNumber = raw.productNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? manuCode
        productURL = raw.productURL ?? ""
        imageURL = raw.imageURL ?? ""
        quantity = OrderText.quantity(raw.quantity)
        unitPrice = OrderText.money(raw.unitPrice)
        status = OrderText.stripping(raw.status, labels: ["Status:"])
    }

    var isReadable: Bool {
        date != nil && !name.isEmpty && quantity != nil && unitPrice != nil
    }

    var isImportable: Bool {
        let lowered = status.lowercased()
        if ["cancel", "return", "refund", "declined"].contains(where: lowered.contains) { return false }
        return isReadable && (quantity ?? 0) > 0
    }

    func sourceID(for supplier: Supplier) -> String {
        "\(supplier.id):\(suborderNumber):\(manuCode.isEmpty ? name : manuCode)"
    }
}

nonisolated enum OrderText {
    static func stripping(_ text: String, labels: [String]) -> String {
        labels.reduce(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            $0.replacingOccurrences(of: $1, with: "")
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Some sites escape product names twice, so "&amp;" survives into the page's text.
    static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let named = ["&amp;": "&", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " ", "&reg;": "®", "&trade;": "™"]
        var decoded = named.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value, options: .caseInsensitive) }
        decoded.replace(/&#(\d+);/) { match in
            Int(match.1).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
        return decoded
    }

    static func date(_ text: String) -> String? {
        guard let match = text.firstMatch(of: /(\d{2})\/(\d{2})\/(\d{4})/) else { return nil }
        return "\(match.3)-\(match.1)-\(match.2)"
    }

    static func money(_ text: String) -> Double? {
        guard let match = text.firstMatch(of: /\$([\d,]+\.\d{2})/) else { return nil }
        return Double(match.1.replacingOccurrences(of: ",", with: ""))
    }

    static func quantity(_ text: String) -> Int? {
        text.firstMatch(of: /\d+/).flatMap { Int($0.output) }
    }

    static func unit(for name: String) -> UnitOfMeasure {
        let lowered = name.lowercased()
        if lowered.contains(/\/\s*(cs|case)\b/) || lowered.contains("case") { return .case }
        if lowered.contains(/\/\s*bx\b/) || lowered.contains("box") { return .box }
        if lowered.contains("/pk") || lowered.contains("pkg") || lowered.contains("pack") { return .pack }
        if lowered.contains("bottle") { return .bottle }
        if lowered.contains("bag") { return .bag }
        if lowered.contains("roll") { return .roll }
        return .each
    }

    /// Ordinary pages on Cloudflare sites also load a script from `/cdn-cgi/challenge-platform/`.
    static func isChallengePage(_ markup: String) -> Bool {
        ["_cf_chl_opt", "<title>Just a moment", "cf-challenge", "<title>Attention Required"].contains { markup.contains($0) }
    }
}

nonisolated struct OrderImportSummary: Equatable {
    var imported = 0
    var duplicates = 0
    var skipped = 0
    var unreadable = 0
    var newItems = 0
    var newVendors = 0
    var newItemIDs: [String] = []
    var importedOrderNumbers: Set<String> = []

    var importedOrders: Int { importedOrderNumbers.count }
}

nonisolated enum ImportWarning {
    /// An import that reads nothing looks the same as a quiet month unless the app says so.
    static func message(linesRead: Int, summary: OrderImportSummary, previouslyImported: Int, supplierName: String) -> String? {
        if linesRead == 0, previouslyImported > 0 {
            return "No orders were found on \(supplierName), but you have imported from it before. The site has probably changed. Nothing in your inventory was changed. Please tell the person who set up this app."
        }
        if linesRead == 0 {
            return "No orders were found on \(supplierName). If you have ordered from it before, the site may have changed. Please tell the person who set up this app."
        }
        if summary.unreadable == linesRead {
            return "\(linesRead) orders were found on \(supplierName), but none could be read. The site has probably changed. Please tell the person who set up this app."
        }
        return nil
    }

    static func previouslyImported(from supplier: Supplier, in context: ModelContext) -> Int {
        knownOrders(from: supplier, in: context).count
    }

    /// Order numbers already imported from this supplier, read from the middle of each source ID.
    /// Orders placed on or after `recheckingSince` are left out, so they are read again and a
    /// line that shipped late is still picked up.
    static func knownOrders(from supplier: Supplier, in context: ModelContext, recheckingSince: String? = nil) -> Set<String> {
        let purchases = (try? context.fetch(FetchDescriptor<Purchase>())) ?? []
        let prefix = "\(supplier.id):"
        var known: Set<String> = []
        var recent: Set<String> = []
        for purchase in purchases {
            guard let source = purchase.sourceId, source.hasPrefix(prefix),
                  let order = source.dropFirst(prefix.count).split(separator: ":").first.map(String.init) else { continue }
            known.insert(order)
            if let recheckingSince, purchase.date >= recheckingSince { recent.insert(order) }
        }
        return known.subtracting(recent)
    }
}

enum OrderMerge {
    private static let importedReorderLevel = 0

    @discardableResult
    static func merge(_ lines: [OrderLine], from supplier: Supplier, into context: ModelContext, today: String = Day.today) throws -> OrderImportSummary {
        var summary = OrderImportSummary()
        var occurrences: [String: Int] = [:]
        let allItems = try context.fetch(FetchDescriptor<Item>())
        var itemsByName = Dictionary(allItems.flatMap { item in ([item.name] + item.otherNames).map { ($0.lowercased(), item) } }) { first, _ in first }
        var itemsByNumber = Dictionary(allItems.flatMap { item in
            ([item.productNumber] + (item.purchases ?? []).map(\.productNumber)).map { (ProductNumbers.key($0), item) }
        }.filter { !$0.0.isEmpty }) { first, _ in first }
        var vendorsByName = Dictionary(try context.fetch(FetchDescriptor<Vendor>()).flatMap { vendor in ([vendor.name] + vendor.otherNames).map { ($0.lowercased(), vendor) } }) { first, _ in first }
        var purchasesBySource = Dictionary(try context.fetch(FetchDescriptor<Purchase>()).compactMap { purchase in purchase.sourceId.map { ($0, purchase) } }) { first, _ in first }

        for line in lines {
            guard line.isImportable, let date = line.date, let quantity = line.quantity, let unitPrice = line.unitPrice else {
                summary.skipped += 1
                if !line.isReadable { summary.unreadable += 1 }
                continue
            }
            let baseID = line.sourceID(for: supplier)
            let occurrence = occurrences[baseID, default: 0] + 1
            occurrences[baseID] = occurrence
            let sourceID = occurrence == 1 ? baseID : "\(baseID)#\(occurrence)"
            if let existing = purchasesBySource[sourceID] {
                fillProductDetails(of: existing, url: line.productURL, image: line.imageURL)
                summary.duplicates += 1
                continue
            }

            var vendor = vendorsByName[line.vendor.lowercased()]
            if vendor == nil, !line.vendor.isEmpty {
                let created = Vendor(name: line.vendor, createdAt: today)
                context.insert(created)
                vendorsByName[line.vendor.lowercased()] = created
                vendor = created
                summary.newVendors += 1
            }

            let item: Item
            let number = ProductNumbers.key(line.productNumber)
            if !number.isEmpty, let existing = itemsByNumber[number] {
                item = existing
            } else if let existing = itemsByName[line.name.lowercased()] {
                item = existing
                if item.productNumber.isEmpty, !number.isEmpty {
                    item.productNumber = line.productNumber
                }
            } else {
                item = Item(
                    name: line.name,
                    unit: OrderText.unit(for: line.name),
                    reorderLevel: importedReorderLevel,
                    createdAt: today
                )
                item.productNumber = line.productNumber
                context.insert(item)
                itemsByName[line.name.lowercased()] = item
                summary.newItems += 1
                summary.newItemIDs.append(item.id)
            }

            if !number.isEmpty { itemsByNumber[number] = itemsByNumber[number] ?? item }
            let purchase = Purchase(date: date, item: nil, quantity: quantity, pricePerUnit: unitPrice)
            context.insert(purchase)
            purchase.item = item
            purchase.vendor = vendor
            purchase.productNumber = line.productNumber
            fillProductDetails(of: purchase, url: line.productURL, image: line.imageURL)
            purchase.notes = "\(supplier.name) order \(line.suborderNumber)"
            purchase.sourceId = sourceID
            purchasesBySource[sourceID] = purchase
            summary.imported += 1
            summary.importedOrderNumbers.insert(line.suborderNumber)
        }

        try context.save()
        return summary
    }

    /// Deletes the purchases, then any of their items left with no purchases or usage.
    private static func remove(_ purchases: [Purchase], in context: ModelContext) throws {
        guard !purchases.isEmpty else { return }
        let items = Set(purchases.compactMap(\.item?.id))
        for purchase in purchases { BatchOperations.delete(purchase, in: context) }
        try context.save()
        for item in try context.fetch(FetchDescriptor<Item>()) where items.contains(item.id) {
            if (item.purchases ?? []).isEmpty, (item.usageRecords ?? []).isEmpty { context.delete(item) }
        }
    }

    private static func fillProductDetails(of purchase: Purchase, url: String, image: String) {
        if purchase.productURL.isEmpty { purchase.productURL = url }
        if let item = purchase.item, !image.isEmpty, item.imageURL.isEmpty || (item.imageData?.count ?? 0) < 1_000 { item.imageURL = image }
    }

    /// Elevate sometimes sends only a description such as "FluoriMax Varnish Mint 6301MT110",
    /// whose last word is the catalog number.
    static func catalogNumber(endingDescription description: String) -> String? {
        guard description.contains(" "), let last = description.split(separator: " ").last,
              last.count >= 5, last.contains(where: \.isNumber) else { return nil }
        return String(last)
    }

    /// Replaces Elevate product numbers that are whole descriptions with their catalog number and
    /// returns the items whose product number changed.
    @discardableResult
    static func shortenDescriptionNumbers(in context: ModelContext) throws -> Set<String> {
        var renumbered: Set<String> = []
        for purchase in try context.fetch(FetchDescriptor<Purchase>()) {
            guard let code = supplierCode(of: purchase, from: .elevate), purchase.productNumber == code,
                  let number = catalogNumber(endingDescription: code) else { continue }
            if let item = purchase.item, item.productNumber == code {
                item.productNumber = number
                renumbered.insert(item.id)
            }
            purchase.productNumber = number
        }
        if context.hasChanges { try context.save() }
        return renumbered
    }

    /// The supplier's catalog number for an imported purchase, read from the end of its source ID.
    static func supplierCode(of purchase: Purchase, from supplier: Supplier) -> String? {
        guard let source = purchase.sourceId, source.hasPrefix("\(supplier.id):") else { return nil }
        let parts = source.dropFirst(supplier.id.count + 1).split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return withoutRepeatMarker(String(parts[1]))
    }

    /// Repeat lines get "#2", "#3" appended right after the code; a "#" after a space belongs to the name.
    private static func withoutRepeatMarker(_ code: String) -> String {
        guard let marker = code.lastIndex(of: "#"), marker > code.startIndex,
              code[code.index(before: marker)] != " ",
              code[code.index(after: marker)...].allSatisfy(\.isNumber),
              code.index(after: marker) < code.endIndex else { return code }
        return String(code[..<marker])
    }

    /// Catalog numbers of earlier purchases whose product page has not been read yet.
    static func productsNeedingDetails(from supplier: Supplier, in context: ModelContext, read: Set<String>) -> Set<String> {
        let purchases = (try? context.fetch(FetchDescriptor<Purchase>())) ?? []
        return Set(purchases.compactMap { supplierCode(of: $0, from: supplier) }).subtracting(read)
    }

    /// Removes purchases saved without a product code, whose source ID ends in the line's name.
    static func removePurchasesWithoutACode(from supplier: Supplier, in context: ModelContext) throws {
        let uncoded = try context.fetch(FetchDescriptor<Purchase>()).filter { purchase in
            supplierCode(of: purchase, from: supplier)?.contains(" ") == true
        }
        try remove(uncoded, in: context)
        try context.save()
    }

    /// Manufacturer's numbers already read from product pages, by catalog number.
    static func knownProductNumbers(from supplier: Supplier, in context: ModelContext, read: Set<String>) -> [String: String] {
        let purchases = (try? context.fetch(FetchDescriptor<Purchase>())) ?? []
        var numbers: [String: String] = [:]
        for purchase in purchases {
            if let code = supplierCode(of: purchase, from: supplier), read.contains(code) { numbers[code] = purchase.productNumber }
        }
        return numbers
    }

    /// Fills in what product pages said about earlier purchases and returns the items whose
    /// product number changed.
    @discardableResult
    static func updateProducts(_ products: [String: ProductInfo], from supplier: Supplier, in context: ModelContext) throws -> Set<String> {
        guard !products.isEmpty else { return [] }
        var renumbered: Set<String> = []
        var mailers: [Purchase] = []
        for purchase in try context.fetch(FetchDescriptor<Purchase>()) {
            guard let code = supplierCode(of: purchase, from: supplier), let product = products[code] else { continue }
            if product.isMailer == true {
                mailers.append(purchase)
                continue
            }
            if let number = product.number, purchase.productNumber.isEmpty || purchase.productNumber == code {
                if let item = purchase.item, item.productNumber.isEmpty || item.productNumber == purchase.productNumber || item.productNumber == code {
                    if item.productNumber != number { renumbered.insert(item.id) }
                    item.productNumber = number
                }
                purchase.productNumber = number
            }
            fillProductDetails(of: purchase, url: product.url ?? "", image: product.image ?? "")
        }
        try remove(mailers, in: context)
        try context.save()
        return renumbered
    }
}
