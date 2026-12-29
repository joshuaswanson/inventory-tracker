import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import InventoryTracker

private func rawLine(
    date: String = "Ordered on 03/14/2026",
    name: String = "Gauze Sponges 2x2 200/Pkg",
    manuCode: String = "Manu Code: GZ-22",
    price: String = "$1,204.50",
    status: String = "Status: Delivered"
) -> RawOrderLine {
    RawOrderLine(
        date: date,
        vendor: "Items from Acme Dental",
        suborderNumber: "#S-100",
        name: name,
        manuCode: manuCode,
        quantity: "Qty: 3",
        unitPrice: price,
        status: status
    )
}

private func sampleBackup() -> Backup {
    Backup(
        items: [BackupItem(id: "i1", name: "Gloves", unit: "box", reorderLevel: 0, isPerishable: true, storageLocation: "Cabinet A", notes: "Blue", createdAt: "2026-01-01")],
        vendors: [BackupVendor(id: "v1", name: "Acme", contactName: "Sam", phone: "8005551212", email: "a@example.com", address: "1 Main", notes: "", createdAt: "2026-01-01")],
        purchases: [
            BackupPurchase(id: "p1", date: "2026-01-10", itemId: "i1", vendorId: "v1", quantity: 10, pricePerUnit: 5.5, lotNumber: "A-1", expirationDate: "2026-09-01", notes: "", sourceId: "supplyclinic:S-1:A-1"),
            BackupPurchase(id: "p2", date: "2026-01-11", itemId: "missing", vendorId: nil, quantity: 1, pricePerUnit: 1, lotNumber: "", expirationDate: "", notes: "", sourceId: nil),
        ],
        usage: [BackupUsage(id: "u1", date: "2026-02-01", itemId: "i1", quantity: 2, notes: "", isEstimate: true, purchaseId: "p1", isAdjustment: false)]
    )
}

@Suite struct OrderParsingTests {
    @Test func lineParsesEveryField() {
        let line = OrderLine(raw: rawLine())
        #expect(line.date == "2026-03-14")
        #expect(line.vendor == "Acme Dental")
        #expect(line.suborderNumber == "S-100")
        #expect(line.manuCode == "GZ-22")
        #expect(line.quantity == 3)
        #expect(line.unitPrice == 1204.5)
        #expect(line.status == "Delivered")
        #expect(line.sourceID(for: .supplyClinic) == "supplyclinic:S-100:GZ-22")
    }

    @Test func unitIsInferredFromTheProductName() {
        #expect(OrderText.unit(for: "Ultimate Bib 250/Case") == .case)
        #expect(OrderText.unit(for: "Syringe 50/Bx") == .box)
        #expect(OrderText.unit(for: "Angles 200/Pkg") == .pack)
        #expect(OrderText.unit(for: "Rinse 4 oz Bottle") == .bottle)
        #expect(OrderText.unit(for: "Debacterol 1.5ml Vial") == .each)
    }

    @Test func pageDetection() {
        #expect(OrderText.isChallengePage("<title>Just a moment...</title>"))
        #expect(OrderText.isChallengePage("<script>window._cf_chl_opt = {}</script>"))
        #expect(!OrderText.isChallengePage("<div class=\"order\"></div>"))
        #expect(!OrderText.isChallengePage("<title>Sign in</title><script src=\"/cdn-cgi/challenge-platform/scripts/jsd/main.js\"></script>"))
        #expect(Supplier.supplyClinic.isSignInPage(url: "https://www.supplyclinic.com/users/sign_in", markup: ""))
        #expect(Supplier.supplyClinic.isSignInPage(url: "https://x", markup: "<input name=\"user[password]\">"))
    }
}

@Suite struct OrderNameTests {
    @Test func escapedSymbolsInNamesAreDecoded() {
        let line = OrderLine(raw: rawLine(name: "Adec Air &amp; Water Syringe Tip 3&quot; &#174;"))
        #expect(line.name == "Adec Air & Water Syringe Tip 3\" ®")
        #expect(OrderText.decodingEntities("Trimming & Finishing") == "Trimming & Finishing")
    }
}

