import SwiftUI

struct HistoryRail: View {
    let title: String
    let records: [WatchRecord]

    var body: some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.title2.bold()).padding(.horizontal, 64)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 22) {
                        ForEach(records) { record in
                            NavigationLink(value: record) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(record.media.title).font(.headline).lineLimit(1)
                                    Text(record.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    ProgressView(value: record.duration > 0 ? min(1, record.position / record.duration) : 0)
                                        .tint(.white)
                                    Text(record.completed ? "Completo" : WatchRecord.timestamp(record.position))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .frame(width: 300, alignment: .leading)
                                .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, 64)
                    .padding(.vertical, 14)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}
