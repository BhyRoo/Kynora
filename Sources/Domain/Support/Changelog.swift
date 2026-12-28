import Foundation

/// The releases written down in `CHANGELOG.md` ("Keep a Changelog" headings).
public struct Changelog: Hashable, Sendable {
    public struct Section: Hashable, Sendable, Identifiable {
        /// Added, Changed or Fixed.
        public var title: String
        public var items: [String]
        public var id: String { title }
    }

    public struct Release: Hashable, Sendable, Identifiable {
        public var version: String
        public var date: String?
        public var sections: [Section]
        public var id: String { version }
    }

    /// Newest first, as written. "Unreleased" is left out.
    public var releases: [Release] = []

    public init(markdown: String) {
        var isSkipping = true
        for line in markdown.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("## ") {
                let parts = line.dropFirst(3).split(separator: " - ", maxSplits: 1)
                let version = parts.first?.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) ?? ""
                isSkipping = version.isEmpty || version == "Unreleased"
                if !isSkipping {
                    releases.append(Release(version: version, date: parts.dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) }, sections: []))
                }
            } else if isSkipping {
                continue
            } else if line.hasPrefix("### ") {
                releases[releases.count - 1].sections.append(Section(title: String(line.dropFirst(4)), items: []))
            } else if let section = releases.last?.sections.indices.last {
                let text = line.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("- ") {
                    releases[releases.count - 1].sections[section].items.append(String(text.dropFirst(2)))
                } else if let item = releases.last?.sections[section].items.indices.last {
                    // A wrapped line.
                    releases[releases.count - 1].sections[section].items[item] += " " + text
                }
            }
        }
    }
}
