import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

enum VendorLogos {
    /// Websites of suppliers whose orders show up under these names, matched against the start of a vendor's name.
    private static let knownWebsites: [(name: String, website: String)] = [
        ("benco", "benco.com"),
        ("elevate oral care", "www.elevateoralcare.com"),
        ("the dental market", "thedentalmarket.net"),
        ("kettenbach", "www.kettenbachusa.com"),
        ("tdsc", "tdsc.com"),
        ("frontier dental", "frontierdental.com"),
        ("dc dental", "dcdental.com"),
        ("dental health products", "dhpsupply.com"),
        ("ismile", "ismiledental.com"),
        ("tradent", "tradentsupply.com"),
        ("supplyclinic", "supplyclinic.com"),
        ("net32", "net32.com"),
        ("darby", "www.darbydental.com"),
    ]

    static func knownWebsite(for name: String) -> String? {
        let name = name.lowercased()
        return knownWebsites.first { name.hasPrefix($0.name) }?.website
    }

    /// Fills in websites for vendors that are known suppliers, then downloads a logo for each website not looked up yet.
    static func update(in context: ModelContext) async {
        let vendors = (try? context.fetch(FetchDescriptor<Vendor>())) ?? []
        for vendor in vendors where vendor.website.isEmpty {
            if let website = knownWebsite(for: vendor.name) { vendor.website = website }
        }
        let pending = vendors.filter { !$0.website.isEmpty && $0.logoWebsite != $0.website }
        guard !pending.isEmpty else {
            try? context.save()
            return
        }
        await withTaskGroup(of: (String, String, Data?).self) { group in
            for (id, website) in pending.map({ ($0.id, $0.website) }) {
                group.addTask { (id, website, await LogoFinder.logo(for: website)) }
            }
            let vendorsByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
            for await (id, website, data) in group {
                guard let vendor = vendorsByID[id], vendor.website == website else { continue }
                vendor.logoData = data
                vendor.logoWebsite = website
            }
        }
        try? context.save()
    }
}

nonisolated enum LogoFinder {
    private static let smallestWidth: CGFloat = 64
    private static let largestImage = 5_000_000
    private static let browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    static func logo(for website: String) async -> Data? {
        guard let home = homeURL(website) else { return nil }
        let page = await fetch(home)
        let markup = page.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
        let base = page?.url ?? home
        var candidates = icons(in: markup, base: base)
        candidates.append(base.appending(path: "apple-touch-icon.png"))
        candidates += headerLogos(in: markup, base: base)
        if let host = home.host(), let google = URL(string: "https://www.google.com/s2/favicons?sz=128&domain=\(host)") {
            candidates.append(google)
        }
        for url in candidates {
            if let data = await image(at: url) { return data }
        }
        return nil
    }

    static func homeURL(_ website: String) -> URL? {
        let trimmed = website.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let address = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: address), url.host() != nil else { return nil }
        return url
    }

    /// Icon links on the page, largest declared size first.
    static func icons(in markup: String, base: URL) -> [URL] {
        tags("link", in: markup).compactMap { tag -> (Int, URL)? in
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  let href = attribute("href", in: tag), let url = URL(string: href, relativeTo: base)?.absoluteURL else { return nil }
            let declared = attribute("sizes", in: tag).flatMap { Int($0.prefix { $0.isNumber }) }
            return (declared ?? (rel.contains("apple") ? 180 : 0), url)
        }
        .sorted { $0.0 > $1.0 }
        .map(\.1)
    }

    static func headerLogos(in markup: String, base: URL) -> [URL] {
        tags("img", in: markup).filter { $0.lowercased().contains("logo") }.prefix(3).compactMap { tag in
            attribute("src", in: tag).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        }
    }

    private static func tags(_ name: String, in markup: String) -> [String] {
        guard let pattern = try? NSRegularExpression(pattern: "<\(name)\\b[^>]*>", options: .caseInsensitive) else { return [] }
        let range = NSRange(markup.startIndex..., in: markup)
        return pattern.matches(in: markup, range: range).compactMap { Range($0.range, in: markup).map { String(markup[$0]) } }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let pattern = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: .caseInsensitive),
              let match = pattern.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let range = Range(match.range(at: 1), in: tag) else { return nil }
        return String(tag[range]).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: " ", with: "%20")
    }

    private static func fetch(_ url: URL) async -> (data: Data, url: URL)? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(browserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200, data.count < largestImage else { return nil }
        return (data, http.url ?? url)
    }

    private static func image(at url: URL) async -> Data? {
        guard let data = await fetch(url)?.data,
              let image = PlatformImage(data: data), image.size.width >= smallestWidth || pixelWidth(of: image) >= smallestWidth else { return nil }
        return LightLogo.onDarkBackground(data) ?? data
    }

    private static func pixelWidth(of image: PlatformImage) -> CGFloat {
        #if os(macOS)
        CGFloat(image.representations.map(\.pixelsWide).max() ?? 0)
        #else
        image.size.width * image.scale
        #endif
    }
}

/// Logos drawn in white for a dark website header would vanish on a white tile, so they get a dark one.
nonisolated enum LightLogo {
    private static let sample = 32
    private static let lightLuminance = 0.8
    private static let transparentShare = 0.2

    static func onDarkBackground(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), isLightOnTransparent(image) else { return nil }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.12, green: 0.16, blue: 0.22, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let composed = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, composed, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    static func isLightOnTransparent(_ image: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: sample * sample * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: sample, height: sample, bitsPerComponent: 8, bytesPerRow: sample * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: sample, height: sample))
            return true
        }
        guard drawn else { return false }
        var transparent = 0, opaque = 0, luminance = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3])
            guard alpha > 127 else {
                transparent += 1
                continue
            }
            opaque += 1
            luminance += (0.299 * Double(pixels[index]) + 0.587 * Double(pixels[index + 1]) + 0.114 * Double(pixels[index + 2])) / alpha
        }
        guard opaque > 0 else { return false }
        return Double(transparent) / Double(pixels.count / 4) > transparentShare && luminance / Double(opaque) > lightLuminance
    }
}
