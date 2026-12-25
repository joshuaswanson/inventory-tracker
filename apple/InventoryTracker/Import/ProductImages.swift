import Foundation
import SwiftData
import SwiftUI

enum ProductImages {
    nonisolated private static let largestImage = 5_000_000
    /// Suppliers send a blank placeholder of a few dozen bytes when they have no picture.
    private static let smallestImage = 1_000

    /// Downloads pictures for items that have a picture address from a supplier but no picture yet.
    static func downloadMissing(in context: ModelContext) async {
        let items = ((try? context.fetch(FetchDescriptor<Item>())) ?? []).filter { ($0.imageData?.count ?? 0) < smallestImage && !$0.imageURL.isEmpty }
        guard !items.isEmpty else { return }
        await withTaskGroup(of: (String, Data?).self) { group in
            for (id, address) in items.map({ ($0.id, $0.imageURL) }) {
                group.addTask { (id, await download(address)) }
            }
            let itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            for await (id, data) in group {
                itemsByID[id]?.imageData = data
            }
        }
        try? context.save()
    }

    nonisolated private static func download(_ address: String) async -> Data? {
        guard let url = URL(string: address),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < largestImage,
              let image = PlatformImage(data: data), image.size.width >= 32 else { return nil }
        return data
    }
}

/// The supplier's page for something that was bought, newest purchase first, one per vendor.
struct ProductLink: Identifiable {
    let vendorName: String
    let url: URL

    var id: String { vendorName }

    static func links(for item: Item) -> [ProductLink] {
        var seen: Set<String> = []
        return (item.purchases ?? []).sorted { $0.date > $1.date }.compactMap { purchase in
            guard let link = link(for: purchase), seen.insert(link.vendorName).inserted else { return nil }
            return link
        }
    }

    static func link(for purchase: Purchase) -> ProductLink? {
        guard let url = URL(string: purchase.productURL), url.scheme == "https" else { return nil }
        return ProductLink(vendorName: purchase.vendor?.name ?? url.host() ?? "Website", url: url)
    }
}

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif

struct ProductImage: View {
    let data: Data?
    var size: CGFloat

    var body: some View {
        if let data, let image = PlatformImage(data: data) {
            Group {
                #if os(macOS)
                Image(nsImage: image).resizable()
                #else
                Image(uiImage: image).resizable()
                #endif
            }
            .scaledToFit()
            .padding(size * 0.08)
            .frame(width: size, height: size)
            .background(.white, in: RoundedRectangle(cornerRadius: size * 0.18))
            .overlay(RoundedRectangle(cornerRadius: size * 0.18).strokeBorder(Theme.border))
        }
    }
}

/// A product picture, or a plain tile of the same size so names stay lined up.
struct ProductThumbnail: View {
    let data: Data?
    var size: CGFloat

    var body: some View {
        if data.flatMap(PlatformImage.init(data:)) != nil {
            ProductImage(data: data, size: size)
        } else {
            Image(systemName: "shippingbox")
                .font(.system(size: size * 0.42))
                .foregroundStyle(Theme.textSecondary.opacity(0.5))
                .frame(width: size, height: size)
                .background(Theme.borderLight, in: RoundedRectangle(cornerRadius: size * 0.18))
        }
    }
}
