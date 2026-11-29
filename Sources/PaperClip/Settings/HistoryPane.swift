import AppKit
import SwiftUI

struct HistoryPane: View {
    @ObservedObject var transfers: FileTransfers
    @ObservedObject var notices: PhoneNotifications
    @ViewState private var tab = 0
    @ViewState private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("History", selection: $tab) {
                Text("Transfers").tag(0)
                Text("Notifications").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding()
            if tab == 0 { transferHistory }
            else { notificationHistory }
        }
        .navigationTitle("History")
        .searchable(text: $query, placement: .automatic)
    }

    private var transferHistory: some View {
        let items = transfers.items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return Group {
            if items.isEmpty {
                ContentUnavailableView("No transfers", systemImage: "arrow.left.arrow.right")
            } else {
                List(items, id: \.id) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(item.name).lineLimit(1)
                            Spacer()
                            Text(item.date, style: .relative).foregroundStyle(.secondary)
                        }
                        HStack {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                            Text(String(describing: item.status).capitalized)
                            Spacer()
                            if let url = item.fileURL, FileManager.default.fileExists(atPath: url.path) {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if item.fractionCompleted > 0 && item.fractionCompleted < 1 {
                            ProgressView(value: item.fractionCompleted).labelsHidden()
                        }
                        switch item.status {
                        case .awaitingAcceptance where item.direction == .incoming:
                            HStack {
                                Button("Accept") { transfers.accept(item.id) }
                                Button("Decline") { transfers.reject(item.id) }
                            }
                        case .transferring:
                            HStack {
                                Button("Pause") { transfers.pause(item.id) }
                                Button("Cancel") { transfers.cancel(item.id) }
                            }
                        case .paused:
                            HStack {
                                Button("Resume") { transfers.resume(item.id) }
                                Button("Cancel") { transfers.cancel(item.id) }
                            }
                        case .queued, .offered, .awaitingAcceptance:
                            Button("Cancel") { transfers.cancel(item.id) }
                        case .completed, .rejected, .canceled, .failed:
                            EmptyView()
                        }
                        if let error = item.error {
                            Text(error).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    private var notificationHistory: some View {
        let items = notices.history.filter { notice in
            query.isEmpty || [notice.title, notice.body, notice.app].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        return Group {
            if items.isEmpty {
                ContentUnavailableView("No notifications", systemImage: "bell")
            } else {
                List(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.app).font(.callout)
                            Spacer()
                            Text(item.date, style: .relative)
                        }
                        .foregroundStyle(.secondary)
                        Text(item.title).fontWeight(.medium)
                        if !item.body.isEmpty { Text(item.body).font(.callout) }
                    }
                    .padding(.vertical, 5)
                }
                Button("Clear Notification History", role: .destructive) { notices.clear() }.padding()
            }
        }
    }
}
