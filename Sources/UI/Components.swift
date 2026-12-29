import SwiftUI

/// A round avatar with a fallback initial, used by every list. `ring` draws the hairline
/// ring every avatar in the app carries, so call sites stop adding their own.
/// `roundedRect` draws it as a rounded square instead, the way forum avatars look
/// in the home recent grid upstream.
struct AvatarView: View {
    @ObservedObject private var settings = SettingsStore.shared
    let url: URL?
    let name: String
    var size: CGFloat = 36
    var ring: Bool = false
    var roundedRect: Bool = false

    var body: some View {
        Group {
            if url != nil {
                PhotoImage(url: url)
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(roundedRect ? AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) : AnyShape(Circle()))
        .overlay {
            if ring {
                (roundedRect ? AnyShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) : AnyShape(Circle()))
                    .stroke(OolongTheme.separator.opacity(0.6), lineWidth: 0.5)
            }
        }
    }

    private var fallback: some View {
        ZStack {
            OolongTheme.card
            Text(name.first.map(String.init) ?? "吧")
                .font(.system(size: max(11, size * 0.45), weight: .semibold))
                .foregroundStyle(OolongTheme.secondaryText)
        }
    }
}

/// A picture inside a post or a thread preview, laid out in the list. Tapping it opens the
/// viewer at that picture, over the whole set it belongs to.
/// `fullWidth` lays it out the way upstream lays out a post picture: a wide picture spans
/// the row at its natural ratio (no taller than 220pt); a tall picture is capped at 220pt
/// wide and a 4:3 height. Otherwise the old 220pt cap applies.
struct ContentImageView: View {
    let content: RichContent
    /// Every picture of the post, so the viewer can swipe between them.
    var siblings: [RichContent] = []
    var maxWidth: CGFloat = 220
    var fullWidth: Bool = false
    var onOpen: ((Int) -> Void)?

    private var index: Int {
        siblings.firstIndex(of: content) ?? 0
    }

    /// The picture's own ratio when the server sent dimensions, so a wide picture
    /// keeps its shape instead of being squeezed into a square.
    private var aspectRatio: CGFloat? {
        guard content.width > 0, content.height > 0 else { return nil }
        return CGFloat(content.width) / CGFloat(content.height)
    }

    private var isTall: Bool {
        guard content.width > 0, content.height > 0 else { return false }
        return content.height > content.width
    }

