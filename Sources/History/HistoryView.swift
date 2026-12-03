import SwiftUI

/// The history window's content: a header with the count and Clear History…,
/// an empty state, or the adaptive card grid (spec §5).
struct HistoryView: View {
    var store: HistoryStore
    var onCopy: (HistoryEntry) -> Void = { _ in }
    var onPaste: (HistoryEntry) -> Void = { _ in }
    var onEdit: (HistoryEntry) -> Void = { _ in }
    var onDelete: (HistoryEntry) -> Void = { _ in }
    var onClear: () -> Void = {}
    var onSaveAs: (HistoryEntry) -> Void = { _ in }
    var onCaptureScreen: () -> Void = {}
    var onCaptureArea: () -> Void = {}
    var onCaptureWindow: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 4)
            if store.entries.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid
            }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    private var header: some View {
        HStack {
            Text(countText)
                .font(.headline)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Clear History…", action: onClear)
                .disabled(store.entries.isEmpty)
                .help("Delete every screenshot in the history")
        }
    }

    private var countText: String {
        let count = store.entries.count
        return "\(count) screenshot\(count == 1 ? "" : "s")"
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: 16)],
                spacing: 16
            ) {
                ForEach(store.entries) { entry in
                    HistoryCardView(
                        entry: entry,
                        store: store,
                        onCopy: { onCopy(entry) },
                        onPaste: { onPaste(entry) },
                        onEdit: { onEdit(entry) },
                        onDelete: { onDelete(entry) },
                        onSaveAs: { onSaveAs(entry) }
                    )
                }
            }
            .padding(20)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("No screenshots yet")
                .font(.title3.weight(.medium))
            Text("Captures you take appear here.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Capture Screen", action: onCaptureScreen)
                Button("Capture Area", action: onCaptureArea)
                Button("Capture Window", action: onCaptureWindow)
            }
            .padding(.top, 6)
        }
        .padding(40)
    }
}
