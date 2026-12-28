import SwiftUI
import Domain

/// Which Kynora this is, and what changed in it.
struct AboutSection: View {
    @ViewState private var isShowingNews = false

    var body: some View {
        Section("About") {
            LabeledContent("Version") {
                HStack(spacing: 10) {
                    Text(verbatim: Self.version)
                    if let changelog = Self.changelog {
                        Button("What’s New…") { isShowingNews = true }
                            .sheet(isPresented: $isShowingNews) { WhatsNewView(changelog: changelog) }
                    }
                }
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return String(localized: "Development") }
        return (info?["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
    }

    /// Packaged by `Scripts/package.sh`; missing when run from source.
    private static let changelog: Changelog? = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map(Changelog.init(markdown:))
}

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    var changelog: Changelog

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What’s New in Kynora").font(.title2.weight(.semibold)).padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(changelog.releases) { release in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(verbatim: release.version).font(.title3.weight(.semibold))
                                if let date = release.date { Text(verbatim: date).font(.caption).foregroundStyle(.secondary) }
                            }
                            ForEach(release.sections) { section in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: section.title).font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
                                    ForEach(section.items, id: \.self) { item in
                                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                                            Text(verbatim: "•").foregroundStyle(.secondary)
                                            Text(Self.styled(item)).fixedSize(horizontal: false, vertical: true)
                                        }
                                        .font(.callout)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 520, height: 520)
    }

    private static func styled(_ item: String) -> AttributedString {
        (try? AttributedString(markdown: item)) ?? AttributedString(item)
    }
}