@Suite struct DuplicateCombinerTests {
    @Test func combiningItemsMovesTheirHistoryAndRemembersTheirNames() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let keeper = Item(name: "BluTab Tablets")
        let duplicate = Item(name: "BluTab Waterline Maintenance Tablets", isPerishable: true, storageLocation: "Cabinet B")
        context.insert(keeper)
        context.insert(duplicate)
        let kept = Purchase(date: "2026-08-01", item: keeper, quantity: 1, pricePerUnit: 20)
        let moved = Purchase(date: "2026-09-01", item: duplicate, quantity: 3, pricePerUnit: 18)
        context.insert(kept)
        context.insert(moved)
        context.insert(UsageRecord(date: "2026-09-10", item: duplicate, quantity: 1))
        try context.save()

        try DuplicateCombiner.combine([duplicate], into: keeper, in: context)

        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.map(\.name) == ["BluTab Tablets"])
        #expect(try context.fetch(FetchDescriptor<Purchase>()).count == 2)
        #expect(Set((keeper.purchases ?? []).map(\.quantity)) == [1, 3])
        #expect(keeper.usageRecords?.count == 1)
        #expect(keeper.metrics(today: "2026-10-01").currentInventory == 3)
        #expect(keeper.isPerishable)
        #expect(keeper.storageLocation == "Cabinet B")
        #expect(keeper.otherNames == ["BluTab Waterline Maintenance Tablets"])
    }

    @Test func laterImportsOfACombinedNameGoToTheKeptItemAndVendor() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try OrderMerge.merge([OrderLine(raw: rawLine())], from: .supplyClinic, into: context)
        let duplicateItem = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        let duplicateVendor = try #require(try context.fetch(FetchDescriptor<Vendor>()).first)
        let item = Item(name: "Gauze")
        let vendor = Vendor(name: "Frontier Dental")
        context.insert(item)
        context.insert(vendor)
        try DuplicateCombiner.combine([duplicateItem], into: item, in: context)
        try DuplicateCombiner.combine([duplicateVendor], into: vendor, in: context)

        var later = rawLine()
        later.suborderNumber = "#LATER-1"
        let summary = try OrderMerge.merge([OrderLine(raw: later)], from: .supplyClinic, into: context)

        #expect(summary.imported == 1)
        #expect(summary.newItems == 0)
        #expect(summary.newVendors == 0)
        #expect(try context.fetch(FetchDescriptor<Item>()).count == 1)
        #expect(try context.fetch(FetchDescriptor<Vendor>()).count == 1)
        #expect(item.purchases?.count == 2)
        #expect(vendor.purchases?.count == 2)
    }

    @Test func aCombinedItemCanBeSeparatedAgainWithItsOwnHistory() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let keeper = Item(name: "CaviWipes Large", unit: .each)
        let duplicate = Item(name: "CaviWipes Case of 12", unit: .case, reorderLevel: 3, isPerishable: true, storageLocation: "Closet")
        context.insert(keeper)
        context.insert(duplicate)
        context.insert(Purchase(date: "2026-08-01", item: keeper, quantity: 1, pricePerUnit: 9))
        context.insert(Purchase(date: "2026-09-01", item: duplicate, quantity: 2, pricePerUnit: 100))
        context.insert(UsageRecord(date: "2026-09-10", item: duplicate, quantity: 1))
        try context.save()
        try DuplicateCombiner.combine([duplicate], into: keeper, in: context)
        #expect(keeper.absorbed.map(\.name) == ["CaviWipes Case of 12"])

        let restored = try DuplicateCombiner.separate(try #require(keeper.absorbed.first), from: keeper, in: context)

        #expect(try context.fetch(FetchDescriptor<Item>()).count == 2)
        #expect(restored.name == "CaviWipes Case of 12")
        #expect(restored.unit == .case)
        #expect(restored.reorderLevel == 3)
        #expect(restored.isPerishable)
        #expect(restored.storageLocation == "Closet")
        #expect((restored.purchases ?? []).map(\.quantity) == [2])
        #expect(restored.usageRecords?.count == 1)
        #expect((keeper.purchases ?? []).map(\.quantity) == [1])
        #expect(keeper.usageRecords?.isEmpty == true)
        #expect(keeper.otherNames.isEmpty)
        #expect(keeper.absorbed.isEmpty)
    }

    @Test func aCombinedVendorCanBeSeparatedAgain() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let keeper = Vendor(name: "Frontier Dental")
        let duplicate = Vendor(name: "Frontier Dental Supply Inc.", phone: "555-0100")
        let item = Item(name: "Gauze")
        context.insert(keeper)
        context.insert(duplicate)
        context.insert(item)
        context.insert(Purchase(date: "2026-08-01", item: item, vendor: keeper, quantity: 1, pricePerUnit: 9))
        context.insert(Purchase(date: "2026-09-01", item: item, vendor: duplicate, quantity: 2, pricePerUnit: 8))
        try context.save()
        try DuplicateCombiner.combine([duplicate], into: keeper, in: context)
        #expect(keeper.purchases?.count == 2)

        let restored = try DuplicateCombiner.separate(try #require(keeper.absorbed.first), from: keeper, in: context)

        #expect(restored.name == "Frontier Dental Supply Inc.")
        #expect(restored.phone == "555-0100")
        #expect(restored.purchases?.count == 1)
        #expect(keeper.purchases?.count == 1)
        #expect(keeper.otherNames.isEmpty)
    }

    @Test func detectorGroupsLikelyDuplicatesAndLeavesDifferentSizesAlone() {
        typealias Candidate = DuplicateDetector.Candidate
        let items = [
            Candidate(id: "a", name: "BluTab Waterline Maintenance Tablets", purchases: 1),
            Candidate(id: "b", name: "BluTab Tablets, Waterline Cleaner, 50/Pk", purchases: 3),
            Candidate(id: "c", name: "Two Striper Diamond Burs, FG, 767.7, 2015453"),
            Candidate(id: "d", name: "Two Striper Diamond Burs, FG, 770.5, 2015456"),
            Candidate(id: "e", name: "Nitrile Gloves Medium", productNumbers: ["gl-200"]),
            Candidate(id: "f", name: "Exam Gloves M", productNumbers: ["gl-200"]),
            Candidate(id: "g", name: "Prophy Paste"),
        ]
        let groups = DuplicateDetector.itemGroups(items)
        #expect(groups.map(\.ids) == [["b", "a"], ["f", "e"]])
        #expect(DuplicateDetector.itemGroups(items, dismissed: ["a|b"]).map(\.ids) == [["f", "e"]])

        let vendors = [
            Candidate(id: "1", name: "Frontier Dental", purchases: 27),
            Candidate(id: "2", name: "Frontier Dental Supply"),
            Candidate(id: "3", name: "Frontier Dental Supply Inc."),
            Candidate(id: "4", name: "Benco Dental"),
            Candidate(id: "5", name: "The Dental Market"),
        ]
        #expect(DuplicateDetector.vendorGroups(vendors).map(\.ids) == [["1", "2", "3"]])
    }

    @Test func similarNamesAreSuggestedByBrandOrSharedWords() {
        #expect(NameSimilarity.score("BluTab Tablets, Waterline Cleaner", "BluTab® White Waterline Maintenance Tablets") > 0)
        #expect(NameSimilarity.score("Frontier Dental", "Frontier Dental Supply Inc.") > 0)
        #expect(NameSimilarity.score("CaviWipes Large 160/Can", "Nupro Prophy Angles") == 0)
        #expect(NameSimilarity.score("Benco Dental", "The Dental Market") == 0)
    }
}

