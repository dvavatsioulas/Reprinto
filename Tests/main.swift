// End-to-end test without root: a fake spool → ReprintoHelper → inbox → Archive.
// Run: Tests/run.sh
import AppKit

@MainActor func check(_ ok: Bool, _ what: String, line: Int = #line) {
    print(ok ? "✓ \(what)" : "✗ \(what) (line \(line))")
    if !ok { failures += 1 }
}
nonisolated(unsafe) var failures = 0

/// Builds a control file the way cupsd writes one: a binary IPP message.
func controlFile(jobID: Int32, name: String, created: Int32, pages: Int32) -> Data {
    var d = Data([2, 0, 0, 2, 0, 0, 0, 1])
    func attr(_ tag: UInt8, _ name: String, _ value: Data) {
        d.append(tag)
        d.append(contentsOf: [UInt8(name.utf8.count >> 8), UInt8(name.utf8.count & 0xFF)]); d.append(contentsOf: Array(name.utf8))
        d.append(contentsOf: [UInt8(value.count >> 8), UInt8(value.count & 0xFF)]); d.append(value)
    }
    func int(_ v: Int32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    d.append(0x01)
    attr(0x47, "attributes-charset", Data("utf-8".utf8))
    d.append(0x02)
    attr(0x21, "job-id", int(jobID))
    attr(0x45, "job-printer-uri", Data("ipp://localhost/printers/Brother_HL_L5100DN_series".utf8))
    attr(0x42, "job-name", Data(name.utf8))
    attr(0x41, "", Data("extra value".utf8)) // second value: ignored
    attr(0x36, "job-originating-user-name", Data([0, 2]) + Data("en".utf8) + Data([0, 5]) + Data("dimvv".utf8))
    attr(0x34, "job-media-col", Data()) // a collection: skipped
    attr(0x4A, "", Data("media-size".utf8))
    attr(0x37, "", Data())
    attr(0x21, "time-at-creation", int(created))
    attr(0x23, "job-state", int(9))
    attr(0x21, "job-impressions-completed", int(pages))
    d.append(0x03)
    return d
}

@MainActor func run() throws {
    let fm = FileManager.default
    let root = URL(fileURLWithPath: CommandLine.arguments[2])
    try? fm.removeItem(at: root)
    let spool = root.appendingPathComponent("spool"), support = root.appendingPathComponent("support")
    let inbox = support.appendingPathComponent("Inbox"), archiveFolder = root.appendingPathComponent("Reprinto")
    for dir in [spool, inbox] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }

    // 17 Dec 2026 14:32 local time
    let created = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 14, minute: 32))!
    let createdSeconds = Int32(created.timeIntervalSince1970)
    try controlFile(jobID: 42, name: "Invoice 42.docx", created: createdSeconds, pages: 3).write(to: spool.appendingPathComponent("c00042"))
    try Data("%PDF-1.4\n%fake\n".utf8).write(to: spool.appendingPathComponent("d00042-001"))
    try Data("junk".utf8).write(to: spool.appendingPathComponent("cache"))

    let parsed = ControlFile(data: try Data(contentsOf: spool.appendingPathComponent("c00042")))
    check(parsed?.strings["job-name"] == "Invoice 42.docx", "parses job-name")
    check(parsed?.strings["job-originating-user-name"] == "dimvv", "parses name-with-language")
    check(parsed?.integers["job-impressions-completed"] == 3, "parses integers")

    func helper() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: CommandLine.arguments[1])
        p.arguments = [inbox.path, String(getuid())]
        p.environment = ["REPRINTO_TEST_SPOOL": spool.path]
        try p.run(); p.waitUntilExit()
        check(p.terminationStatus == 0, "helper exits cleanly")
    }
    try helper()
    let copied = Set(try fm.contentsOfDirectory(atPath: inbox.path))
    check(copied == ["c00042", "d00042-001"], "helper copies only spool files: \(copied.sorted())")

    let archive = Archive(folder: archiveFolder, inbox: inbox, support: support, defaults: nil)
    archive.importInbox()
    check(archive.jobs.count == 1, "one job in history")
    let job = archive.jobs.first
    check(job?.name == "Invoice 42.docx" && job?.printerName == "Brother HL L5100DN series" && job?.pages == 3, "job details")
    let month = "12 " + {
        let f = DateFormatter(); f.dateFormat = "LLLL"; return f.string(from: created).capitalized
    }()
    let expected = archiveFolder.path + "/2026/\(month)/17 Dec 2026 14.32 Invoice 42.pdf"
    check(job?.file == expected, "file sorted by year and month: \(job?.file ?? "nil")")
    check(job?.hasFile == true, "file exists")
    check(try fm.contentsOfDirectory(atPath: inbox.path).isEmpty, "inbox emptied")

    try helper()
    check(try fm.contentsOfDirectory(atPath: inbox.path).isEmpty, "unchanged spool is not copied again")

    // cupsd rewrites the control file as the job moves on.
    try controlFile(jobID: 42, name: "Invoice 42.docx", created: createdSeconds, pages: 4).write(to: spool.appendingPathComponent("c00042"))
    try helper()
    archive.importInbox()
    check(archive.jobs.count == 1 && archive.jobs.first?.pages == 4, "updated control file updates the same job")

    // A new job; history comes back after a restart.
    try controlFile(jobID: 43, name: "Boarding pass", created: createdSeconds + 600, pages: 1).write(to: spool.appendingPathComponent("c00043"))
    try Data("%PDF-1.4\n%second\n".utf8).write(to: spool.appendingPathComponent("d00043-001"))
    try helper()
    archive.importInbox()
    let reloaded = Archive(folder: archiveFolder, inbox: inbox, support: support, defaults: nil)
    check(reloaded.jobs.map(\.name) == ["Boarding pass", "Invoice 42.docx"], "history saved, newest first")
    check(Archive.cleanName("a/b: c.pdf") == "a-b- c", "file names are cleaned")

    // Retention: oldest first, the newest always stays.
    for (id, offset, kilobytes) in [(44, 1200, 300), (45, 1800, 1200)] as [(Int32, Int32, Int)] {
        try controlFile(jobID: id, name: "Scan \(id)", created: createdSeconds + offset, pages: 1).write(to: spool.appendingPathComponent("c000\(id)"))
        try (Data("%PDF-1.4\n".utf8) + Data(count: kilobytes * 1000)).write(to: spool.appendingPathComponent("d000\(id)-001"))
    }
    try helper()
    archive.usesBin = false
    archive.retention = Retention(days: 0, megabytes: 0)
    archive.importInbox()
    check(archive.jobs.count == 4 && archive.bytes > 1_500_000, "no limits keep everything: \(archive.bytes) bytes")
    let oldest = archive.jobs.last?.file ?? ""
    archive.retention = Retention(days: 30, megabytes: 0)
    archive.tidy(now: created.addingTimeInterval(30 * 86400 + 900))
    check(archive.jobs.map(\.name) == ["Scan 45", "Scan 44"], "age limit removes prints older than 30 days")
    check(!fm.fileExists(atPath: oldest), "their files are gone")
    archive.retention = Retention(days: 0, megabytes: 1)
    check(archive.jobs.map(\.name) == ["Scan 45"], "size limit removes the oldest")
    check(archive.jobs.first?.hasFile == true && archive.bytes > 1_000_000, "the newest stays even over the limit")
    let restarted = Archive(folder: archiveFolder, inbox: inbox, support: support, defaults: nil)
    check(restarted.jobs.map(\.name) == ["Scan 45"], "trimmed history is saved")
}

MainActor.assumeIsolated {
    do { try run() } catch { print("✗ \(error)"); failures += 1 }
    print(failures == 0 ? "All tests passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
