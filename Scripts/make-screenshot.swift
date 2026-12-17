// Renders the history window with made-up prints into Resources/screenshot.png, for the README.
// Run: Scripts/make-screenshot.sh
import AppKit
import SwiftUI

@MainActor func render() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("reprinto-screenshot")
    try? fm.removeItem(at: root)
    let support = root.appendingPathComponent("support"), folder = root.appendingPathComponent("Reprinto")
    try fm.createDirectory(at: support, withIntermediateDirectories: true)

    let calendar = Calendar.current
    func day(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    let samples: [(String, String, Date, Int?, Int, Bool)] = [ // name, printer, date, pages, KB, saved
        ("Boarding pass ATH-LHR.pdf", "HP_LaserJet_Pro_M404", day(12, 17, 14, 42), 2, 180, true),
        ("Invoice 2026-118.pdf", "HP_LaserJet_Pro_M404", day(12, 17, 14, 32), 1, 95, true),
        ("Lease agreement (signed).pdf", "Brother_HL_L5100DN_series", day(12, 15, 18, 5), 12, 2400, true),
        ("Tax form E1 2026", "Brother_HL_L5100DN_series", day(12, 11, 10, 20), 6, 860, true),
        ("Recipe - Lemon olive oil cake", "Canon_PIXMA_TS5350", day(12, 8, 19, 47), 1, 310, true),
        ("Concert tickets", "Canon_PIXMA_TS5350", day(12, 3, 21, 14), 2, 540, true),
        ("Thesis draft v3.docx", "Brother_HL_L5100DN_series", day(11, 28, 9, 15), 48, 3900, true),
        ("Car insurance certificate", "HP_LaserJet_Pro_M404", day(11, 21, 16, 3), 3, 420, true),
        ("Gym membership form", "HP_LaserJet_Pro_M404", day(11, 14, 12, 30), 2, 0, false),
        ("Shipping label 1Z999AA1", "Canon_PIXMA_TS5350", day(11, 9, 11, 52), 1, 0, false),
    ]
    var jobs: [PrintJob] = []
    for (number, sample) in samples.enumerated() {
        let (name, printer, created, pages, kilobytes, saved) = sample
        var job = PrintJob(id: "\(100 + number)-\(Int(created.timeIntervalSince1970))", jobID: 100 + number, name: name,
                           printer: printer, user: "me", created: created, pages: pages)
        if saved {
            let url = folder.appendingPathComponent("\(number).pdf")
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: kilobytes * 1000).write(to: url)
            job.file = url.path
            job.fileSize = kilobytes * 1000
        }
        jobs.append(job)
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(jobs).write(to: support.appendingPathComponent("history.json"))

    let archive = Archive(folder: folder, inbox: root.appendingPathComponent("Inbox"), support: support, defaults: nil)
    archive.usesBin = false
    archive.retention = Retention(days: 0, megabytes: 0) // also measures the archive
    let state = AppState(archive: archive)
    state.helperInstalled = true
    state.selection = [jobs[1].id]

    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 352),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Reprinto"
    window.contentViewController = NSHostingController(rootView: HistoryView(archive: archive, state: state))
    window.setContentSize(NSSize(width: 820, height: 352))
    window.center()
    window.alphaValue = 0.01 // on screen, so it can be the active window, but not visible
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil) // draws as the active window
    window.makeFirstResponder(nil)
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.5)) // let SwiftUI lay out the table

    let frame = window.contentView!.superview! // includes the title bar
    let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)!
    frame.cacheDisplay(in: frame.bounds, to: bitmap)
    let output = URL(fileURLWithPath: CommandLine.arguments[1])
    try bitmap.representation(using: .png, properties: [:])!.write(to: output)
    print("Wrote \(output.path) (\(bitmap.pixelsWide)×\(bitmap.pixelsHigh))")
    try? fm.removeItem(at: root)
}

@main
enum Screenshot {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        do { try render() } catch { print("✗ \(error)"); exit(1) }
        exit(0)
    }
}
