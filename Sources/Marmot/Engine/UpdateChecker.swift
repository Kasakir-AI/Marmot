import Foundation

struct AppUpdate: Identifiable {
    let id: String            // bundle path
    let appName: String
    let installedVersion: String
    let latestVersion: String
    let channel: String       // "Homebrew", "Sparkle", "App Store"
    let howToUpdate: String
}

/// Best-effort update detection across three channels:
/// 1. Homebrew casks (`brew outdated`)
/// 2. Sparkle appcast feeds (SUFeedURL in the app's Info.plist)
/// 3. Mac App Store (iTunes lookup API for receipt-bearing apps)
enum UpdateChecker {

    static func checkAll(apps: [InstalledApp]) async -> [AppUpdate] {
        var updates: [AppUpdate] = []
        updates += brewOutdated()
        await withTaskGroup(of: AppUpdate?.self) { group in
            for app in apps {
                group.addTask { await checkSparkleOrMAS(app) }
            }
            for await update in group {
                if let u = update { updates.append(u) }
            }
        }
        // De-duplicate by app name, preferring Homebrew (it can also install).
        var seen = Set<String>()
        return updates
            .sorted { a, b in a.channel == "Homebrew" && b.channel != "Homebrew" }
            .filter { seen.insert($0.appName.lowercased()).inserted }
            .sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    // MARK: Homebrew

    static func brewOutdated() -> [AppUpdate] {
        guard let brew = Shell.brewPath else { return [] }
        let out = Shell.run(brew, ["outdated", "--cask", "--greedy-latest", "--json=v2"], timeout: 180)
        guard out.succeeded, let data = out.stdout.data(using: .utf8) else { return [] }
        struct BrewJSON: Decodable {
            struct Cask: Decodable {
                let name: String
                let installedVersions: [String]?
                let currentVersion: String?

                enum CodingKeys: String, CodingKey {
                    case name
                    case installedVersions = "installed_versions"
                    case currentVersion = "current_version"
                }
            }
            let casks: [Cask]
        }
        guard let parsed = try? JSONDecoder().decode(BrewJSON.self, from: data) else { return [] }
        return parsed.casks.compactMap { cask in
            let latest = cask.currentVersion ?? "?"
            let installed = cask.installedVersions?.first ?? "?"
            guard latest != installed, latest != "latest" else { return nil }
            return AppUpdate(id: "brew:" + cask.name,
                             appName: cask.name.replacingOccurrences(of: "-", with: " ").capitalized,
                             installedVersion: installed,
                             latestVersion: latest,
                             channel: "Homebrew",
                             howToUpdate: "brew upgrade --cask \(cask.name)")
        }
    }

    // MARK: Sparkle & App Store

    static func checkSparkleOrMAS(_ app: InstalledApp) async -> AppUpdate? {
        let bundle = Bundle(path: app.path)
        // Sparkle
        if let feed = bundle?.infoDictionary?["SUFeedURL"] as? String,
           let url = URL(string: feed),
           url.scheme?.lowercased() == "https" {
            if let latest = await latestSparkleVersion(url: url),
               isNewer(latest, than: app.version) {
                return AppUpdate(id: app.path, appName: app.name,
                                 installedVersion: app.version, latestVersion: latest,
                                 channel: "Sparkle",
                                 howToUpdate: "Open \(app.name) → Check for Updates")
            }
            return nil
        }
        // Mac App Store (receipt present)
        let receipt = app.path + "/Contents/_MASReceipt/receipt"
        if FileManager.default.fileExists(atPath: receipt) {
            if let latest = await masVersion(bundleID: app.bundleID),
               isNewer(latest, than: app.version) {
                return AppUpdate(id: app.path, appName: app.name,
                                 installedVersion: app.version, latestVersion: latest,
                                 channel: "App Store",
                                 howToUpdate: "Check the App Store → Updates tab (store versioning can differ)")
            }
        }
        return nil
    }

    static let maxAppcastBytes = 2_000_000

    static func latestSparkleVersion(url: URL) async -> String? {
        guard url.scheme?.lowercased() == "https" else { return nil }
        guard let data = await fetch(url, maxBytes: maxAppcastBytes) else { return nil }
        return SparkleAppcastParser.latestVersion(in: data)
    }

    static func fetch(_ url: URL, maxBytes: Int) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        guard data.count <= maxBytes else { return nil }
        return data
    }

