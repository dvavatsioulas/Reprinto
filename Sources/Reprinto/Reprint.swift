// Prints a saved job again.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import AppKit
import PDFKit

@MainActor
enum Reprint {
    /// PDFs open the standard print dialog with the original printer picked. Other formats
    /// (PostScript, images) go straight back to their printer after you confirm.
    static func run(_ job: PrintJob) {
        guard let url = job.fileURL, job.hasFile else {
            alert("This print was not saved", "Reprinto only has its name and date.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let printer = matchingPrinter(job.printer)

        if url.pathExtension == "pdf", let document = PDFDocument(url: url) {
            let info = NSPrintInfo.shared.copy() as! NSPrintInfo
            if let printer { info.printer = printer }
            guard let operation = document.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: true) else { return }
            operation.jobTitle = job.name
            operation.showsPrintPanel = true
            operation.showsProgressPanel = true
            operation.run()
            return
        }

        guard !job.printer.isEmpty else {
            NSWorkspace.shared.open(url) // no printer to send it to: let Preview handle it
            return
        }
        let confirm = NSAlert()
        confirm.messageText = "Print “\(job.name)” again?"
        confirm.informativeText = "It goes to \(printer?.name ?? job.printerName)."
        confirm.addButton(withTitle: "Print")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        let lp = Process()
        lp.executableURL = URL(fileURLWithPath: "/usr/bin/lp")
        lp.arguments = ["-d", job.printer, "-t", job.name, url.path]
        do { try lp.run() } catch { alert("Could not print", error.localizedDescription) }
    }

    /// CUPS queue names ("Brother_HL_L5100DN_series") differ from the names AppKit shows
    /// ("Brother HL-L5100DN series"), so compare only letters and digits.
    private static func matchingPrinter(_ queue: String) -> NSPrinter? {
        func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard !queue.isEmpty else { return nil }
        return NSPrinter.printerNames.first { key($0) == key(queue) }.flatMap { NSPrinter(name: $0) }
    }

    static func alert(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }
}
