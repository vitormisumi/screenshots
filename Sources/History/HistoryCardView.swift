import SwiftUI

/// One history card: checkerboard-backed thumbnail, kind glyph, capture date
/// and pixel dimensions, hover actions and a context menu (spec §5).
struct HistoryCardView: View {
    let entry: HistoryEntry
    let store: HistoryStore
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}
    var onSaveAs: () -> Void = {}

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            thumbnail
            metadata
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(nsColor: .separatorColor))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityDescription(for: entry))
        .accessibilityHint(Self.deleteAccessibilityHint)
        .accessibilityAction(named: Text("Copy"), onCopy)
        .accessibilityAction(named: Text("Paste"), onPaste)
        .accessibilityAction(named: Text("Edit"), onEdit)
        .accessibilityAction(named: Text("Save As…"), onSaveAs)
        .accessibilityAction(named: Text("Delete"), onDelete)
        .contextMenu {
            Button("Copy", action: onCopy)
            Button("Paste", action: onPaste)
            Button("Edit", action: onEdit)
            Button("Save As…", action: onSaveAs)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }

    private var thumbnail: some View {
        ZStack {
            CheckerboardView()
                .accessibilityHidden(true)
            if let image = store.thumbnail(for: entry.id) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .overlay(alignment: .bottomTrailing) {
            if isHovering {
                hoverActions
                    .padding(8)
            }
        }
    }

    private var hoverActions: some View {
        HStack(spacing: 2) {
            actionButton(symbol: "doc.on.doc", help: "Copy", action: onCopy)
            actionButton(symbol: "doc.on.clipboard", help: "Paste", action: onPaste)
            actionButton(symbol: "pencil", help: "Edit", action: onEdit)
            actionButton(symbol: "trash", help: "Delete", tint: .red, action: onDelete)
        }
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
    }

    private func actionButton(
        symbol: String,
        help: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    /// Spoken when the card is focused, so the immediate Delete action is not
    /// a surprise. The visible metadata keeps the multiplication sign.
    static let deleteAccessibilityHint =
        "Delete removes this capture immediately, without confirmation."

    /// What VoiceOver reads for the whole card. The visible metadata is part of
    /// it because the card ignores its children; an edited capture says so.
    static func accessibilityDescription(for entry: HistoryEntry) -> String {
        var description = "\(FilenameTemplate.kindName(for: entry.kind)) capture, "
            + entry.createdAt.formatted(date: .abbreviated, time: .shortened)
            + ", \(entry.pixelWidth) by \(entry.pixelHeight) pixels"
        if entry.editedAt != nil {
            description += ", Edited"
        }
        return description
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Label(kindName, systemImage: kindSymbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if entry.editedAt != nil {
                    Text("Edited")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
            }
            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 12))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text("\(entry.pixelWidth) × \(entry.pixelHeight)")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var kindName: String {
        FilenameTemplate.kindName(for: entry.kind)
    }

    private var kindSymbol: String {
        switch entry.kind {
        case .screen:
            return "display"
        case .area:
            return "rectangle.dashed"
        case .window:
            return "macwindow"
        }
    }
}

/// A subtle checkerboard behind transparent thumbnails.
private struct CheckerboardView: View {
    private let square: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let base = Color(nsColor: .windowBackgroundColor)
            let tile = Color.primary.opacity(0.06)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var column = 0
                var x: CGFloat = 0
                while x < size.width {
                    if (row + column).isMultiple(of: 2) {
                        context.fill(
                            Path(CGRect(x: x, y: y, width: square, height: square)),
                            with: .color(tile)
                        )
                    }
                    x += square
                    column += 1
                }
                y += square
                row += 1
            }
        }
    }
}
