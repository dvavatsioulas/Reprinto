// Installs and removes the helper that copies print jobs out of the CUPS spool.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import Foundation

/// The CUPS spool is readable only by root. A tiny launch daemon (ReprintoHelper) copies new
/// files from it into an inbox that belongs to the user. launchd starts it only when the spool
/// changes, so nothing runs while you are not printing.
enum Helper {
    static let label = "app.reprinto.helper"
    static let support = URL(fileURLWithPath: "/Library/Application Support/Reprinto")
    static let inbox = support.appendingPathComponent("Inbox")
    static let plist = "/Library/LaunchDaemons/\(label).plist"
    static let tool = "/Library/PrivilegedHelperTools/\(label)"
    /// Bump whenever ReprintoHelper or the daemon settings change: an app update then asks once to
    /// install the new helper. Updates that leave the helper alone need no password.
    static let revision = 1
    private static let revisionFile = support.appendingPathComponent("helper-revision")

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plist) }

    /// Installed by an older Reprinto. Helpers from before revisions were recorded are revision 1.
    static var isOutdated: Bool {
        guard isInstalled else { return false }
        let installed = (try? String(contentsOf: revisionFile, encoding: .utf8))
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
        return installed < revision
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        let cancelled: Bool
    }

    static func install() throws {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/ReprintoHelper").path
        guard FileManager.default.isExecutableFile(atPath: bundled) else {
            throw Failure(errorDescription: "ReprintoHelper is missing from the app.", cancelled: false)
        }
        let daemon: [String: Any] = [
            "Label": label,
            "ProgramArguments": [tool, inbox.path, String(getuid())],
            "WatchPaths": ["/private/var/spool/cups"],
            "RunAtLoad": true, // saves what is already in the spool
            "ProcessType": "Background",
        ]
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("\(label).plist")
        try PropertyListSerialization.data(fromPropertyList: daemon, format: .xml, options: 0).write(to: temporary)
        defer { try? FileManager.default.removeItem(at: temporary) }

        try runAsAdmin("""
            set -e
            mkdir -p \(quote(inbox.path))
            chown root:wheel \(quote(support.path)) && chmod 755 \(quote(support.path))
            chown \(getuid()):20 \(quote(inbox.path)) && chmod 700 \(quote(inbox.path))
            mkdir -p /Library/PrivilegedHelperTools
            install -m 755 -o root -g wheel \(quote(bundled)) \(quote(tool))
            install -m 644 -o root -g wheel \(quote(temporary.path)) \(quote(plist))
            launchctl bootout system/\(label) 2>/dev/null || true
            launchctl bootstrap system \(quote(plist))
            echo \(revision) > \(quote(revisionFile.path))
            """, prompt: "Reprinto wants to install a small helper that saves a copy of everything you print.")
    }

    static func uninstall() throws {
        try runAsAdmin("""
            launchctl bootout system/\(label) 2>/dev/null || true
            rm -f \(quote(plist)) \(quote(tool))
            rm -rf \(quote(support.path))
            """, prompt: "Reprinto wants to remove its helper. Prints you already saved stay where they are.")
    }

    private static func quote(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runAsAdmin(_ shell: String, prompt: String) throws {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        let source = "do shell script \"\(escape(shell))\" with prompt \"\(escape(prompt))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let code = error[NSAppleScript.errorNumber] as? Int
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown error."
            throw Failure(errorDescription: message, cancelled: code == -128)
        }
    }
}
