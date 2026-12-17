// The print history and the archive of saved files.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import AppKit

struct PrintJob: Codable, Identifiable, Hashable {
    var id: String // job number and creation time: CUPS reuses numbers after a reset
    var jobID: Int
    var name: String
    var printer: String
    var user: String
    var created: Date
    var pages: Int?
    var file: String?
    var fileSize: Int?

    var fileURL: URL? { file.map { URL(fileURLWithPath: $0) } }
    var hasFile: Bool { file.map { FileManager.default.fileExists(atPath: $0) } ?? false }
    var printerName: String { printer.replacingOccurrences(of: "_", with: " ") }
}

/// How much of the archive to keep. Past either limit the oldest prints go to the Bin.
struct Retention: Equatable {
    var days = 0 // 0: forever
    var megabytes = 1000 // 0: no limit

    static let dayChoices = [30, 91, 182, 365, 730, 0]
    static let megabyteChoices = [500, 1000, 2000, 5000, 10000, 0]

    init(days: Int = 0, megabytes: Int = 1000) {
        self.days = days
        self.megabytes = megabytes
    }

    init(defaults: UserDefaults) {
        self.init()
        if let days = defaults.object(forKey: "keepDays") as? Int { self.days = days }
        if let megabytes = defaults.object(forKey: "sizeLimitMB") as? Int { self.megabytes = megabytes }
    }

    func save(to defaults: UserDefaults) {
        defaults.set(days, forKey: "keepDays")
        defaults.set(megabytes, forKey: "sizeLimitMB")
    }
}

