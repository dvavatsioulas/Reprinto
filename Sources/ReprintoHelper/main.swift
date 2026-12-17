// ReprintoHelper: the only part of Reprinto that runs as root.
// launchd starts it whenever /var/spool/cups changes. It copies new spool files into the
// user's inbox and exits. It parses nothing and never changes or deletes anything in the spool.
// Changing it? Bump Helper.revision so updated apps install the new copy.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import Foundation

// The spool can be overridden only for tests; launchd never sets it.
let spool = ProcessInfo.processInfo.environment["REPRINTO_TEST_SPOOL"] ?? "/private/var/spool/cups"
let arguments = CommandLine.arguments
guard arguments.count == 3, let uid = uid_t(arguments[2]) else {
    FileHandle.standardError.write(Data("usage: ReprintoHelper <inbox> <uid>\n".utf8))
    exit(64)
}
let inbox = arguments[1]
let ledgerPath = (inbox as NSString).deletingLastPathComponent + "/helper-ledger"
let staffGroup: gid_t = 20

/// `c00042` (job control file) or `d00042-001` (document data).
func isSpoolFile(_ name: String) -> Bool {
    let rest = name.dropFirst()
    switch name.first {
    case "c": return !rest.isEmpty && rest.allSatisfy(\.isNumber)
    case "d":
        let parts = rest.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    default: return false
    }
}

/// Copies `name` from the spool into the inbox. The inbox belongs to the user, so every step
/// goes through the directory's file descriptor and refuses symlinks.
func copy(_ name: String, from source: Int32, into inboxFD: Int32) -> Bool {
    let temporary = ".partial-\(name)-\(getpid())"
    unlinkat(inboxFD, temporary, 0)
    let target = openat(inboxFD, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard target >= 0 else { return false }
    var buffer = [UInt8](repeating: 0, count: 1 << 16)
    var ok = true
    while ok {
        let count = read(source, &buffer, buffer.count)
        if count == 0 { break }
        ok = count > 0 && buffer.withUnsafeBytes { write(target, $0.baseAddress, count) } == count
    }
    ok = ok && fchown(target, uid, staffGroup) == 0 && fchmod(target, 0o600) == 0
    close(target)
    guard ok, renameat(inboxFD, temporary, inboxFD, name) == 0 else {
        unlinkat(inboxFD, temporary, 0)
        return false
    }
    return true
}

/// One pass over the spool. Returns whether anything new was copied.
func copyNewFiles() -> Bool {
    let inboxFD = open(inbox, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard inboxFD >= 0 else { exit(1) }
    defer { close(inboxFD) }
    var info = stat()
    guard fstat(inboxFD, &info) == 0, info.st_uid == uid else { exit(1) }

    let previous = Set((try? String(contentsOfFile: ledgerPath, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [])
    var current = Set<String>()
    var copiedAny = false
    let names = (try? FileManager.default.contentsOfDirectory(atPath: spool)) ?? []
    for name in names where isSpoolFile(name) {
        let source = open(spool + "/" + name, O_RDONLY | O_NOFOLLOW)
        guard source >= 0 else { continue }
        defer { close(source) }
        var file = stat()
        guard fstat(source, &file) == 0, (file.st_mode & S_IFMT) == S_IFREG else { continue }
        // A changed size or time means a new or updated file (control files change with the job's state).
        let key = "\(name) \(file.st_size) \(file.st_mtimespec.tv_sec).\(file.st_mtimespec.tv_nsec)"
        if previous.contains(key) || copy(name, from: source, into: inboxFD) {
            current.insert(key)
            copiedAny = copiedAny || !previous.contains(key)
        }
    }
    // Only files still in the spool are remembered, so the ledger stays small.
    try? current.sorted().joined(separator: "\n").write(toFile: ledgerPath, atomically: true, encoding: .utf8)
    return copiedAny
}

if ProcessInfo.processInfo.environment["REPRINTO_TEST_SPOOL"] != nil {
    _ = copyNewFiles()
    exit(0)
}

// launchd waits at least 10 s between launches, so stay a little while to catch quick jobs.
let start = Date()
var lastChange = Date()
repeat {
    if copyNewFiles() { lastChange = Date() }
    Thread.sleep(forTimeInterval: 1)
} while Date().timeIntervalSince(lastChange) < 15 && Date().timeIntervalSince(start) < 120
