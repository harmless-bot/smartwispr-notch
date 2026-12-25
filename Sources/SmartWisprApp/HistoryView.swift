import AppKit
import SmartWisprCore
import SwiftUI
import UniformTypeIdentifiers

/// Publishes history changes to the History window.
@MainActor
final class HistoryModel: ObservableObject {
    let store: HistoryStore
    @Published private(set) var version = 0

    init(store: HistoryStore) { self.store = store }

    func changed() { version += 1 }

    func delete(_ record: DictationRecord) {
        store.delete(id: record.id)
        changed()
    }
}

/// Every saved dictation, searchable, with copy, paste-again, delete and Markdown export.
struct HistoryView: View {
    @ObservedObject var model: HistoryModel
    var onPaste: (String) -> Void

    @State private var query = ""
    @State private var copiedID: UUID?

    private var results: [DictationRecord] {
        _ = model.version
        return model.store.search(query)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if results.isEmpty {
                empty
            } else {
                List {
                    ForEach(results) { record in
                        row(record)
                            .listRowSeparator(.visible)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .listStyle(.inset)
                .animation(.snappy(duration: 0.25), value: results.map(\.id))
            }
        }
        .frame(minWidth: 520, idealWidth: 580, minHeight: 420, idealHeight: 560)
        .tint(.smartViolet)
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search dictations or apps", text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        .buttonStyle(.plain)
                        .help("Clear search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.6)))

            Text("\(results.count) of \(model.store.records.count)")
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Button(action: export) {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(results.isEmpty)
            .help("Save these dictations as a Markdown file")
        }
        .padding(12)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: query.isEmpty ? "waveform" : "text.magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Color.smartViolet.opacity(0.7))
            Text(query.isEmpty ? "No dictations yet" : "Nothing matches “\(query)”")
                .font(.headline)
            Text(query.isEmpty ? "Hold ⌥ Space and start talking. What you say shows up here." : "Try fewer or different words.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ record: DictationRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(record.app).font(.caption.weight(.semibold))
                Text("·").foregroundStyle(.tertiary)
                Text(record.date, format: .relative(presentation: .named)).font(.caption)
                Text("·").foregroundStyle(.tertiary)
                Text("\(record.wordCount) words").font(.caption).monospacedDigit()
                Spacer()
                if copiedID == record.id {
                    Label("Copied", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .foregroundStyle(.secondary)
            Text(record.text)
                .font(.body)
                .textSelection(.enabled)
                .lineLimit(6)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { copy(record) }
        .contextMenu {
            Button("Copy") { copy(record) }
            Button("Paste into Last App") { onPaste(record.text) }
            Divider()
            Button("Delete", role: .destructive) { withAnimation { model.delete(record) } }
        }
    }

    private func copy(_ record: DictationRecord) {
        Paste.copy(record.text)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copiedID = record.id }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation { if copiedID == record.id { copiedID = nil } }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "SmartWispr dictations.md"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? HistoryStore.markdown(results).write(to: url, atomically: true, encoding: .utf8)
    }
}