@Suite struct ItemSearchTests {
    private let names = [
        (id: "1", name: "Nitrile Gloves - Medium"),
        (id: "2", name: "Gauze Sponges 2x2"),
        (id: "3", name: "Level 3 Face Masks"),
        (id: "4", name: "Glove Box Holder"),
    ]

    @Test func everyTypedWordMustMatchAndNameStartsComeFirst() {
        #expect(ItemSearch.matches("glo", in: names) == ["4", "1"])
        #expect(ItemSearch.matches("gloves med", in: names) == ["1"])
        #expect(ItemSearch.matches("MASK", in: names) == ["3"])
        #expect(ItemSearch.matches("syringe", in: names).isEmpty)
        #expect(ItemSearch.matches("  ", in: names) == ["1", "2", "3", "4"])
    }

    @Test func productNumbersAreSearchedFirst() {
        #expect(ItemSearch.matches("3660", in: names, numbers: ["2": "3660CBM"]) == ["2"])
        #expect(ItemSearch.matches("glo", in: names, numbers: ["3": "GLO-1"]) == ["3", "4", "1"])
    }
}

@Suite struct OrderPagingTests {
    @Test func aRepeatedOrEmptyPageEndsTheSearch() {
        var paging = OrderPaging()
        let first = [OrderLine(raw: rawLine())]
        let second = [OrderLine(raw: rawLine(name: "Cotton Rolls"))]
        let answers = [first, second, second, []].map { paging.isNewPage($0) }
        #expect(answers == [true, true, false, false])
    }
}

