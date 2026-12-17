// Updates Reprinto in place from its GitHub releases.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import AppKit
import Security

/// Finds a newer GitHub release and, once the user agrees, installs it in place if it is signed by the
/// same developer. Files downloaded by the app carry no quarantine flag, and the stable signature keeps
/// the Documents permission, so an update needs no "Open Anyway" and no permission granted again.
enum Updater {
    enum Check: Sendable { case upToDate, available(String, URL), failed(String) }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let homepage = URL(string: "https://github.com/dvavatsioulas/Reprinto")!
    private static let maxDownload = 20 << 20 // bytes; the real download is about 300 KB

    private static var feed: URL {
        #if TESTFEED // test builds only: lets a local server stand in for GitHub
        if let test = UserDefaults.standard.string(forKey: "updateFeed").flatMap(URL.init(string:)) { return test }
        #endif
        return URL(string: "https://api.github.com/repos/dvavatsioulas/Reprinto/releases/latest")!
    }

    /// No cookies, nothing cached on disk, always a fresh answer.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 120
        return URLSession(configuration: configuration)
    }()

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    private static func isNewer(_ other: String) -> Bool { other.compare(version, options: .numeric) == .orderedDescending }

    /// Release downloads must come from GitHub over HTTPS.
    private static func isTrusted(_ url: URL) -> Bool {
        #if TESTFEED
        return true
        #else
        return url.scheme == "https" && url.host == "github.com"
        #endif
    }

    /// Looks for a newer release; `done` runs on the main queue.
    static func check(_ done: @escaping @MainActor @Sendable (Check) -> Void) {
        let finish = onMain(done)
        var request = URLRequest(url: feed)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, error in
            if (response as? HTTPURLResponse)?.statusCode == 404 {
                return finish(.failed("Reprinto has no public release on GitHub yet."))
            }
            guard let data, let release = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tag = release["tag_name"] as? String else {
                return finish(.failed(error?.localizedDescription ?? "No published release was found."))
            }
            let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard isNewer(latest) else { return finish(.upToDate) }
            let assets = release["assets"] as? [[String: Any]] ?? []
            guard let asset = assets.first(where: { ($0["name"] as? String)?.hasSuffix(".zip") == true }),
                  let url = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)), isTrusted(url),
                  let size = asset["size"] as? Int, size <= maxDownload else {
                return finish(.failed("Release \(latest) has no valid app attached."))
            }
            finish(.available(latest, url))
        }.resume()
    }

    /// Downloads and installs a release found by `check`; `done` gets nil on success or the reason it failed.
    static func install(from url: URL, _ done: @escaping @MainActor @Sendable (String?) -> Void) {
        let finish = onMain(done)
        session.downloadTask(with: url) { file, _, error in
            do {
                guard let file else { throw Failure(error?.localizedDescription ?? "The download failed.") }
                try install(zip: file)
                finish(nil)
            } catch {
                finish(error.localizedDescription)
            }
        }.resume()
    }

    private static func onMain<T: Sendable>(_ done: @escaping @MainActor @Sendable (T) -> Void) -> @Sendable (T) -> Void {
        { value in DispatchQueue.main.async { MainActor.assumeIsolated { done(value) } } }
    }

    /// Starts the freshly installed copy once this one has quit.
    @MainActor
    static func relaunch() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? shell.run()
        NSApp.terminate(nil)
    }

    private static func install(zip: URL) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("Reprinto-update-\(UUID().uuidString)")
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        try tool("/usr/bin/ditto", "-x", "-k", zip.path, work.path)
        let update = work.appendingPathComponent("Reprinto.app")
        guard (try? update.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else {
            throw Failure("The download does not contain Reprinto.")
        }
        try verifySignature(of: update)
        // The signed app itself must be newer, so an old genuine release can't be replayed as an "update".
        guard let bundled = Bundle(url: update)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              isNewer(bundled) else { throw Failure("The download is not newer than this version.") }
        try? tool("/usr/bin/xattr", "-dr", "com.apple.quarantine", update.path)
        _ = try files.replaceItemAt(Bundle.main.bundleURL, withItemAt: update)
    }

    /// The update, helper included, must satisfy this app's own designated requirement:
    /// same bundle ID, same certificate.
    private static func verifySignature(of app: URL) throws {
        var me: SecCode?, mine: SecStaticCode?, requirement: SecRequirement?, candidate: SecStaticCode?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(app as CFURL, [], &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(
                  candidate, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode),
                  requirement) == errSecSuccess
        else { throw Failure("The update is not signed by the Reprinto developer, so it was not installed.") }
    }

    private static func tool(_ path: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("\(path) failed while installing the update.") }
    }
}
