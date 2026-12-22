import SwiftUI
import UIKit

/// The emoticons a post carries as image_emoticonN. Tieba keeps the pictures at one address, so
/// each is fetched once, scaled to the size of a line of text, and kept.
final class EmoticonStore: ObservableObject {
    static let shared = EmoticonStore()

    private var images: [String: UIImage] = [:]
    private var failed: Set<String> = []
    private var loading: Set<String> = []

    private init() {}

    static func url(for id: String) -> URL? {
        // The certificate on this host does not match its name, so https fails and http is what works.
        URL(string: "http://static.tieba.baidu.com/tb/editor/images/client/" + id + ".png")
    }

    /// The picture for an emoticon, or nil while it is still on its way; asking starts the load.
    /// The classic set ships in the asset catalog, so it is there on first render — no
    /// network, no wait, no missed update. Anything not bundled still falls back to the
    /// server's copy.
    func image(_ id: String) -> UIImage? {
        if let image = images[id] { return image }
        if failed.contains(id) { return nil }
        if let bundled = UIImage(named: id) {
            let scaled = Self.scaled(bundled)
            images[id] = scaled
            return scaled
        }
        load(id)
        return nil
    }

    private func load(_ id: String) {
        guard !loading.contains(id), let url = Self.url(for: id) else { return }

        if let cached = RemoteImageCache.shared.image(for: url) {
            images[id] = Self.scaled(cached)
            return
        }

        loading.insert(id)
        Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let decoded = UIImage(data: data) else {
                    throw URLError(.cannotDecodeContentData)
                }
                RemoteImageCache.shared.store(decoded, for: url)
                await MainActor.run {
                    self?.images[id] = Self.scaled(decoded)
                    self?.loading.remove(id)
                    self?.objectWillChange.send()
                }
            } catch {
                await MainActor.run {
                    self?.failed.insert(id)
                    self?.loading.remove(id)
                }
            }
        }
    }

    /// Scales a picture down to the height of a line of text, so it sits inline instead of
    /// stretching the row.
    private static func scaled(_ image: UIImage) -> UIImage {
        let height: CGFloat = 17
        guard image.size.height > 0 else { return image }
        let ratio = height / image.size.height
        let size = CGSize(width: max(image.size.width * ratio, 1), height: height)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = UIScreen.main.scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Applies text selection only when asked: `.enabled` and `.disabled` are
/// different types, so a ternary over them does not compile — branch instead.
private struct TextSelection: ViewModifier {
    let selectable: Bool
    func body(content: Content) -> some View {
        if selectable {
            content.textSelection(.enabled)
        } else {
            content.textSelection(.disabled)
        }
    }
}

/// What a post says, with the emoticons drawn inline: text runs as text, image_emoticonN as the
/// picture it names. A picture the run holds contributes nothing here — the caller shows
/// the post's pictures as images of their own, so the text must not also say [图片].
struct EmoticonText: View {
    let contents: [RichContent]
    var font: Font = .callout
    /// Whether the text can be selected: on for the detail page, off in list
    /// rows, where a selectable text would fight the row's tap.
    var selectable: Bool = true

    @ObservedObject private var store = EmoticonStore.shared

    var body: some View {
        composed
            .font(font)
            .modifier(TextSelection(selectable: selectable))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var composed: Text {
        var out = Text("")
        for content in Self.wordsAround(contents) {
            // A link run opens from its own words only.
            if content.type == 1, !content.link.isEmpty,
               let url = URL(string: realAddress(content.link)),
               url.scheme == "http" || url.scheme == "https" {
                var attributed = AttributedString(content.text.bidiIsolated)
                attributed.link = url
                attributed.underlineStyle = .single
                out = out + Text(attributed).foregroundColor(OolongTheme.accentText)
                continue
            }
            for segment in Self.segments(of: content) {
                switch segment {
                case .text(let text):
                    // A run holding direction controls is isolated, so it cannot turn
                    // the runs after it around; upstream wraps each span the same way.
                    out = out + Text(text.bidiIsolated)
                case .emoticon(let id):
                    if let image = store.image(id) {
                        out = out + Text(Image(uiImage: image)).baselineOffset(-2)
                    }
                }
            }
        }
        return out
    }

    /// Whitespace around a picture run is folded away: the picture is shown
    /// below the text, so the blank lines it sat between must not stay.
    static func wordsAround(_ contents: [RichContent]) -> [RichContent] {
        var out: [RichContent] = []
        var trimLeading = false
        for content in contents {
            if content.isImage && content.type != 2 {
                if var last = out.last, !last.text.isEmpty {
                    let trimmed = String(last.text.reversed().drop(while: { $0.isWhitespace }).reversed())
                    last = RichContent(type: last.type, text: trimmed, link: last.link, src: last.src, bigSrc: last.bigSrc, width: last.width, height: last.height, cdnSrc: last.cdnSrc, bigCdnSrc: last.bigCdnSrc, originSrc: last.originSrc, isLongPic: last.isLongPic)
                    out[out.count - 1] = last
                }
                trimLeading = true
                out.append(content)
                continue
            }
            if trimLeading, !content.text.isEmpty {
                let trimmed = String(content.text.drop(while: { $0.isWhitespace }))
                out.append(RichContent(type: content.type, text: trimmed, link: content.link, src: content.src, bigSrc: content.bigSrc, width: content.width, height: content.height, cdnSrc: content.cdnSrc, bigCdnSrc: content.bigCdnSrc, originSrc: content.originSrc, isLongPic: content.isLongPic))
                trimLeading = false
                continue
            }
            trimLeading = false
            out.append(content)
        }
        return out
    }

    enum Segment: Equatable {
        case text(String)
        case emoticon(String)
    }

    /// Splits one run into text and the emoticons it names. A picture is skipped: the
    /// caller renders the post's pictures as images below, so emitting "[图片]" here
    /// would print the placeholder above the picture itself. A type-2 run is an
    /// emoticon, never a picture (upstream maps type 2 to an emoticon span), so it
    /// is not skipped even if the server attached a picture URL to it — skipping
    /// it would drop the emoji entirely.
    static func segments(of content: RichContent) -> [Segment] {
        if content.isImage && content.type != 2 { return [] }

        let raw = content.text
        guard raw.contains("image_emoticon") else { return [.text(raw)] }

        var out: [Segment] = []
        var rest = Substring(raw)
        let mark = "image_emoticon"

        while let range = rest.range(of: mark) {
            let head = rest[rest.startIndex..<range.lowerBound]
            if !head.isEmpty { out.append(.text(String(head))) }

            var tail = rest[range.lowerBound...].dropFirst(mark.count)
            var digits = ""
            while let character = tail.first, character.isNumber {
                digits.append(character)
                tail = tail.dropFirst()
            }
            // A bare image_emoticon is the first one, as upstream normalizes it.
            out.append(.emoticon(digits.isEmpty ? "image_emoticon1" : mark + digits))
            rest = tail
        }

        if !rest.isEmpty { out.append(.text(String(rest))) }
        return out.isEmpty ? [.text(raw)] : out
    }
}
