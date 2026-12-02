import Foundation

/// Renders capture filenames from the settings template and keeps them safe for
/// the filesystem (spec §6).
enum FilenameTemplate {
    /// The `{kind}` substitution for each capture kind.
    static func kindName(for kind: CaptureKind) -> String {
        switch kind {
        case .screen: return "Screen"
        case .area: return "Area"
        case .window: return "Window"
        }
    }

    /// Substitutes `{yyyy} {MM} {dd} {HH} {mm} {ss} {kind}` in `template`.
    /// Unknown tokens stay literal and the result is a base name: no extension
    /// is added.
    static func render(
        template: String,
        kind: CaptureKind,
        date: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.calendar = Calendar(identifier: .gregorian)

        var rendered = template
        let dateTokens = [
            ("{yyyy}", "yyyy"),
            ("{MM}", "MM"),
            ("{dd}", "dd"),
            ("{HH}", "HH"),
            ("{mm}", "mm"),
            ("{ss}", "ss"),
        ]
        for (token, format) in dateTokens {
            formatter.dateFormat = format
            rendered = rendered.replacingOccurrences(
                of: token,
                with: formatter.string(from: date)
            )
        }
        return rendered.replacingOccurrences(of: "{kind}", with: kindName(for: kind))
    }

    /// Makes a rendered name safe to use as a file name. Path separators become
    /// dashes, surrounding whitespace is trimmed, a trailing `.png` is dropped
    /// (the writer adds the extension) and an empty name falls back to
    /// `Screenshot`.
    static func sanitize(_ name: String) -> String {
        var sanitized = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if sanitized.lowercased().hasSuffix(".png") {
            sanitized.removeLast(4)
            sanitized = sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return sanitized.isEmpty ? "Screenshot" : sanitized
    }

    /// The filename the writer prefers: the sanitized render plus `.png`.
    static func preview(template: String, kind: CaptureKind, date: Date = Date()) -> String {
        sanitize(render(template: template, kind: kind, date: date)) + ".png"
    }

    /// The first free nth `.png` URL for `preferredName` in `directory`:
    /// `<name>.png`, then `<name> 2.png`, `<name> 3.png` and so on.
    ///
    /// `preferredName` is a base name without an extension; `fileExists` is
    /// injectable so the collision rule can be tested without touching disk.
    static func uniqueURL(
        in directory: URL,
        preferredName: String,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> URL {
        let first = directory.appendingPathComponent("\(preferredName).png")
        guard fileExists(first) else { return first }

        var suffix = 2
        while true {
            let candidate = directory.appendingPathComponent("\(preferredName) \(suffix).png")
            if !fileExists(candidate) {
                return candidate
            }
            suffix += 1
        }
    }
}
