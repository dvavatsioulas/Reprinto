// The settings window.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import SwiftUI

struct SettingsView: View {
    @ObservedObject var archive: Archive
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section {
                Picker("Keep prints for", selection: $archive.retention.days) {
                    ForEach(Retention.dayChoices, id: \.self) { Text(Self.age($0)).tag($0) }
                }
                Picker("Archive size limit", selection: $archive.retention.megabytes) {
                    ForEach(Retention.megabyteChoices, id: \.self) { Text(Self.size($0)).tag($0) }
                }
            } header: {
                Text("Storage")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    usage
                    Text("When a limit is reached, the oldest prints move to the Bin and leave the history.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }
            Section {
                Toggle("Open at login", isOn: Binding(get: { state.openAtLogin }, set: { state.setOpenAtLogin($0) }))
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var usage: some View {
        let limit = archive.retention.megabytes * 1_000_000
        let saved = archive.jobs.filter(\.hasFile).count
        return VStack(alignment: .leading, spacing: 4) {
            if limit > 0 {
                ProgressView(value: Double(min(archive.bytes, limit)), total: Double(limit))
            }
            Text("\(saved == 1 ? "1 saved print uses" : "\(saved) saved prints use") \(archive.bytes.formatted(.byteCount(style: .file)))"
                 + (limit > 0 ? " of \(Self.size(archive.retention.megabytes))." : "."))
        }
    }

    static func age(_ days: Int) -> String {
        switch days {
        case 0: "Forever"
        case 365: "1 year"
        case 730: "2 years"
        default: "\(Int((Double(days) / 30.4).rounded())) months"
        }
    }

    static func size(_ megabytes: Int) -> String {
        megabytes == 0 ? "No limit" : (megabytes * 1_000_000).formatted(.byteCount(style: .file))
    }
}
