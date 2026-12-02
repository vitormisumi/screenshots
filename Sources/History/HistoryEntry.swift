import Foundation

/// One stored screenshot and the metadata in its sidecar JSON (spec §5).
///
/// `id` names both files in the history directory: `<uuid>.png` holds the
/// latest flattened image and `<uuid>.json` holds this record.
struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let kind: CaptureKind
    var pixelWidth: Int
    var pixelHeight: Int
    /// When the image was last replaced from the editor, if ever.
    var editedAt: Date?
}