@Suite struct OrderMergeTests {
    @Test func mergeCreatesRecordsAndSkipsReturns() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let lines = [
            OrderLine(raw: rawLine()),
            OrderLine(raw: rawLine(name: "Returned Thing", manuCode: "Manu Code: RT-1", status: "Status: Returned")),
        ]
        let summary = try OrderMerge.merge(lines, from: .supplyClinic, into: context, today: "2026-04-01")
        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        #expect(summary == OrderImportSummary(imported: 1, duplicates: 0, skipped: 1, newItems: 1, newVendors: 1, newItemIDs: [item.id], importedOrderNumbers: ["S-100"]))
        #expect(item.unit == .pack)
        #expect(item.reorderLevel == 0)
        let purchase = try #require(item.purchases?.first)
        #expect(purchase.vendor?.name == "Acme Dental")
        #expect(purchase.productNumber == "GZ-22")
    }

    @Test func secondImportOnlyReportsDuplicates() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let lines = [OrderLine(raw: rawLine())]
        try OrderMerge.merge(lines, from: .supplyClinic, into: context)
        let summary = try OrderMerge.merge(lines, from: .supplyClinic, into: context)
        #expect(summary.imported == 0)
        #expect(summary.duplicates == 1)
        #expect(try context.fetchCount(FetchDescriptor<Purchase>()) == 1)
    }

    @Test func importedSourceIDsPreventReimporting() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        var backup = sampleBackup()
        backup.purchases[0].sourceId = "supplyclinic:S-100:GZ-22"
        try BackupMerge.merge(backup, into: context)
        let summary = try OrderMerge.merge([OrderLine(raw: rawLine())], from: .supplyClinic, into: context)
        #expect(summary.duplicates == 1)
    }

    @Test func sameProductTwiceInOneOrderKeepsBothLinesAcrossReimports() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let lines = [OrderLine(raw: rawLine(price: "$0.00")), OrderLine(raw: rawLine()), OrderLine(raw: rawLine())]
        let first = try OrderMerge.merge(lines, from: .supplyClinic, into: context)
        #expect(first.imported == 3)
        #expect(first.importedOrders == 1)
        let purchases = try context.fetch(FetchDescriptor<Purchase>())
        #expect(Set(purchases.map(\.orderKey)) == ["supplyclinic:S-100"])
        #expect(purchases.first?.vendor?.orderCount == 1)
        let sources = try context.fetch(FetchDescriptor<Purchase>()).compactMap(\.sourceId).sorted()
        #expect(sources == ["supplyclinic:S-100:GZ-22", "supplyclinic:S-100:GZ-22#2", "supplyclinic:S-100:GZ-22#3"])

        let second = try OrderMerge.merge(lines, from: .supplyClinic, into: context)
        #expect(second.imported == 0)
        #expect(second.duplicates == 3)
        #expect(ImportWarning.knownOrders(from: .supplyClinic, in: context) == ["S-100"])
    }

    @Test func manufacturerNumberIsStoredButOrdersStayMatchedBySupplierNumber() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        var raw = rawLine(manuCode: "4394-863")
        try OrderMerge.merge([OrderLine(raw: raw)], from: .benco, into: context)
        #expect(OrderMerge.productsNeedingDetails(from: .benco, in: context, read: []) == ["4394-863"])

        let product = ProductInfo(number: "41258", url: "https://example.com/p/4394-863", image: "https://example.com/i.png")
        try OrderMerge.updateProducts(["4394-863": product], from: .benco, in: context)
        raw.productNumber = "41258"
        let again = try OrderMerge.merge([OrderLine(raw: raw)], from: .benco, into: context)
        let purchase = try #require(try context.fetch(FetchDescriptor<Purchase>()).first)
        #expect(again.duplicates == 1)
        #expect(purchase.productNumber == "41258")
        #expect(purchase.productURL == "https://example.com/p/4394-863")
        #expect(purchase.item?.imageURL == "https://example.com/i.png")
        #expect(purchase.item?.productNumber == "41258")
        #expect(purchase.sourceId == "benco:S-100:4394-863")
        #expect(OrderMerge.productsNeedingDetails(from: .benco, in: context, read: ["4394-863"]).isEmpty)
        #expect(OrderMerge.knownProductNumbers(from: .benco, in: context, read: ["4394-863"]) == ["4394-863": "41258"])
    }

    @Test func productNumberFoundLaterIsGivenToTheItem() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try OrderMerge.merge([OrderLine(raw: rawLine(name: "Lab Coats", manuCode: ""))], from: .net32, into: context)
        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        #expect(item.productNumber.isEmpty)
        let renumbered = try OrderMerge.updateProducts(["Lab Coats": ProductInfo(number: "3660CBM")], from: .net32, in: context)
        #expect(item.productNumber == "3660CBM")
        #expect(renumbered == [item.id])
    }

    @Test func elevateDescriptionsUsedAsProductNumbersAreShortenedToTheirCatalogNumber() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let description = "FluoriMax Varnish Kit Mint 6301MT110"
        try OrderMerge.merge([OrderLine(raw: rawLine(name: "FluoriMax Varnish - Mint", manuCode: description))], from: .elevate, into: context)
        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        #expect(item.productNumber == description)
        let renumbered = try OrderMerge.shortenDescriptionNumbers(in: context)
        #expect(item.productNumber == "6301MT110")
        #expect(item.purchases?.first?.productNumber == "6301MT110")
        #expect(renumbered == [item.id])
        #expect(try OrderMerge.shortenDescriptionNumbers(in: context).isEmpty)
    }

    @Test func aNumberSignInTheNameIsKeptInTheSupplierCode() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let bands = OrderLine(raw: rawLine(name: "Tofflemire type #13 Bands", manuCode: ""))
        try OrderMerge.merge([bands, bands], from: .net32, into: context)
        let codes = try context.fetch(FetchDescriptor<Purchase>()).compactMap { OrderMerge.supplierCode(of: $0, from: .net32) }
        #expect(codes == ["Tofflemire type #13 Bands", "Tofflemire type #13 Bands"])
    }

    @Test func linesWithTheSameProductNumberGoToOneItem() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        var first = rawLine(name: "3M Scotchbond Universal", manuCode: "4394-863")
        first.productNumber = "41258"
        var second = rawLine(name: "Scotchbond Universal Adhesive Refill", manuCode: "")
        second.suborderNumber = "#S-200"
        second.productNumber = "41258"
        try OrderMerge.merge([OrderLine(raw: first)], from: .benco, into: context)
        try OrderMerge.merge([OrderLine(raw: second)], from: .net32, into: context)
        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        #expect(items.first?.productNumber == "41258")
        #expect(items.first?.purchases?.count == 2)
    }

    @Test func mailersAreRemovedWithTheirItem() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let flyer = OrderLine(raw: rawLine(name: "Big Big Deals", manuCode: "3109-208", price: "$0.00"))
        let gloves = OrderLine(raw: rawLine(name: "Gloves", manuCode: "6081-518", price: "$0.00"))
        try OrderMerge.merge([flyer, flyer, gloves], from: .benco, into: context)
        try OrderMerge.updateProducts(["3109-208": ProductInfo(isMailer: true)], from: .benco, in: context)
        #expect(try context.fetch(FetchDescriptor<Item>()).map(\.name) == ["Gloves"])
        #expect(try context.fetchCount(FetchDescriptor<Purchase>()) == 1)
    }

    @Test func purchasesWithoutACodeAreRemovedForSuppliersThatAlwaysHaveOne() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let postcard = OrderLine(raw: rawLine(name: "Postcard insert", manuCode: "", price: "$0.00"))
        let tabs = OrderLine(raw: rawLine(name: "EzAim Tabs", manuCode: "136-0249AA", price: "$0.00"))
        try OrderMerge.merge([postcard, tabs], from: .frontier, into: context)
        try OrderMerge.removePurchasesWithoutACode(from: .frontier, in: context)
        #expect(try context.fetch(FetchDescriptor<Item>()).map(\.name) == ["EzAim Tabs"])
        #expect(Supplier.frontier.everyProductHasACode)
        #expect(!Supplier.benco.everyProductHasACode)
    }

    @Test func reimportedLineFillsInMissingLinkAndPicture() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        var raw = rawLine()
        try OrderMerge.merge([OrderLine(raw: raw)], from: .supplyClinic, into: context)
        raw.productURL = "https://example.com/gauze"
        raw.imageURL = "https://example.com/gauze.png"
        try OrderMerge.merge([OrderLine(raw: raw)], from: .supplyClinic, into: context)
        let purchase = try #require(try context.fetch(FetchDescriptor<Purchase>()).first)
        #expect(purchase.productURL == "https://example.com/gauze")
        #expect(purchase.item?.imageURL == "https://example.com/gauze.png")
        #expect(ProductLink.link(for: purchase)?.vendorName == "Acme Dental")
    }

    @Test func lineWithoutADateIsSkipped() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let summary = try OrderMerge.merge([OrderLine(raw: rawLine(date: "soon"))], from: .supplyClinic, into: context)
        #expect(summary.imported == 0)
        #expect(summary.skipped == 1)
    }
}

