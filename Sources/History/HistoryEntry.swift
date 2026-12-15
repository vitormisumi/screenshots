import Foundation

/// One stored screenshot and the metadata in its sidecar JSON (spec §5).
///
/// `id` names the files in the history directory: `<uuid>.png` holds the latest
/// flattened image, `<uuid>.base.png` holds the original unannotated image once
/// the entry has been edited, and `<uuid>.json` holds this record. Sidecars
/// written before annotations were persisted decode with an empty array.
struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let createdAt: Date
    let kind: CaptureKind
    var pixelWidth: Int
    var pixelHeight: Int
    /// When the image was last replaced from the editor, if ever.
    var editedAt: Date?
    /// Editable annotations layered over the base image, oldest first.
    var annotations: [Annotation]

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt
        case kind
        case pixelWidth
        case pixelHeight
        case editedAt
        case annotations
    }

    init(
        id: UUID,
        createdAt: Date,
        kind: CaptureKind,
        pixelWidth: Int,
        pixelHeight: Int,
        editedAt: Date?,
        annotations: [Annotation] = []
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.editedAt = editedAt
        self.annotations = annotations
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        kind = try container.decode(CaptureKind.self, forKey: .kind)
        pixelWidth = try container.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decode(Int.self, forKey: .pixelHeight)
        editedAt = try container.decodeIfPresent(Date.self, forKey: .editedAt)
        annotations = try container.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(kind, forKey: .kind)
        try container.encode(pixelWidth, forKey: .pixelWidth)
        try container.encode(pixelHeight, forKey: .pixelHeight)
        try container.encodeIfPresent(editedAt, forKey: .editedAt)
        try container.encode(annotations, forKey: .annotations)
    }
}