    static func masVersion(bundleID: String) async -> String? {
        var comps = URLComponents(string: "https://itunes.apple.com/lookup")!
        var query = [URLQueryItem(name: "bundleId", value: bundleID)]
        // Use the user's storefront — latest versions can differ by country.
        if let region = Locale.current.region?.identifier {
            query.append(URLQueryItem(name: "country", value: region))
        }
        comps.queryItems = query
        guard let url = comps.url,
              let data = await fetch(url, maxBytes: maxAppcastBytes),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let version = first["version"] as? String else { return nil }
        // The App Store only offers updates this macOS can actually run.
        // Mirror that, or we report "updates" the store will never show.
        if let minimumOS = first["minimumOsVersion"] as? String,
           !currentOSSatisfies(minimumOS) {
            return nil
        }
        return version
    }

    static func currentOSSatisfies(_ minimum: String) -> Bool {
        let parts = minimum.split(separator: ".").compactMap { Int($0) }
        guard !parts.isEmpty else { return true }
        let required = OperatingSystemVersion(
            majorVersion: parts.count > 0 ? parts[0] : 0,
            minorVersion: parts.count > 1 ? parts[1] : 0,
            patchVersion: parts.count > 2 ? parts[2] : 0)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(required)
    }

    /// Loose semantic version comparison.
    static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        }
        let pa = parts(a), pb = parts(b)
        guard !pa.isEmpty, !pb.isEmpty else { return false }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Reads a Sparkle appcast and finds the newest version this Mac can install.
///
/// Handles both appcast styles: versions as `<enclosure>` attributes (older
/// feeds) and as `<sparkle:shortVersionString>` / `<sparkle:version>` child
/// elements (what `generate_appcast` writes today, and what Marmot's own feed
/// uses). Items on a named channel (betas) and items whose
/// `minimumSystemVersion` this Mac doesn't meet are ignored.
final class SparkleAppcastParser: NSObject, XMLParserDelegate {
    var bestVersion: String?

    private var inItem = false
    private var text = ""
    private var shortVersion: String?
    private var buildVersion: String?
    private var minimumSystem: String?
    private var channel: String?

    static func latestVersion(in data: Data) -> String? {
        let parser = SparkleAppcastParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        xml.parse()
        return parser.bestVersion
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        text = ""
        switch elementName {
        case "item":
            inItem = true
            shortVersion = nil
            buildVersion = nil
            minimumSystem = nil
            channel = nil
        case "enclosure" where inItem:
            shortVersion = shortVersion ?? attributeDict["sparkle:shortVersionString"]
            buildVersion = buildVersion ?? attributeDict["sparkle:version"]
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA cdataBlock: Data) {
        text += String(data: cdataBlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard inItem else { return }
        switch elementName {
        case "sparkle:shortVersionString" where !value.isEmpty:
            shortVersion = value
        case "sparkle:version" where !value.isEmpty:
            buildVersion = value
        case "sparkle:minimumSystemVersion" where !value.isEmpty:
            minimumSystem = value
        case "sparkle:channel" where !value.isEmpty:
            channel = value
        case "item":
            inItem = false
            considerCurrentItem()
        default:
            break
        }
    }

    private func considerCurrentItem() {
        guard channel == nil else { return }
        if let minimum = minimumSystem, !UpdateChecker.currentOSSatisfies(minimum) { return }
        // Only marketing versions compare with CFBundleShortVersionString. A
        // bare build number ("132") would look newer than "4.0.0", so
        // sparkle:version is used only when it is itself dotted.
        let dottedBuild = buildVersion.flatMap { $0.contains(".") ? $0 : nil }
        guard let version = shortVersion ?? dottedBuild else { return }
        if let current = bestVersion, !UpdateChecker.isNewer(version, than: current) { return }
        bestVersion = version
    }
}