@Suite struct ImportWarningTests {
    private func message(read: Int, imported: Int = 0, duplicates: Int = 0, skipped: Int = 0, unreadable: Int = 0, before: Int = 0) -> String? {
        let summary = OrderImportSummary(imported: imported, duplicates: duplicates, skipped: skipped, unreadable: unreadable, newItems: 0, newVendors: 0)
        return ImportWarning.message(linesRead: read, summary: summary, previouslyImported: before, supplierName: "Acme")
    }

    @Test func normalImportsHaveNoWarning() {
        #expect(message(read: 26, imported: 3, duplicates: 23) == nil)
        #expect(message(read: 25, duplicates: 23, skipped: 2, before: 23) == nil)
    }

    @Test func nothingFoundAfterEarlierImportsSaysTheSiteChanged() throws {
        let text = try #require(message(read: 0, before: 23))
        #expect(text.contains("you have imported from it before"))
        #expect(text.contains("Nothing in your inventory was changed"))
    }

    @Test func nothingFoundOnAFirstImportIsFlaggedMoreGently() throws {
        let text = try #require(message(read: 0))
        #expect(text.contains("If you have ordered from it before"))
    }

    @Test func ordersThatCannotBeReadAreFlagged() throws {
        let text = try #require(message(read: 12, skipped: 12, unreadable: 12, before: 5))
        #expect(text.contains("none could be read"))
        #expect(message(read: 2, skipped: 2, before: 5) == nil)
    }

