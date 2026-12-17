// The history window.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import SwiftUI

struct HistoryView: View {
    @ObservedObject var archive: Archive
    @ObservedObject var state: AppState
    // State lives in AppState: SwiftUI's @State is a macro that needs full Xcode to build.
    private var search: String { state.search }
    private var selection: Set<PrintJob.ID> { state.selection }

    private var rows: [PrintJob] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return archive.jobs }
        return archive.jobs.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.printerName.localizedCaseInsensitiveContains(query) }
    }

    private var selected: PrintJob? {
        selection.count == 1 ? archive.jobs.first { selection.contains($0.id) } : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if !state.helperInstalled { banner }
            HStack(spacing: 8) {
                TextField("Search prints", text: $state.search)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Spacer()
                Button { selected.map(Reprint.run) } label: { Label("Reprint…", systemImage: "printer") }
                    .disabled(selected?.hasFile != true)
                Button { selected.map(archive.reveal) } label: { Label("Show in Finder", systemImage: "folder") }
                    .disabled(selected?.hasFile != true)
            }
            .padding(10)
            Divider()
            table
            Divider()
            HStack {
                Text("\(archive.jobs.count) prints · \(archive.jobs.filter(\.hasFile).count) saved · \(archive.bytes.formatted(.byteCount(style: .file)))")
                Spacer()
                Button("Open Archive Folder") { archive.openFolder() }
                    .buttonStyle(.link)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .frame(minWidth: 620, minHeight: 360)
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.title2)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Turn on Reprinto").font(.headline)
                Text("Reprinto needs your password once to install a tiny helper that copies each print out of the macOS print queue.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Turn On Reprinto…") { state.installHelper() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(14)
        .background(.tint.opacity(0.08))
    }

    private var table: some View {
        Table(rows, selection: $state.selection) {
            TableColumn("Printed") { job in
                Text(job.created, format: .dateTime.day().month(.abbreviated).year().hour().minute())
                    .monospacedDigit()
            }
            .width(min: 130, ideal: 150, max: 180)
            TableColumn("Document") { job in
                HStack(spacing: 6) {
                    Image(systemName: job.hasFile ? "doc.richtext" : "doc")
                        .foregroundStyle(job.hasFile ? Color.accentColor : .secondary)
                    Text(job.name).lineLimit(1).truncationMode(.middle)
                }
                .opacity(job.hasFile ? 1 : 0.55)
                .help(job.hasFile ? job.file ?? "" : "Printed before Reprinto was saving prints. Only the name and date are known.")
            }
            TableColumn("Printer") { job in Text(job.printerName).lineLimit(1) }
                .width(min: 100, ideal: 180)
            TableColumn("Pages") { job in Text(job.pages.map(String.init) ?? "–").monospacedDigit() }
                .width(50)
        }
        .contextMenu(forSelectionType: PrintJob.ID.self) { ids in
            if ids.count == 1, let job = archive.jobs.first(where: { ids.contains($0.id) }) {
                Button("Reprint…") { Reprint.run(job) }.disabled(!job.hasFile)
                Button("Open") { archive.open(job) }.disabled(!job.hasFile)
                Button("Show in Finder") { archive.reveal(job) }.disabled(!job.hasFile)
            }
        } primaryAction: { ids in
            for job in archive.jobs where ids.contains(job.id) { archive.open(job) }
        }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Nothing printed yet" : "No matches",
                                       systemImage: search.isEmpty ? "printer" : "magnifyingglass",
                                       description: Text(search.isEmpty ? "Everything you print shows up here." : "Try another name or printer."))
            }
        }
    }
}
