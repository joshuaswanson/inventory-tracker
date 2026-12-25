import Foundation
import SwiftData

/// An item's product number identifies it: two items never share one.
enum ProductNumbers {
    private static let combinedKey = "productNumbersCombinedIgnoringPunctuation"

    /// Suppliers write the same number with or without dashes, dots and spaces.
    static func key(_ number: String) -> String {
        String(number.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    /// The item that already has this product number, other than `excluded`.
    static func owner(of number: String, among items: [Item], excluding excluded: Item? = nil) -> Item? {
        let wanted = key(number)
        guard !wanted.isEmpty else { return nil }
        return items.first { $0.id != excluded?.id && key($0.productNumber) == wanted }
    }

    /// Gives items without a product number the one from their latest purchase, unless another
    /// item has it. The first time, items that share a product number are combined.
    static func assign(in context: ModelContext, defaults: UserDefaults = .standard) throws {
        let items = try context.fetch(FetchDescriptor<Item>())
        if !defaults.bool(forKey: combinedKey) {
            try combine(items, involving: nil, in: context)
            defaults.set(true, forKey: combinedKey)
        }
        let remaining = try context.fetch(FetchDescriptor<Item>())
        var taken = Set(remaining.map { key($0.productNumber) }.filter { !$0.isEmpty })
        for item in remaining where item.productNumber.isEmpty {
            guard let number = latestNumber(of: item), taken.insert(key(number)).inserted else { continue }
            item.productNumber = number
        }
        try context.save()
    }

    /// Combines items that share a product number with any of the given items.
    static func combineShared(involving itemIDs: Set<String>, in context: ModelContext) throws {
        guard !itemIDs.isEmpty else { return }
        try combine(try context.fetch(FetchDescriptor<Item>()), involving: itemIDs, in: context)
    }

    private static func combine(_ items: [Item], involving itemIDs: Set<String>?, in context: ModelContext) throws {
        var groups: [String: (number: String, items: [Item])] = [:]
        for item in items {
            let number = item.productNumber.isEmpty ? latestNumber(of: item) ?? "" : item.productNumber
            if !key(number).isEmpty { groups[key(number), default: (number, [])].items.append(item) }
        }
        for (number, group) in groups.values where group.count > 1 && (itemIDs.map { ids in group.contains { ids.contains($0.id) } } ?? true) {
            let keeper = group.max { ($0.purchases?.count ?? 0, $1.createdAt) < ($1.purchases?.count ?? 0, $0.createdAt) }!
            try DuplicateCombiner.combine(group, into: keeper, in: context)
            keeper.productNumber = number
        }
    }

    private static func latestNumber(of item: Item) -> String? {
        (item.purchases ?? [])
            .filter { !key($0.productNumber).isEmpty }
            .max { $0.date < $1.date }?
            .productNumber.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