    @Test func recentOrdersAreReadAgainSoLateShipmentsArePickedUp() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        var unshipped = rawLine(name: "Backordered Towels", manuCode: "Manu Code: TW-1")
        unshipped.quantity = "Qty: 0"
        let first = try OrderMerge.merge([OrderLine(raw: rawLine()), OrderLine(raw: unshipped)], from: .supplyClinic, into: context)
        #expect(first.imported == 1)
        #expect(first.skipped == 1)
        #expect(first.unreadable == 0)

        #expect(ImportWarning.knownOrders(from: .supplyClinic, in: context, recheckingSince: "2026-03-01").isEmpty)
        #expect(ImportWarning.knownOrders(from: .supplyClinic, in: context, recheckingSince: "2026-04-01") == ["S-100"])

        var shipped = unshipped
        shipped.quantity = "Qty: 4"
        let second = try OrderMerge.merge([OrderLine(raw: rawLine()), OrderLine(raw: shipped)], from: .supplyClinic, into: context)
        #expect(second.imported == 1)
        #expect(second.duplicates == 1)
        #expect(try context.fetch(FetchDescriptor<Purchase>()).count == 2)
    }

    @Test func earlierImportsAreCountedPerSupplier() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try OrderMerge.merge([OrderLine(raw: rawLine())], from: .supplyClinic, into: context)
        #expect(ImportWarning.previouslyImported(from: .supplyClinic, in: context) == 1)
        let other = Supplier(id: "other", name: "Other", cookieDomain: "other", ordersURL: Supplier.supplyClinic.ordersURL, signInURL: Supplier.supplyClinic.signInURL, signInPath: "/x", passwordFieldMarkup: "x", signInScript: "", submittedFormResetScript: "", extractionScript: "")
        #expect(ImportWarning.previouslyImported(from: other, in: context) == 0)
        #expect(ImportWarning.knownOrders(from: .supplyClinic, in: context) == ["S-100"])
    }
}