    var body: some View {
        if let url = content.imageURL {
            Button {
                if let onOpen {
                    onOpen(index)
                }
            } label: {
                PhotoImage(url: url)
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .frame(
                        maxWidth: fullWidth ? (isTall ? 220 : .infinity) : maxWidth,
                        maxHeight: fullWidth ? (isTall ? 293 : 220) : 200
                    )
                    .clipShape(RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        if content.width > 0, content.height > 0,
                           Double(content.height) / Double(content.width) > 2.5 {
                            Text("长图")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                                .padding(6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .contextMenu {
                if let onOpen {
                    Button { onOpen(index) } label: {
                        Label("打开", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                if let full = content.fullImageURL {
                    ShareLink(item: full) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
            } preview: {
                PhotoImage(url: url, contentMode: .fit)
                    .frame(maxWidth: 320, maxHeight: 520)
            }
        }
    }
}

/// A forum's name as a chip, used where a thread shows where it comes from.
/// Neutral now, the way upstream has it: inset background, primary text, 12pt bold.
struct ForumChip: View {
    @ObservedObject private var settings = SettingsStore.shared
    let name: String

    var body: some View {
        Text(name)
            .font(.system(size: 12, weight: .bold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(OolongTheme.inset, in: Capsule())
            .foregroundStyle(Color.primary)
    }
}

/// An unread count as a pill; nothing when there is nothing unread. Red with
/// white text, the way Nagram draws its tab badges — the accent is for actions,
/// not for counts.
struct CountPill: View {
    let count: Int
    var body: some View { CountBadge(count: count) }
}

/// A thread's preview pictures: one wide picture on its own, several as a square grid,
/// with the total count on the last cell. Upstream: 4pt gaps, 8pt corners, and the badge
/// shows the total number of pictures with a photo icon, not just the hidden remainder.
struct PreviewImageGrid: View {
    let images: [RichContent]
    var onOpen: ((Int) -> Void)?

    /// Whether a preview picture is long: the server's own flag, or its
    /// decoded proportions. Long pictures keep the square crop in the grid;
    /// anything else scales proportionally (see the cell below).
    private func isLong(_ content: RichContent) -> Bool {
        if content.isLongPic { return true }
        guard content.width > 0, content.height > 0 else { return false }
        return Double(content.height) / Double(content.width) > 2.5
    }

    var body: some View {
        if images.count == 1, let first = images.first {
            ContentImageView(content: first, siblings: images, fullWidth: true, onOpen: onOpen)
                .padding(.top, 2)
        } else if images.count > 1 {
            let shown = Array(images.prefix(3))
            // An HStack, not a LazyVGrid: the grid's flexible columns size
            // from the content's ideal size, and a picture's natural size can
            // inflate a cell past its column so it overlaps its neighbour.
            // Upstream is a Row of equal weights; the HStack hands each cell
            // an equal share, and aspectRatio(1) keeps the cell square. The
            // picture inside is not forced into that square: a non-long one
            // scales proportionally, whole and undistorted, and only a long
            // one keeps the square crop (scaled to fit, it would be a thin
            // unreadable strip).
            HStack(spacing: 4) {
                ForEach(shown.indices, id: \.self) { index in
                    // A Button, not a bare tap area: the cell sits inside the row's
                    // NavigationLink, and only a Button swallows the tap — onTapGesture
                    // lets the link fire too, so the tap both opened the viewer and
                    // pushed the thread and the viewer never came up right. The label
                    // is exactly this square (the frame below pins it), so the hit area
                    // stays inside the picture and taps on the title above it still
                    // fall through to the link and open the thread.
                    Button {
                        onOpen?(index)
                    } label: {
                        ZStack {
                            PhotoImage(url: shown[index].imageURL, contentMode: isLong(shown[index]) ? .fill : .fit)
                                .aspectRatio(1, contentMode: isLong(shown[index]) ? .fill : .fit)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                            if index == 2, images.count > 3 {
                                Color.black.opacity(0.45)
                                HStack(spacing: 3) {
                                    Image(systemName: "photo")
                                        .font(.caption2.weight(.semibold))
                                    Text("\(images.count)")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 2)
        }
    }
}

/// A neutral tag, such as 置顶 or 精品.
struct TagBadge: View {
    let text: String
    var tint: Color = OolongTheme.emphasis

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .foregroundStyle(tint)
            .contentTransition(.opacity)
            .animation(OolongMotion.snap, value: text)
    }
}

/// The one place a load error shows up, with a retry: a soft red card, not a red slab.
struct ErrorBanner: View {
    let message: String
    var retry: (() -> Void)?
    /// Opens signing in, when the page has one to offer: without an account
    /// (or with a login that ran out) reloading can't help, signing in does,
    /// and the page loads again once back.
    var onLogin: (() -> Void)?

    private var needsLogin: Bool {
        message.contains("未登录") || message.contains("还没有登录") || message.contains("先登录") || message.contains("登录已过期")
    }
    private var offline: Bool { message.contains("无法连接网络") || message.contains("网络") }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
            Text(message).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            if needsLogin, let onLogin {
                Button("登录", action: onLogin).font(.footnote.weight(.semibold))
            } else if let retry, !needsLogin {
                Button("重新加载", action: retry).font(.footnote.weight(.semibold))
            }
        }
        .foregroundStyle(OolongTheme.errorText)
        .padding(10)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, OolongTheme.padding)
        .retryOnReconnect(enabled: offline && retry != nil) { retry?() }
    }
}

/// A spinner with the app's accent colour.
struct LoadingRow: View {
    @ObservedObject private var settings = SettingsStore.shared
    var body: some View {
        HStack {
            Spacer()
            ProgressView().tint(OolongTheme.accent)
            Spacer()
        }
        .padding(.vertical, 16)
    }
}

/// A quiet note for a list that has nothing to show yet.
struct EmptyHint: View {
    @ObservedObject private var settings = SettingsStore.shared
    let title: String
    var systemImage: String = "tray"
    var detail: String?
    /// What helps from here (sign in, go look around), when there is one.
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            // Neutral, not accent: the accent is spent on interactive elements and
            // status, and an empty-state icon is decoration. One signature element
            // is enough; this one stays quiet.
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(OolongTheme.secondaryText)
                .frame(width: 64, height: 64)
                .background(OolongTheme.card, in: Circle())
            Text(title)
                .font(.subheadline)
                .foregroundStyle(OolongTheme.secondaryText)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText.opacity(0.8))
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(OolongTheme.accentText)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

/// An icon in a tinted rounded square, the way iOS settings rows mark each entry.
/// One colour keeps the app on-brand; the tile, not a bare glyph, is what makes a
/// menu row read as designed.
struct MenuIcon: View {
    let systemName: String
    var tint: Color = OolongTheme.accentText

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: OolongTheme.iconTile, height: OolongTheme.iconTile)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// One count with its icon — replies, likes, views — the same everywhere a row shows
/// numbers, so the lists stop drifting apart in size and spacing.
struct StatLabel: View {
    let systemName: String
    let text: String

    var body: some View {
        Label(text, systemImage: systemName)
            .font(.caption2)
            .foregroundStyle(OolongTheme.secondaryText)
    }
}

/// The one "load more" every list ends with: a full-width soft button instead of bare
/// text, so the end of a list looks finished and is easy to hit.
struct LoadMoreButton: View {
    @ObservedObject private var settings = SettingsStore.shared
    var label: String = "加载更多"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.footnote.weight(.medium))
                .foregroundStyle(OolongTheme.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(OolongTheme.inset, in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// The list's end state, the way upstream draws it: a 56pt row that is a spinner while
/// loading, an error with a retry when the page failed, and a quiet "没有更多了" when
/// the list is done. Replaces the manual load-more button on the feed, forum and
/// thread lists; loading more is automatic when the last row appears.
struct LoadMoreFooter: View {
    @ObservedObject private var settings = SettingsStore.shared
    var isLoading: Bool = false
    var errorMessage: String? = nil
    var retry: (() -> Void)? = nil

    var body: some View {
        HStack {
            Spacer()
            if isLoading {
                ProgressView().tint(OolongTheme.accent)
            } else if let errorMessage {
                HStack(spacing: 8) {
                    Text(errorMessage.hasPrefix("无法") ? errorMessage : "无法加载：\(errorMessage)")
                        .font(.caption)
                        .foregroundStyle(OolongTheme.errorText)
                        .lineLimit(1)
                    if let retry {
                        Button("重试", action: retry)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OolongTheme.accentText)
                    }
                }
            } else {
                Text("没有更多了")
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText)
            }
            Spacer()
        }
        .frame(height: 56)
        .retryOnReconnect(enabled: errorMessage != nil && retry != nil) { retry?() }
        .animation(OolongMotion.fadeIn, value: isLoading)
        .animation(OolongMotion.fadeIn, value: errorMessage)
    }
}

/// Upstream's tab row: the tabs sit in one capsule on an inset surface, and the
/// selected tab is an emphasis bubble that slides between them. Used by the explore
/// and message pages (and the forum list's sort tabs).
struct CapsuleTabRow<T: Hashable>: View {
    @ObservedObject private var settings = SettingsStore.shared
    let tabs: [T]
    let label: (T) -> String
    @Binding var selection: T
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                let active = tab == selection
                Button {
                    withAnimation(OolongMotion.glide) { selection = tab }
                } label: {
                    Text(label(tab))
                        .font(.subheadline.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? Color.primary : OolongTheme.secondaryText)
                        .animation(OolongMotion.glide, value: active)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background {
                            if active {
                                Capsule()
                                    .fill(OolongTheme.emphasisSoft)
                                    .matchedGeometryEffect(id: "capsule", in: namespace)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(OolongTheme.inset, in: Capsule())
    }
}


/// A short note that can be ignored, with one way to act on it — upstream's
/// toast with an action (undo a deletion, sign in again, open what a link
/// leads to). It floats over the page instead of stopping it the way a
/// dialog does, and goes away on its own; while VoiceOver is running it
/// stays until the next one, so it can always be re-read.
struct PendingToast: Identifiable {
    let id = UUID()
    let text: String
    var buttonTitle: String?
    var action: (() -> Void)?
    /// Called when the toast goes away without its button being tapped, for
    /// what an undo was holding back (a deleted message's picture file).
    var onExpire: (() -> Void)?
}

private struct ActionToastModifier: ViewModifier {
    @Binding var toast: PendingToast?
    /// How far above the bottom edge it floats: pages with the floating tab
    /// bar under them lift it clear of the bar.
    var bottomPadding: CGFloat = 24
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let toast {
                    HStack(spacing: 12) {
                        Text(toast.text)
                            .font(.footnote.weight(.medium))
                            .lineLimit(2)
                        if let buttonTitle = toast.buttonTitle {
                            Button(buttonTitle) {
                                let action = toast.action
                                self.toast = nil
                                action?()
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(OolongTheme.accentText)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
                    .padding(.horizontal, 16)
                    .padding(.bottom, bottomPadding)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(OolongMotion.settle, value: toast?.id)
            .task(id: toast?.id) {
                guard let current = toast, !voiceOverEnabled else { return }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, toast?.id == current.id else { return }
                toast = nil
                current.onExpire?()
            }
    }
}

extension View {
    /// Shows `toast` floating over this page until it is acted on or five
    /// seconds pass. A caller replacing a toast that holds something back
    /// expires the old one itself before assigning the new one.
    func actionToast(_ toast: Binding<PendingToast?>, bottomPadding: CGFloat = 24) -> some View {
        modifier(ActionToastModifier(toast: toast, bottomPadding: bottomPadding))
    }
}
