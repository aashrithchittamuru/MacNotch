// Updater.swift
// Keeps MacNotch up to date from its GitHub releases, with no server or extra tooling:
// publishing a new release (tag "vX.Y" with the DMG attached) is all an update needs.
//
// Checks the latest release once a day (and on demand), downloads its DMG, checks that
// the app inside is MacNotch, is newer, and is signed with the same certificate as the
// running copy (so macOS keeps its permissions), then swaps it in and relaunches.

import AppKit
import Combine
import Security
import os

/// A dotted version such as "1.2" or "1.10.3" that compares numerically.
nonisolated struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]
    let description: String

    /// Accepts "1.2", "v1.2" or "1.2-beta" (the suffix is ignored).
    init(_ string: String) {
        var s = string.trimmingCharacters(in: .whitespaces)
        if s.first == "v" || s.first == "V" { s.removeFirst() }
        description = s
        let core = s.prefix { $0.isNumber || $0 == "." }
        parts = core.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }
    static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }

    static var current: AppVersion {
        AppVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")
    }
}

nonisolated struct ReleaseInfo: Equatable {
    let version: AppVersion
    let title: String
    let notes: String
    let dmgURL: URL
    let pageURL: URL

    static func == (a: ReleaseInfo, b: ReleaseInfo) -> Bool { a.dmgURL == b.dmgURL && a.version == b.version }
}

final class Updater: ObservableObject {
    static let shared = Updater()
    static let repository = "aashrithchittamuru/MacNotch"

    enum State: Equatable {
        case idle, checking, upToDate
        case available(ReleaseInfo)
        case downloading(Double)
        case installing
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?
    @Published var automaticChecks: Bool {
        didSet {
            store.set(automaticChecks, forKey: Key.automatic)
            if automaticChecks { checkIfDue() }
        }
    }

    /// Called when a background check finds a new version (shown as a banner in the island).
    var onUpdateFound: ((ReleaseInfo) -> Void)?

    private let store = UserDefaults.standard
    private let log = Logger(subsystem: "com.gng.MacNotch", category: "updates")
    private var timer: Timer?
    private var progressObservation: NSKeyValueObservation?

    private enum Key {
        static let automatic = "automaticUpdateChecks", lastChecked = "lastUpdateCheck"
        static let skipped = "skippedUpdateVersion", announced = "announcedUpdateVersion"
        static let lastRun = "lastRunVersion"
    }

    private init() {
        store.register(defaults: [Key.automatic: true])
        automaticChecks = store.bool(forKey: Key.automatic)
        lastChecked = store.object(forKey: Key.lastChecked) as? Date
    }

    // MARK: Launch

    /// Returns the version this Mac ran before, if MacNotch was just updated (by the
    /// updater or by hand), and records the current one. Also the place for any future
    /// settings migrations between versions.
    func noteLaunch() -> AppVersion? {
        let current = AppVersion.current
        let previous = store.string(forKey: Key.lastRun).map(AppVersion.init)
        store.set(current.description, forKey: Key.lastRun)
        if let previous, previous < current {
            log.notice("Updated from \(previous.description, privacy: .public) to \(current.description, privacy: .public)")
            migrateSettings(from: previous)
            return previous
        }
        return nil
    }

    /// Settings changes between versions go here, keyed on the version they came from.
    private func migrateSettings(from previous: AppVersion) {
        // Nothing to migrate yet.
    }

