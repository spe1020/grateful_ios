import SwiftUI

/// The third-party license notices (Seth, 4073caa9). The text is the
/// repository's own `THIRD_PARTY_NOTICES.md`, which the app target copies
/// into the bundle, so the file and this screen can't differ. Change the
/// notices there, never here.
enum Acknowledgements {
    static let title = "Acknowledgements"

    static func text(in bundle: Bundle = .main) -> String? {
        bundle.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// The parts of Markdown the notices file uses.
    enum Block: Equatable {
        case heading(String)
        case paragraph(String)
        case bullet(String, nested: Bool)
        /// One paragraph of a fenced license text, exactly as written.
        case license(String)
    }

    /// Splits the file into short blocks. A whole license as one `Text`
    /// would be too tall to draw at the largest text sizes, and one long
    /// stop for VoiceOver.
    static func blocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var license: [Substring] = []
        var inLicense = false

        func endLicenseParagraph() {
            if !license.isEmpty { blocks.append(.license(license.joined(separator: "\n"))) }
            license = []
        }

        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                endLicenseParagraph()
                inLicense.toggle()
            } else if inLicense {
                if trimmed.isEmpty { endLicenseParagraph() } else { license.append(line) }
            } else if trimmed.isEmpty || trimmed.hasPrefix("|---") {
                continue
            } else if trimmed.hasPrefix("#") {
                blocks.append(.heading(trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if trimmed.hasPrefix("- ") {
                blocks.append(.bullet(String(trimmed.dropFirst(2)), nested: line.hasPrefix(" ")))
            } else if trimmed.hasPrefix("|") {
                let cells = trimmed.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                blocks.append(.paragraph(cells.joined(separator: " · ")))
            } else {
                blocks.append(.paragraph(trimmed))
            }
        }
        endLicenseParagraph()
        return blocks
    }

    /// Bold, code and web links. A link to another file in the repository
    /// has nothing to open in the app, so it stays as plain words.
    static func inline(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var text = try? AttributedString(markdown: markdown, options: options) else {
            return AttributedString(markdown)
        }
        for run in text.runs {
            guard let link = run.link else { continue }
            if link.scheme == nil {
                text[run.range].link = nil
            } else {
                text[run.range].underlineStyle = .single
            }
        }
        return text
    }
}

struct AcknowledgementsView: View {
    private let blocks = Acknowledgements.blocks(Acknowledgements.text() ?? "")

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: GDSpacing.medium) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    view(for: block)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(GDSpacing.medium)
            .padding(.bottom, GDSpacing.tabBarClearance)
        }
        // Links: the plain accent is too light for text in light mode,
        // and this one matches the text there, hence the underline.
        .tint(GDColor.accentText)
        .background(GDColor.background.ignoresSafeArea())
        .navigationTitle(Acknowledgements.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("acknowledgements.page")
    }

    @ViewBuilder
    private func view(for block: Acknowledgements.Block) -> some View {
        switch block {
        case .heading(let title):
            Text(title)
                .font(.headline)
                .foregroundStyle(GDColor.foreground)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            body(Text(Acknowledgements.inline(text)))
        case .bullet(let text, let nested):
            HStack(alignment: .firstTextBaseline, spacing: GDSpacing.small) {
                body(Text("•")).accessibilityHidden(true)
                body(Text(Acknowledgements.inline(text)))
            }
            .padding(.leading, nested ? GDSpacing.medium : 0)
        case .license(let text):
            body(Text(verbatim: text))
        }
    }

    private func body(_ text: Text) -> some View {
        text
            .font(GDFont.body)
            .foregroundStyle(GDColor.foreground)
            .fixedSize(horizontal: false, vertical: true)
    }
}
