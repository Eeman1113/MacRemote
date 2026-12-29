import Foundation

/// File and folder names for files received from a phone. Nothing from the phone is ever used as a path.
public enum FileNames {
    /// Longest saved name in UTF-8 bytes. APFS allows 255; this leaves room for " (999)".
    public static let maxBytes = 200
    /// Extensions longer than this are treated as part of the name.
    static let maxExtensionLength = 16

    /// A safe single path component: no directories, no "..", no leading dot (hidden), no control or
    /// direction-changing characters, no ":" (Finder shows it as "/"), and at most `maxBytes` bytes.
    /// The original extension is kept when there is one.
    public static func sanitize(_ raw: String, fallback: String = "File") -> String {
        let normalized = raw.precomposedStringWithCanonicalMapping
        // Only the last component of anything that looks like a path.
        let last = normalized.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""

        var scalars = String.UnicodeScalarView()
        for scalar in last.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned:
                continue
            default:
                break
            }
            scalars.append(scalar == ":" ? "-" : scalar)
        }
        var name = String(scalars)
        // No hidden files and no "." or ".."; no trailing dots or spaces either.
        while let first = name.first, first == "." || first.isWhitespace { name.removeFirst() }
        while let last = name.last, last == "." || last.isWhitespace { name.removeLast() }
        if name.isEmpty { return fallback }
        return truncate(name)
    }

    /// Splits "photo.jpg" into ("photo", "jpg"). Names without a usable extension return nil.
    public static func split(_ name: String) -> (base: String, ext: String?) {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return (name, nil) }
        let ext = String(name[name.index(after: dot)...])
        let base = String(name[..<dot])
        guard !ext.isEmpty, ext.count <= maxExtensionLength, !ext.contains(" "), !base.isEmpty else { return (name, nil) }
        return (base, ext)
    }

    /// The name to try on the `attempt`th try: "photo.jpg", then "photo (2).jpg", "photo (3).jpg"…
    public static func candidate(_ name: String, attempt: Int) -> String {
        guard attempt > 1 else { return name }
        let (base, ext) = split(name)
        return ext.map { "\(base) (\(attempt)).\($0)" } ?? "\(base) (\(attempt))"
    }

    /// Folder for a batch: "Pixel 9 2026-12-29 at 17.05".
    public static func batchFolderName(peerName: String, date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm"
        return sanitize("\(sanitize(peerName, fallback: "Phone")) \(formatter.string(from: date))", fallback: "Phone")
    }

    private static func truncate(_ name: String) -> String {
        guard name.utf8.count > maxBytes else { return name }
        let (base, ext) = split(name)
        let suffix = ext.map { ".\($0)" } ?? ""
        var trimmed = Substring(base)
        while !trimmed.isEmpty, trimmed.utf8.count + suffix.utf8.count > maxBytes { trimmed.removeLast() }
        while let last = trimmed.last, last == "." || last.isWhitespace { trimmed.removeLast() }
        return (trimmed.isEmpty ? "File" : String(trimmed)) + suffix
    }
}