    /// Starts the once-a-day background check.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in
            self?.checkIfDue()
        }
    }

    private func checkIfDue() {
        guard automaticChecks else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < 20 * 3600 { return }
        Task { await check(userInitiated: false) }
    }

    // MARK: Checking

    private var feedURL: URL {
        #if DEBUG
        // Lets a test point the updater at a local copy of the release feed.
        if let override = store.string(forKey: "MacNotchUpdateFeed"), let url = URL(string: override) { return url }
        #endif
        return URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
    }

    func check(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking
        do {
            let release = try await fetchLatestRelease()
            lastChecked = Date()
            store.set(lastChecked, forKey: Key.lastChecked)
            if release.version > AppVersion.current {
                log.notice("Update available: \(release.version.description, privacy: .public)")
                state = .available(release)
                let skipped = store.string(forKey: Key.skipped) == release.version.description
                let announced = store.string(forKey: Key.announced) == release.version.description
                if !userInitiated && !skipped && !announced {
                    store.set(release.version.description, forKey: Key.announced)
                    onUpdateFound?(release)
                }
            } else {
                state = .upToDate
            }
        } catch {
            log.error("Update check failed: \(error.localizedDescription, privacy: .public)")
            state = userInitiated ? .failed(Self.message(for: error)) : .idle
        }
    }

    func skip(_ release: ReleaseInfo) {
        store.set(release.version.description, forKey: Key.skipped)
        state = .idle
    }

    private func fetchLatestRelease() async throws -> ReleaseInfo {
        var request = URLRequest(url: feedURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacNotch/\(AppVersion.current.description)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw UpdateError.server(http.statusCode)
        }

        struct Feed: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let name: String?
            let body: String?
            let html_url: URL
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        let dmgs = feed.assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        guard let asset = dmgs.first(where: { $0.name.hasPrefix("MacNotch") }) ?? dmgs.first else {
            throw UpdateError.noDiskImage
        }
        guard Self.isTrusted(asset.browser_download_url) else { throw UpdateError.untrustedSource }
        return ReleaseInfo(version: AppVersion(feed.tag_name),
                           title: feed.name ?? "MacNotch \(AppVersion(feed.tag_name))",
                           notes: feed.body ?? "",
                           dmgURL: asset.browser_download_url,
                           pageURL: feed.html_url)
    }

    /// Only this repository's own release downloads are accepted.
    private static func isTrusted(_ url: URL) -> Bool {
        #if DEBUG
        if url.isFileURL { return true }
        #endif
        return url.scheme == "https" && url.host == "github.com"
            && url.path.hasPrefix("/\(repository)/releases/download/")
    }

    // MARK: Installing

    func install(_ release: ReleaseInfo) {
        Task {
            do {
                state = .downloading(0)
                let dmg = try await download(release.dmgURL)
                state = .installing
                let expected = release.version.description
                let staged = try await Task.detached { try Self.stage(dmg: dmg, expectedVersion: expected) }.value
                try relaunch(installing: staged)
            } catch UpdateError.cannotReplace(let dmg) {
                // e.g. running from a read-only place: hand the disk image to the user.
                NSWorkspace.shared.open(dmg)
                state = .failed("MacNotch can't replace itself where it's installed. The disk image is open: drag MacNotch into Applications.")
            } catch {
                log.error("Update failed: \(error.localizedDescription, privacy: .public)")
                state = .failed(Self.message(for: error))
            }
        }
    }

    private func download(_ url: URL) async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MacNotchUpdate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent("MacNotch.dmg")
        return try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: url) { location, response, error in
                if let error { continuation.resume(throwing: error); return }
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    continuation.resume(throwing: UpdateError.server(http.statusCode)); return
                }
                guard let location else { continuation.resume(throwing: UpdateError.noDiskImage); return }
                do {
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume(returning: destination)
                } catch { continuation.resume(throwing: error) }
            }
            progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                let fraction = progress.fractionCompleted
                DispatchQueue.main.async {
                    if case .downloading = self?.state { self?.state = .downloading(fraction) }
                }
            }
            task.resume()
        }
    }

    /// Mounts the disk image, checks the app inside and copies it next to the image.
    nonisolated private static func stage(dmg: URL, expectedVersion: String) throws -> URL {
        let folder = dmg.deletingLastPathComponent()
        let mount = folder.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount.path, dmg.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }

        let items = try FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)
        guard let app = items.first(where: { $0.pathExtension == "app" }),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else {
            throw UpdateError.notMacNotch
        }
        guard info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier else { throw UpdateError.notMacNotch }
        let version = AppVersion(info["CFBundleShortVersionString"] as? String ?? "0")
        guard version == AppVersion(expectedVersion), version > AppVersion.current else { throw UpdateError.wrongVersion }
        try verifySignature(of: app)

        let staged = folder.appendingPathComponent("MacNotch.app")
        try run("/usr/bin/ditto", [app.path, staged.path])
        return staged
    }

    /// The new copy must be intact and signed by the same certificate as this one.
    nonisolated private static func verifySignature(of app: URL) throws {
        guard let code = staticCode(app),
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess
        else { throw UpdateError.badSignature }
        if let mine = leafCertificate(Bundle.main.bundleURL) {
            guard leafCertificate(app) == mine else { throw UpdateError.badSignature }
        }
    }

    nonisolated private static func staticCode(_ url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        return SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess ? code : nil
    }

    nonisolated private static func leafCertificate(_ url: URL) -> Data? {
        guard let code = staticCode(url) else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let certificates = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else { return nil }
        return SecCertificateCopyData(leaf) as Data
    }

    /// Quits, lets a small script swap the app in place (keeping the old copy until the
    /// new one is in), then opens the new version.
    private func relaunch(installing staged: URL) throws {
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        if target.path.contains("/AppTranslocation/") || !FileManager.default.isWritableFile(atPath: parent.path) {
            throw UpdateError.cannotReplace(staged.deletingLastPathComponent().appendingPathComponent("MacNotch.dmg"))
        }
        let script = staged.deletingLastPathComponent().appendingPathComponent("install.sh")
        try """
        #!/bin/bash
        # Waits for MacNotch to quit, swaps in the new copy, then reopens it.
        PID="$1"; TARGET="$2"; NEW="$3"
        for _ in $(seq 1 150); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
        OLD="$TARGET.previous"
        rm -rf "$OLD"
        if mv "$TARGET" "$OLD"; then
            if ditto "$NEW" "$TARGET"; then rm -rf "$OLD"; else rm -rf "$TARGET"; mv "$OLD" "$TARGET"; fi
        fi
        xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null
        open "$TARGET" --args -MacNotchQuietLaunch YES
        rm -rf "$(dirname "$NEW")"
        """.write(to: script, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), target.path, staged.path]
        try process.run()
        log.notice("Installing update and relaunching")
        NSApp.terminate(nil)
    }

    // MARK: Helpers

    @discardableResult
    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.tool(URL(fileURLWithPath: tool).lastPathComponent, output) }
        return output
    }

    private static func message(for error: Error) -> String {
        switch error {
        case UpdateError.server(let code) where code == 403 || code == 429:
            return "GitHub is limiting requests right now. Try again in a little while."
        case UpdateError.server(let code) where code == 404:
            return "No published release was found."
        case let e as UpdateError: return e.description
        case let e as URLError where e.code == .notConnectedToInternet: return "You're offline."
        default: return error.localizedDescription
        }
    }
}

nonisolated enum UpdateError: LocalizedError, CustomStringConvertible {
    case server(Int), noDiskImage, untrustedSource, notMacNotch, wrongVersion, badSignature
    case cannotReplace(URL)
    case tool(String, String)

    var description: String {
        switch self {
        case .server(let code): return "GitHub answered with an error (\(code))."
        case .noDiskImage: return "The latest release has no disk image attached."
        case .untrustedSource: return "The download isn't from MacNotch's GitHub releases."
        case .notMacNotch: return "The disk image doesn't contain MacNotch."
        case .wrongVersion: return "The disk image contains a different version than the release."
        case .badSignature: return "The new version isn't signed like this one, so it wasn't installed."
        case .cannotReplace: return "MacNotch can't replace itself where it's installed."
        case .tool(let name, let output): return "\(name) failed: \(output.trimmingCharacters(in: .whitespacesAndNewlines))"
        }
    }
    var errorDescription: String? { description }
}