@Suite struct BackupTests {
    @Test func mergePreservesRelationshipsAndSkipsOrphans() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let summary = try BackupMerge.merge(sampleBackup(), into: context)
        #expect(summary == BackupSummary(added: 4, updated: 0, skipped: 1))

        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        #expect(item.unit == .box)
        #expect(item.reorderLevel == 0)
        #expect(item.purchases?.first?.vendor?.name == "Acme")
        #expect(item.usageRecords?.first?.isEstimate == true)
    }

    @Test func repeatedMergeUpdatesWithoutDuplicating() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try BackupMerge.merge(sampleBackup(), into: context)
        var changed = sampleBackup()
        changed.items[0].name = "Gloves XL"
        let summary = try BackupMerge.merge(changed, into: context)
        #expect(summary == BackupSummary(added: 0, updated: 4, skipped: 1))
        #expect(try context.fetchCount(FetchDescriptor<Item>()) == 1)
        #expect(try context.fetch(FetchDescriptor<Item>()).first?.name == "Gloves XL")
    }

    @Test func exportRoundTripsIntoAnEmptyStore() throws {
        let source = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try BackupMerge.merge(sampleBackup(), into: source)
        let data = try BackupMerge.export(from: source).encoded()

        let target = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try BackupMerge.merge(try JSONDecoder().decode(Backup.self, from: data), into: target)
        #expect(try BackupMerge.export(from: target).encoded() == data)
        let purchase = try #require(try target.fetch(FetchDescriptor<Purchase>()).first)
        #expect(purchase.sourceId == "supplyclinic:S-1:A-1")
        #expect(purchase.expirationDate == "2026-09-01")
        #expect(try target.fetch(FetchDescriptor<UsageRecord>()).first?.batch?.id == "p1")
    }

    @Test func recordsWrittenBeforeBatchesExistedStillDecode() throws {
        let json = #"{"id":"u","date":"2026-02-01","itemId":"i","quantity":2,"notes":"","isEstimate":false}"#
        let record = try JSONDecoder().decode(BackupUsage.self, from: Data(json.utf8))
        #expect(record.purchaseId == nil)
        #expect(record.isAdjustment == nil)
    }

    @Test func olderDataFolderLoads() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = JSONEncoder()
        try encoder.encode(sampleBackup().items).write(to: folder.appendingPathComponent("items.json"))
        try encoder.encode(sampleBackup().usage).write(to: folder.appendingPathComponent("usage.json"))

        let backup = try Backup.load(from: [folder])
        #expect(backup.items.count == 1)
        #expect(backup.usage.count == 1)
        #expect(backup.vendors.isEmpty)
    }

    @Test func unrelatedFileIsRejected() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("[]".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: Backup.LoadError.self) { try Backup.load(from: [file]) }
    }
}

@Suite struct ModelBehaviorTests {
    @Test func deletingAnItemCascadesAndDeletingAVendorKeepsPurchases() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try BackupMerge.merge(sampleBackup(), into: context)

        let vendor = try #require(try context.fetch(FetchDescriptor<Vendor>()).first)
        context.delete(vendor)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Purchase>()) == 1)
        #expect(try context.fetch(FetchDescriptor<Purchase>()).first?.vendor == nil)

        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        context.delete(item)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<Purchase>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<UsageRecord>()) == 0)
    }

    @Test func metricsReadThroughModelRelationships() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        try BackupMerge.merge(sampleBackup(), into: context)
        let item = try #require(try context.fetch(FetchDescriptor<Item>()).first)
        let metrics = item.metrics(today: "2026-06-01")
        #expect(metrics.currentInventory == 8)
        #expect(metrics.bestPriceVendor == "Acme")
        #expect(metrics.daysUntilExpiration == 92)
    }
}

@Suite struct ProductNumberTests {
    @Test func itemsSharingANumberAreCombinedOnceAndEmptyNumbersAreFilled() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let first = rawLine(name: "Fuji II LC Capsules", manuCode: "425020")
        var second = rawLine(name: "GC Fuji II LC Capsule Refill", manuCode: "")
        second.suborderNumber = "#S-200"
        try OrderMerge.merge([OrderLine(raw: first)], from: .benco, into: context)
        try OrderMerge.merge([OrderLine(raw: second)], from: .net32, into: context)
        let renamed = try #require(try context.fetch(FetchDescriptor<Item>()).first { $0.name == "GC Fuji II LC Capsule Refill" })
        renamed.purchases?.first?.productNumber = "425020"
        for item in try context.fetch(FetchDescriptor<Item>()) { item.productNumber = "" }