@MainActor
final class Archive: ObservableObject {
    /// Newest first.
    @Published private(set) var jobs: [PrintJob] = []
    /// Space the saved prints take.
    @Published private(set) var bytes = 0
    @Published var retention: Retention {
        didSet {
            guard retention != oldValue else { return }
            defaults.map(retention.save)
            tidy()
        }
    }
    let folder: URL
    let inbox: URL
    private let index: URL
    private var watcher: DispatchSourceFileSystemObject?
    private var importScheduled = false
    private let defaults: UserDefaults?
    /// Off only in tests, which should not fill the Bin.
    var usesBin = true
    private var tidied = Date.distantPast

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Reprinto"),
         inbox: URL = Helper.inbox,
         support: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Reprinto"),
         defaults: UserDefaults? = .standard) {
        self.folder = folder
        self.inbox = inbox
        self.defaults = defaults
        retention = defaults.map(Retention.init(defaults:)) ?? Retention()
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        index = support.appendingPathComponent("history.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: index), let saved = try? decoder.decode([PrintJob].self, from: data) {
            jobs = saved
        }
    }

    /// Imports whatever is waiting and then follows the inbox. Costs nothing while nobody prints.
    func start() {
        importInbox()
        guard watcher == nil else { return }
        let descriptor = Darwin.open(inbox.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if source.data.contains(.delete) || source.data.contains(.rename) {
                    self.stop()
                } else {
                    self.scheduleImport()
                }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
    }

    private func scheduleImport() {
        guard !importScheduled else { return }
        importScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                self?.importScheduled = false
                self?.importInbox()
            }
        }
    }

    /// Turns the helper's raw spool copies into history entries and neatly named files.
    func importInbox() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: inbox.path)) ?? []
        var changed = false

        // Control files first, so each document finds its job.
        for name in names.sorted() where name.hasPrefix("c") {
            guard let number = Int(name.dropFirst()) else { continue }
            let url = inbox.appendingPathComponent(name)
            defer { try? fm.removeItem(at: url) }
            guard let data = try? Data(contentsOf: url), let control = ControlFile(data: data) else { continue }
            let created = control.integers["time-at-creation"].map { Date(timeIntervalSince1970: TimeInterval($0)) }
                ?? modificationDate(url) ?? Date()
            let jobID = control.integers["job-id"] ?? number
            let id = "\(jobID)-\(Int(created.timeIntervalSince1970))"
            var job = jobs.first { $0.id == id }
                ?? PrintJob(id: id, jobID: jobID, name: "", printer: "", user: "", created: created)
            job.name = control.strings["job-name"] ?? control.strings["document-name-supplied"] ?? "Untitled"
            job.user = control.strings["job-originating-user-name"] ?? ""
            if let uri = control.strings["job-printer-uri"] ?? control.strings["printer-uri"] {
                job.printer = URL(string: uri)?.lastPathComponent ?? uri
            }
            let pages = control.integers["job-impressions-completed"] ?? control.integers["job-impressions"]
                ?? control.integers["job-media-sheets-completed"]
            if let pages, pages > 0 { job.pages = pages }
            upsert(job)
            changed = true
        }

        for name in names.sorted() where name.hasPrefix("d") {
            let parts = name.dropFirst().split(separator: "-")
            guard parts.count == 2, let number = Int(parts[0]), let part = Int(parts[1]) else { continue }
            let url = inbox.appendingPathComponent(name)
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
            var job: PrintJob
            if let known = jobs.first(where: { $0.jobID == number }) { // newest first
                job = known
            } else if let date = modificationDate(url), Date().timeIntervalSince(date) > 3600 {
                // Its control file never came. Keep the document anyway.
                job = PrintJob(id: "\(number)-\(Int(date.timeIntervalSince1970))", jobID: number,
                               name: "Print job \(number)", printer: "", user: "", created: date)
            } else {
                continue // wait for its control file
            }

            if part == 1, job.hasFile, job.fileSize == size {
                try? fm.removeItem(at: url) // the same document again
                continue
            }
            let target = part == 1 ? (job.hasFile ? job.fileURL! : destination(for: job, part: 1, data: url))
                : destination(for: job, part: part, data: url)
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.moveItem(at: url, to: target)
                if part == 1 {
                    job.file = target.path
                    job.fileSize = size
                }
                upsert(job)
                changed = true
            } catch {
                NSLog("Reprinto: could not save \(name): \(error.localizedDescription)")
            }
        }
        if changed { save() }
        // Also once an hour, so an age limit applies while nobody prints.
        if changed || Date().timeIntervalSince(tidied) > 3600 { tidy() }
    }

    /// Applies the retention limits, oldest first. The newest print always stays, even when it
    /// alone is over the size limit. Files go to the Bin, so a limit set by mistake can be undone.
    func tidy(now: Date = Date()) {
        tidied = now
        let fm = FileManager.default
        func size(_ path: String) -> Int { (try? fm.attributesOfItem(atPath: path)[.size] as? Int) ?? 0 }
        func files(of job: PrintJob) -> [URL] { // the document and any further parts beside it
            guard let url = job.fileURL, fm.fileExists(atPath: url.path) else { return [] }
            let base = url.deletingPathExtension().lastPathComponent + " (part "
            let siblings = (try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
            return [url] + siblings.filter { $0.hasPrefix(base) }.map { url.deletingLastPathComponent().appendingPathComponent($0) }
        }

        var total = jobs.reduce(0) { $0 + files(of: $1).reduce(0) { $0 + size($1.path) } }
        let cutoff = retention.days > 0 ? now.addingTimeInterval(-Double(retention.days) * 86400) : nil
        let limit = retention.megabytes > 0 ? retention.megabytes * 1_000_000 : Int.max
        var removed = Set<PrintJob.ID>()
        var folders = Set<URL>()

        for job in jobs.dropFirst().reversed() {
            guard total > limit || cutoff.map({ job.created < $0 }) == true else { break }
            var gone = true
            for url in files(of: job) {
                let bytes = size(url.path)
                if (usesBin && (try? fm.trashItem(at: url, resultingItemURL: nil)) != nil) || (try? fm.removeItem(at: url)) != nil {
                    total -= bytes
                    folders.insert(url.deletingLastPathComponent())
                } else {
                    gone = false
                }
            }
            if gone { removed.insert(job.id) }
        }

        // Drop month and year folders left empty.
        for month in folders {
            for directory in [month, month.deletingLastPathComponent()] where directory.path.hasPrefix(folder.path + "/") {
                let rest = ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? ["?"]).filter { $0 != ".DS_Store" }
                if rest.isEmpty { try? fm.removeItem(at: directory) }
            }
        }

        bytes = max(total, 0)
        if !removed.isEmpty {
            jobs.removeAll { removed.contains($0.id) }
            save()
        }
    }

    private func upsert(_ job: PrintJob) {
        jobs.removeAll { $0.id == job.id }
        let position = jobs.firstIndex { $0.created < job.created } ?? jobs.endIndex
        jobs.insert(job, at: position)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(jobs).write(to: index, options: .atomic)
    }

    // MARK: File names

    /// ~/Documents/Reprinto/2026/12 December/17 Dec 2026 14.32 Invoice.pdf
    private func destination(for job: PrintJob, part: Int, data: URL) -> URL {
        let year = Self.format("yyyy", job.created, posix: true)
        let month = Self.format("MM", job.created, posix: true) + " " + Self.format("LLLL", job.created, posix: false).capitalized
        let directory = folder.appendingPathComponent(year).appendingPathComponent(month)
        let base = Self.format("dd MMM yyyy HH.mm", job.created, posix: true) + " " + Self.cleanName(job.name)
            + (part > 1 ? " (part \(part))" : "")
        let ext = Self.fileExtension(data)
        var url = directory.appendingPathComponent(base).appendingPathExtension(ext)
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(base) \(copy)").appendingPathExtension(ext)
            copy += 1
        }
        return url
    }

    private static func format(_ pattern: String, _ date: Date, posix: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = posix ? Locale(identifier: "en_US_POSIX") : .current
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// "Invoice 42.docx" becomes "Invoice 42": the file is saved as what was printed, usually a PDF.
    static func cleanName(_ name: String) -> String {
        var name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (name as NSString).pathExtension
        if (1...5).contains(ext.count), ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
            name = (name as NSString).deletingPathExtension
        }
        if name.hasPrefix(".") { name = "_" + name.dropFirst() }
        if name.count > 120 { name = String(name.prefix(120)) }
        return name.isEmpty ? "Untitled" : name
    }

    /// The spool keeps no extension, so look at the first bytes.
    static func fileExtension(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "bin" }
        defer { try? handle.close() }
        let head = [UInt8]((try? handle.read(upToCount: 8)) ?? Data())
        func starts(_ prefix: [UInt8]) -> Bool { head.starts(with: prefix) }
        if starts(Array("%PDF".utf8)) { return "pdf" }
        if starts(Array("%!".utf8)) { return "ps" }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpg" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts(Array("II*".utf8)) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return "tiff" }
        if starts(Array("RaS2".utf8)) { return "pwg" }
        if starts(Array("UNIRAST".utf8)) { return "urf" }
        return "bin"
    }

    private func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    // MARK: Actions

    func reveal(_ job: PrintJob) {
        guard let url = job.fileURL, job.hasFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func open(_ job: PrintJob) {
        guard let url = job.fileURL, job.hasFile else { return }
        NSWorkspace.shared.open(url)
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
}