        let defaults = try #require(UserDefaults(suiteName: "productNumbers.\(UUID())"))
        try ProductNumbers.assign(in: context, defaults: defaults)
        let items = try context.fetch(FetchDescriptor<Item>())
        #expect(items.count == 1)
        #expect(items.first?.productNumber == "425020")
        #expect(items.first?.purchases?.count == 2)
        #expect(ProductNumbers.owner(of: " 425020 ", among: items)?.id == items.first?.id)
        #expect(ProductNumbers.owner(of: "425020", among: items, excluding: items.first) == nil)
        #expect(ProductNumbers.key("01-A1400") == ProductNumbers.key("01a1400"))
    }

    @Test func purchasesUnderDifferentNumbersBecomeTheirOwnItems() throws {
        let context = ModelContext(try InventoryStore.makeContainer(inMemory: true))
        let item = Item(name: "Easy Match Capsules")
        context.insert(item)
        for number in ["6110N", "6110N", "6110B"] {
            context.insert(Purchase(date: "2026-10-06", item: item, quantity: 1, pricePerUnit: 1, productNumber: number))
        }
        let defaults = try #require(UserDefaults(suiteName: "productNumbers.\(UUID())"))
        try ProductNumbers.assign(in: context, defaults: defaults)
        let items = try context.fetch(FetchDescriptor<Item>()).sorted { $0.name < $1.name }
        #expect(items.map(\.name) == ["Easy Match Capsules", "Easy Match Capsules 6110B"])
        #expect(items.map(\.productNumber) == ["6110N", "6110B"])
        #expect(items.map { $0.purchases?.count ?? 0 } == [2, 1])
    }
}

struct VendorLogoTests {
    @Test func iconsAreTriedLargestFirstAndResolvedAgainstThePage() throws {
        let markup = """
        <link rel="shortcut icon" href="/favicon.ico">
        <link rel="icon" sizes="32x32" href="/icon-32.png">
        <link rel="apple-touch-icon" href="https://cdn.example.com/touch.png">
        <link rel="icon" sizes="196x196" href="icons/big.png?v=1&amp;w=2">
        <link rel="stylesheet" href="/site.css">
        """
        let base = try #require(URL(string: "https://www.example.com/home/"))
        let icons = LogoFinder.icons(in: markup, base: base).map(\.absoluteString)
        #expect(icons == [
            "https://www.example.com/home/icons/big.png?v=1&w=2",
            "https://cdn.example.com/touch.png",
            "https://www.example.com/icon-32.png",
            "https://www.example.com/favicon.ico",
        ])
    }

    @Test func headerLogosAreImagesNamedLogo() throws {
        let markup = #"<img src="/hero.jpg"><img class="header-logo" src="/img/Store Logo.png"><img alt="logo" src="//cdn.example.com/l.svg">"#
        let base = try #require(URL(string: "https://example.com"))
        #expect(LogoFinder.headerLogos(in: markup, base: base).map(\.absoluteString) == ["https://example.com/img/Store%20Logo.png", "https://cdn.example.com/l.svg"])
    }

    @Test func knownSuppliersGetTheirWebsiteWhateverTheNameEnding() {
        #expect(VendorLogos.knownWebsite(for: "Frontier Dental Supply Inc.") == "frontierdental.com")
        #expect(VendorLogos.knownWebsite(for: "Benco Dental") == "benco.com")
        #expect(VendorLogos.knownWebsite(for: "Smile Supply") == nil)
        #expect(LogoFinder.homeURL("dcdental.com")?.absoluteString == "https://dcdental.com")
        #expect(LogoFinder.homeURL(" ") == nil)
    }
}

struct LightLogoTests {
    private func image(_ color: CGColor, coverage: Double) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40 * coverage))
        return try #require(context.makeImage())
    }

    @Test func whiteTextOnTransparentIsLight() throws {
        #expect(LightLogo.isLightOnTransparent(try image(CGColor(red: 1, green: 1, blue: 1, alpha: 1), coverage: 0.5)))
    }

    @Test func darkLogosAndOpaquePhotosAreLeftAlone() throws {
        #expect(!LightLogo.isLightOnTransparent(try image(CGColor(red: 0, green: 0.2, blue: 0.6, alpha: 1), coverage: 0.5)))
        #expect(!LightLogo.isLightOnTransparent(try image(CGColor(red: 1, green: 1, blue: 1, alpha: 1), coverage: 1)))
    }
}
