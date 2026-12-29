import SwiftUI
import Photos
import UIKit

/// Loads a picture once and keeps it, so a list thumbnail and the viewer that opens from it share
/// one download instead of fetching the same bytes twice.
final class RemoteImageCache: NSObject {
    static let shared = RemoteImageCache()

    private let cache = NSCache<NSURL, UIImage>()

    private override init() {
        // super.init() goes first: the memory-warning observer below uses self, and the
        // compiler only inserts its own super.init() at the end of the initializer.
        super.init()
        // A count limit alone does not bound memory: 200 large pictures is hundreds of
        // megabytes. Cost each picture at 4 bytes a pixel and cap the total, and drop the
        // whole cache when the system says memory is short, before it kills the app.
        cache.countLimit = 200
        cache.totalCostLimit = 150 * 1024 * 1024
        NotificationCenter.default.addObserver(self, selector: #selector(clearOnMemoryWarning), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    @objc private func clearOnMemoryWarning() {
        removeAll()
    }

    func image(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func store(_ image: UIImage, for url: URL) {
        // Pixel dimensions, not points: a retina picture holds scale squared times the memory.
        let width = image.cgImage?.width ?? Int(image.size.width * image.scale)
        let height = image.cgImage?.height ?? Int(image.size.height * image.scale)
        cache.setObject(image, forKey: url as NSURL, cost: max(1, width * height) * 4)
    }

    func removeAll() {
        cache.removeAllObjects()
    }
}

/// Loads one picture off the network into an image, keeping it in the shared cache.
///
/// The class is not main-actor isolated so a view can create it in a property initializer; every
/// published change hops to the main actor instead.
final class RemoteImageLoader: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var failed = false
    /// Why it failed, in the user's words: offline, or just couldn't load.
    @Published private(set) var failureReason: String?

    private var task: Task<Void, Never>?
    private var current: URL?

    /// A stalled download must fail instead of spinning forever: the shared
    /// session waits 60s for more data, so a hung connection holds the
    /// spinner for a minute before the failed mark shows.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// Downloads already in flight, by address: the same avatar in ten rows
    /// is one download shared by ten loaders, not ten downloads. The token
    /// tells a finishing download's entry from a newer one for the same
    /// address, so cleanup never removes somebody else's task.
    private static let inFlightLock = NSLock()
    private static var inFlight: [URL: (token: UUID, task: Task<Data, Error>)] = [:]

    static func downloadData(from url: URL) async throws -> Data {
        let (token, task): (UUID, Task<Data, Error>) = {
            inFlightLock.lock()
            defer { inFlightLock.unlock() }
            if let existing = inFlight[url] { return existing }
            let entry = (token: UUID(), task: Task<Data, Error> {
                try await Self.session.data(from: url).0
            })
            inFlight[url] = entry
            return entry
        }()
        defer {
            inFlightLock.lock()
            if inFlight[url]?.token == token { inFlight[url] = nil }
            inFlightLock.unlock()
        }
        // Awaiting the shared task: cancelling one loader does not cancel
        // the download the others are waiting on.
        return try await task.value
    }

    /// Loads the picture at url, unless it is already the one loading. A failed load can be
    /// asked for again with force, which is how a tap on the failed mark retries.
    func load(_ url: URL?, force: Bool = false) {
        guard let url else { return }
        if current == url && !force { return }
        current = url
        task?.cancel()

        if let cached = RemoteImageCache.shared.image(for: url) {
            image = cached
            failed = false
            failureReason = nil
            return
        }

        image = nil
        failed = false
        failureReason = nil
        task = Task { [weak self] in
            // A picture a saved thread holds comes from disk, not the network,
            // so a saved thread reads offline.
            if let local = OfflineStore.shared.localImageURL(for: url),
               let data = try? Data(contentsOf: local),
               let decoded = UIImage(data: data) {
                if Task.isCancelled { return }
                RemoteImageCache.shared.store(decoded, for: url)
                await MainActor.run { self?.image = decoded }
                return
            }
            // A picture this app already downloaded on an earlier launch: no network needed.
            // The read happens here, off the main thread, so a big picture never stalls a list.
            if let stored = ImageDiskCache.shared.data(for: url),
               let decoded = UIImage(data: stored) {
                if Task.isCancelled { return }
                RemoteImageCache.shared.store(decoded, for: url)
                await MainActor.run { self?.image = decoded }
                return
            }
            do {
                let data = try await Self.downloadData(from: url)
                if Task.isCancelled { return }
                guard let decoded = UIImage(data: data) else {
                    await MainActor.run { self?.failed = true; self?.failureReason = "无法加载图片" }
                    return
                }
                ImageDiskCache.shared.store(data, for: url)
                RemoteImageCache.shared.store(decoded, for: url)
                await MainActor.run { self?.image = decoded }
            } catch {
                if !Task.isCancelled {
                    await MainActor.run {
                        self?.failed = true
                        self?.failureReason = error.isNetworkError ? "无法连接网络" : "无法加载图片"
                    }
                }
            }
        }
    }
}

/// One picture off the network, with a placeholder while it comes and a mark when it doesn't.
struct PhotoImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    /// Reports the picture once it has loaded, so the viewer can tell a long
    /// picture from its real proportions (the protocol often carries no size).
    var onLoaded: ((UIImage) -> Void)? = nil
    var onFailed: (() -> Void)? = nil

    @StateObject private var loader = RemoteImageLoader()
    @Environment(\.colorScheme) private var colorScheme
    @State private var asked = false
    @ObservedObject private var network = NetworkMonitor.shared

    /// A picture waits for a tap when the setting says never to fetch on its own (始终无图),
    /// or asks for a tap on cellular because 智能无图 is chosen. 智能省流量 and 始终高质量
    /// both load on their own: the copy choice between them (small vs best) lives in the
    /// list thumbnails, which this viewer does not control.
    private var waitsForTap: Bool {
        guard !asked else { return false }
        switch SettingsStore.shared.imageLoadType {
        case 3: return true
        case 1: return !network.isOnWiFi
        default: return false
        }
    }

    /// Dark mode dims pictures unless the setting turns that off, which keeps a bright screenshot
    /// from glare in a dark room.
    private var dimming: Double {
        guard colorScheme == .dark, SettingsStore.shared.imageDarkenWhenNightMode else { return 0 }
        return 0.18
    }

    var body: some View {
        ZStack {
            if let image = loader.image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if loader.failed || url == nil {
                Color(uiColor: .tertiarySystemFill)
                    .overlay(
                        VStack(spacing: 6) {
                            Image(systemName: "photo")
                                .font(.title3)
                            if let reason = loader.failureReason {
                                Text(reason).font(.caption2)
                                Text("点按重试").font(.caption2.weight(.semibold))
                            }
                        }
                        .foregroundStyle(OolongTheme.secondaryText)
                        .padding(8)
                    )
                    .onTapGesture { loader.load(url, force: true) }
            } else if waitsForTap {
                Color(uiColor: .tertiarySystemFill)
                    .overlay(
                        Image(systemName: "photo.badge.arrow.down")
                            .font(.title3)
                            .foregroundStyle(OolongTheme.secondaryText)
                    )
                    .onTapGesture { asked = true }
            } else {
                Color(uiColor: .tertiarySystemFill)
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .overlay(Color.black.opacity(dimming).allowsHitTesting(false))
        .animation(OolongMotion.fadeIn, value: loader.image != nil)
        .task(id: url) {
            // A new address in the same row is a new picture: the tap that released the last one
            // must not release this one too.
            asked = false
            guard !waitsForTap else { return }
            loader.load(url)
        }
        .onChange(of: asked) { value in
            if value { loader.load(url) }
        }
        .onChange(of: loader.image != nil) { loaded in
            if loaded, let image = loader.image { onLoaded?(image) }
        }
        .onChange(of: loader.failed) { failed in
            if failed { onFailed?() }
        }
        // A picture that failed for want of a connection loads by itself
        // once it is back (upstream RetryOnReconnect for pictures/avatars).
        .retryOnReconnect(enabled: loader.failed) { loader.load(url, force: true) }
    }
}

/// One request to open the picture viewer: the pictures and where to start. The request
/// travels with the presentation itself (fullScreenCover(item:)), so the viewer can never
/// open with stale pictures: the old isPresented plus separate images/index state opened
/// an empty viewer on the very first tap, because the cover read the pictures before the
/// tap's update had landed, and only later taps showed them.
struct ViewerRequest: Identifiable {
    let id = UUID()
    let images: [RichContent]
    let startIndex: Int
    /// When non-zero and `loadReplies` is on, the viewer keeps fetching the thread's
    /// pages while it is open and appends the replies' pictures after the ones it
    /// started with, so swiping never runs out of pictures while later pages still
    /// have them. When `loadSubReplies` is on, the sub-replies' pictures join too.
    /// Plain ids and flags — not closures — so the rows that build this request stay
    /// cheap for the compiler to type-check.
    let threadId: Int64
    let forumId: Int64
    let loadReplies: Bool
    let loadSubReplies: Bool

    /// Explicit initializer: the memberwise one is not relied on, so every call site
    /// resolves to exactly this signature.
    init(images: [RichContent], startIndex: Int, threadId: Int64 = 0, forumId: Int64 = 0, loadReplies: Bool = false, loadSubReplies: Bool = false) {
        self.images = images
        self.startIndex = startIndex
        self.threadId = threadId
        self.forumId = forumId
        self.loadReplies = loadReplies
        self.loadSubReplies = loadSubReplies
    }
}

/// Full-screen pictures: pinch and double-tap to zoom, swipe left or right to switch pictures,
/// long pictures scroll as a whole, and the current one saves to the photo library.
/// Close with the × button, or drag the picture down: the whole viewer follows the
/// finger and slides off the bottom — the reverse of the slide-up that opened it,
/// no shrink and no fade — and lets go past 96 pt (or flung down fast) to close.
///
/// The pager is a hand-rolled horizontal strip, not TabView(.page): the TabView's pages
/// stayed black on the first presentation (the viewer opened empty and only later opens
/// showed pictures), so paging is now an explicit drag on this view. The strip itself is
/// a plain HStack over a three-page window (the picture showing plus its neighbours),
/// not a LazyHStack: the lazy strip showed the first picture again after a swipe to the
/// next one. While a picture is zoomed the drag pans it instead of paging.
struct PhotoViewer: View {
    /// The pictures the viewer shows; the replies' pictures can be appended once it appears.
    @State private var images: [RichContent]
    /// The thread to fetch replies' pictures from, when `loadReplies` is on.
    let threadId: Int64
    let forumId: Int64
    let loadReplies: Bool
    /// Whether the fetched pages also contribute the sub-replies' pictures.
    let loadSubReplies: Bool
    @State private var index: Int
    @State private var dragX: CGFloat = 0
    @State private var zoomed = false
    /// The current picture's zoom and pan, lifted so the page drag can tell
    /// when a zoomed picture is at its edge and the drag should turn the page.
    @State private var zoomScale: CGFloat = 1
    @State private var zoomBaseOffsetX: CGFloat = 0
    /// How far a drag down has carried the picture toward closing the viewer.
    @State private var dismissOffset: CGSize = .zero
    /// Whether a drag down has committed to closing (clearly downward).
    @State private var dismissActive = false
    /// True once a close has started, so a second release cannot close twice.
    @State private var dismissClosing = false
    /// Whether the drag has already crossed the close threshold, so the
    /// haptic at the threshold plays once per crossing.
    @State private var dismissPastThreshold = false
    /// Whether the long picture showing (if any) is at its top: a drag down
    /// only closes when it is, so scrolling a long picture back up never
    /// closes the viewer.
    @State private var longAtTop = true
    /// The next thread page to fetch replies' pictures from, and whether there are
    /// no more pages (or a fetch is already running).
    @State private var nextReplyPage = 1
    @State private var repliesExhausted = false
    @State private var loadingReplies = false
    /// What the viewer already shows, as every address each picture is known
    /// by, so a fetched page never re-adds one — see imageTokens.
    @State private var knownImageTokens: Set<String>

    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?
    @State private var saving = false
    @State private var currentFailed = false
    @State private var dismissBaseY: CGFloat = 0
    @State private var dragBaseX: CGFloat = 0
    /// What hides the bars over the picture; nil while they show. A tap
    /// toggles them and stays across pictures; zooming in hides them
    /// until the picture is back at fit; reading a tall picture down
    /// hides them until it is read back up.
    @State private var hiddenBy: HiddenBy?
    /// Where the tall picture's scroll last turned round, and its last
    /// position, for the reading hide: measured from the turn, so a
    /// small scroll back up does not bring the bars back at once.
    @State private var readingTurn: CGFloat?
    @State private var readingLast: CGFloat?

    private enum HiddenBy { case tap, zoom, reading }

    init(images: [RichContent], startIndex: Int = 0, threadId: Int64 = 0, forumId: Int64 = 0, loadReplies: Bool = false, loadSubReplies: Bool = false) {
        self.threadId = threadId
        self.forumId = forumId
        self.loadReplies = loadReplies
        self.loadSubReplies = loadSubReplies
        _images = State(initialValue: images)
        _knownImageTokens = State(initialValue: Set(images.flatMap { Self.imageTokens($0) }))
        _index = State(initialValue: min(max(0, startIndex), max(0, images.count - 1)))
    }

    /// Every address one picture is known by, plus each address's file name:
    /// the same picture reaches the viewer through different responses — the
    /// list's media carries src/bigSrc/originSrc while the thread page's
    /// PbContent adds cdnSrc/bigCdnSrc — so the one preferred address cannot
    /// tell two copies apart, and the replies' pictures repeated the post's
    /// pictures once. Two pictures are the same picture when these sets meet.
    private static func imageTokens(_ content: RichContent) -> Set<String> {
        var tokens = Set<String>()
        for raw in [content.bigCdnSrc, content.cdnSrc, content.bigSrc, content.src, content.originSrc] where !raw.isEmpty {
            tokens.insert(raw)
            if let name = URL(string: raw)?.lastPathComponent, !name.isEmpty {
                tokens.insert(name)
            }
        }
        return tokens
    }

    private var current: RichContent? {
        images.indices.contains(index) ? images[index] : nil
    }

    /// Fetches the next page of the thread and appends each reply's own pictures,
    /// skipping any already shown. Sub-replies' pictures join only when the setting
    /// says so. A failed fetch changes nothing, so the next swipe tries again; a page
    /// with no pictures walks on to the next one (at most three pages per call), so
    /// the viewer never stops on a picture-less page while later pages still have
    /// pictures.
    /// A failed fetch changes nothing, so the next swipe tries again; a page with no
    /// pictures walks on to the next one (at most three pages per call), so the viewer
    /// never stops on a picture-less page while later pages still have pictures.
    private func loadMoreReplies() async {
        guard loadReplies, threadId != 0, !loadingReplies, !repliesExhausted else { return }
        loadingReplies = true
        defer { loadingReplies = false }
        var attempts = 0
        while attempts < 3, !repliesExhausted {
            attempts += 1
            guard let page = try? await OolongAPI.shared.threadPage(threadId: threadId, forumId: forumId, page: nextReplyPage) else { return }
            var extra = page.posts.flatMap { $0.images }
            if loadSubReplies {
                extra.append(contentsOf: page.posts.flatMap { $0.subPosts.flatMap { $0.images } })
            }
            var fresh: [RichContent] = []
            var replacements: [(Int, RichContent)] = []
            for content in extra {
                let tokens = Self.imageTokens(content)
                guard !tokens.isEmpty else { continue }
                if tokens.isDisjoint(with: knownImageTokens) {
                    fresh.append(content)
                } else if let i = images.firstIndex(where: { !Self.imageTokens($0).isDisjoint(with: tokens) }) {
                    // The same picture, from the thread page: it carries the
                    // real dimensions and the original copy the list's
                    // abstract lacked, so it replaces the thin copy in place
                    // — same spot, no reordering — and the picture stops
                    // being an unscrollable fit image.
                    replacements.append((i, content))
                }
            }
            if !fresh.isEmpty {
                knownImageTokens.formUnion(fresh.flatMap { Self.imageTokens($0) })
                images.append(contentsOf: fresh)
            }
            for (i, content) in replacements {
                images[i] = content
                knownImageTokens.formUnion(Self.imageTokens(content))
            }
            if page.page.hasMore, !page.posts.isEmpty {
                nextReplyPage += 1
            } else {
                repliesExhausted = true
            }
            if !fresh.isEmpty { break }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            // Drag-to-close is the reverse of the slide-up that opened the viewer:
            // the whole viewer — black, picture and bars — slides down together,
            // full size and opaque, so the page underneath is uncovered from the top.
            ZStack {
                Color.black.ignoresSafeArea()

                Group {
                    if images.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "photo")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(.white.opacity(0.6))
                            Text("没有可查看的图片")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    } else {
                        // Only the current picture and its neighbours are real
                        // views: the LazyHStack plus a manual offset showed the
                        // wrong picture after a swipe (the lazy container kept
                        // the first page's view for the newly visible slot), so
                        // the strip is a plain HStack over a three-page window.
                        // Each page keeps its own image offset as its identity,
                        // so a page that stays in the window keeps its picture.
                        let lo = max(0, index - 1)
                        let hi = min(images.count - 1, index + 1)
                        HStack(spacing: 0) {
                            ForEach(lo...hi, id: \.self) { offset in
                                PhotoPage(
                                    content: images[offset], zoomed: $zoomed, zoomScale: $zoomScale,
                                    zoomBaseOffsetX: $zoomBaseOffsetX, containerSize: proxy.size,
                                    scrollAtTop: $longAtTop, isCurrent: offset == index,
                                    onTap: { toggleChrome() },
                                    onScrollMinY: { minY in readingScrolled(minY) },
                                    onFailed: { if offset == index { currentFailed = true } },
                                    onLoaded: { if offset == index { currentFailed = false } }
                                )
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                            }
                        }
                        .offset(x: -CGFloat(index - lo) * proxy.size.width + dragX)
                        .ignoresSafeArea()
                    }

                    VStack {
                        topBar
                        Spacer()
                        bottomBar
                    }
                    // Controls fade with the distance dragged toward closing.
                    .opacity(chromeVisible ? max(0.0, 1.0 - Double(dismissOffset.height) / 240.0) : 0)
                    .allowsHitTesting(chromeVisible && !dismissActive)
                    .animation(chromeVisible ? OolongMotion.fadeIn : OolongMotion.fadeOut, value: chromeVisible)
                }
            }
            .offset(dismissOffset)
            .simultaneousGesture(pageDrag(width: proxy.size.width))
            .simultaneousGesture(dismissGesture())
            .overlay(alignment: .center) {
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.7), in: Capsule())
                        .transition(.opacity)
                }
            }
            .statusBarHidden()
            .onChange(of: index) { _ in
                // A tap's clear picture stays clear on the next picture;
                // zoom and reading hides belong to the picture left.
                if hiddenBy != .tap { hiddenBy = nil }
                readingTurn = nil
                readingLast = nil
                currentFailed = false
                zoomed = false
                zoomScale = 1
                zoomBaseOffsetX = 0
                withAnimation(OolongMotion.fadeOut) { notice = nil }
                // Near the end of the pictures loaded so far: fetch the next page now,
                // so the swipe after this one still has a picture waiting.
                if index >= images.count - 3 {
                    Task { await loadMoreReplies() }
                }
            }
            .onChange(of: zoomed) { zoomed in
                if zoomed, hiddenBy == nil { hiddenBy = .zoom }
                if !zoomed, hiddenBy == .zoom { hiddenBy = nil }
            }
            .task {
                await loadMoreReplies()
            }
        }
        .ignoresSafeArea()
    }

    private var chromeVisible: Bool { hiddenBy == nil }

    /// A tap on the picture clears what lies over it, or brings it back.
    private func toggleChrome() {
        hiddenBy = hiddenBy == nil ? .tap : nil
    }

    /// Reading a tall picture down hides the bars after 24 pt from where
    /// the scroll last turned; reading back up the same, or reaching the
    /// top, brings them back. Only a reading hide is undone here — a
    /// tap's stays until the next tap.
    private func readingScrolled(_ minY: CGFloat) {
        guard let last = readingLast, var turn = readingTurn else {
            readingLast = minY
            readingTurn = minY
            return
        }
        if minY < last { turn = max(turn, last) } else if minY > last { turn = min(turn, last) }
        readingTurn = turn
        readingLast = minY
        if turn - minY > 24, hiddenBy == nil { hiddenBy = .reading }
        if (minY - turn > 24 || minY > -1), hiddenBy == .reading { hiddenBy = nil }
    }

    /// The swipe between pictures: a horizontal drag follows the finger and, on release,
    /// settles on the next or previous picture (or snaps back). Vertical drags are left
    /// alone, so a long picture still scrolls; while zoomed the drag pans the picture.
    private func pageDrag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard images.count > 1 else { return }
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                // Caught midway through a spring-back: start from where the
                // strip is, not from zero, so it does not jump.
                if abs(value.translation.width) < 12, dragX != 0 { dragBaseX = dragX }
                // While zoomed the drag pans the picture; only the part past
                // its edge carries into the page drag, so pushing against
                // the edge turns the page and nothing else does.
                var effective = value.translation.width
                if zoomed {
                    let maxPan = max(0, (width * zoomScale - width) / 2)
                    let wanted = zoomBaseOffsetX + value.translation.width
                    effective = wanted - min(maxPan, max(-maxPan, wanted))
                }
                let atStart = index == 0 && effective > 0
                let atEnd = index == images.count - 1 && effective < 0
                dragX = (atStart || atEnd) ? effective * 0.4 : dragBaseX + effective
            }
            .onEnded { value in
                guard images.count > 1 else { return }
                var effective = value.translation.width
                var predicted = value.predictedEndTranslation.width
                if zoomed {
                    let maxPan = max(0, (width * zoomScale - width) / 2)
                    let wanted = zoomBaseOffsetX + value.translation.width
                    effective = wanted - min(maxPan, max(-maxPan, wanted))
                    let wantedEnd = zoomBaseOffsetX + predicted
                    predicted = wantedEnd - min(maxPan, max(-maxPan, wantedEnd))
                    // A drag that never reached the edge was a pan, not a page turn.
                    if effective == 0 {
                        withAnimation(OolongMotion.page) { dragX = 0 }
                        return
                    }
                }
                var next = index
                if effective < -80 || predicted < -width * 0.4 {
                    next = min(index + 1, images.count - 1)
                } else if effective > 80 || predicted > width * 0.4 {
                    next = max(index - 1, 0)
                }
                // Swiping left on the last picture is a request for more: the next
                // page of replies may hold pictures this viewer has not loaded yet,
                // and a failed fetch gets its retry here.
                if next == index, index == images.count - 1, effective < -80 {
                    Task { await loadMoreReplies() }
                }
                dragBaseX = 0
                withAnimation(OolongMotion.page) {
                    index = next
                    dragX = 0
                }
            }
    }

    /// Drag down to close: a downward drag carries the whole viewer with the finger
    /// and, let go past 96 pt or flung down fast, slides it off the bottom (the
    /// reverse of the slide-up that opened it); otherwise it springs back.
    /// The pager takes drags more horizontal than vertical, so the split is at 45°:
    /// a diagonal drag used to start neither gesture, which read as the close
    /// randomly not working. Upward drags belong to the long picture's scroll, so
    /// those never start a close; a long picture scrolled down blocks it until it
    /// is back at the top, and zooming cancels it.
    private func dismissGesture() -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                if zoomed || dismissClosing || images.isEmpty {
                    if dismissActive {
                        dismissActive = false
                        withAnimation(OolongMotion.settle) { dismissOffset = .zero }
                    }
                    return
                }
                let t = value.translation
                if dismissActive {
                    dismissOffset = CGSize(width: t.width, height: dismissBaseY + t.height)
                    if t.height > 96, !dismissPastThreshold {
                        dismissPastThreshold = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } else if t.height <= 96 {
                        dismissPastThreshold = false
                    }
                    return
                }
                guard longAtTop else { return }
                guard t.height > 10, abs(t.height) > abs(t.width) else { return }
                // Caught midway through the spring-back: keep the offset it
                // had reached instead of snapping to the finger.
                dismissBaseY = dismissOffset.height
                dismissActive = true
                dismissOffset = CGSize(width: t.width, height: dismissBaseY + t.height)
            }
            .onEnded { value in
                guard dismissActive else { return }
                dismissActive = false
                dismissPastThreshold = false
                let t = CGSize(width: value.translation.width, height: dismissBaseY + value.translation.height)
                dismissBaseY = 0
                // How fast the finger was moving when it let go, from where the drag
                // would have ended: upstream closes on a downward fling over 900 pt/s.
                let velocityY = (value.predictedEndTranslation.height - t.height) * 4
                if t.height > 96 || velocityY > 900 {
                    dismissClosing = true
                    // Close now: the system slide-down is the reverse of the
                    // slide-up that opened it, from where the finger left it.
                    // The old detached Task slept, then dismissed while the
                    // slide spring was still running, which sometimes crashed
                    // the app on drag-close.
                    dismiss()
                } else {
                    withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.9, blendDuration: 0)) {
                        dismissOffset = .zero
                    }
                }
            }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.45), in: Circle())
                    // The circle stays 36 pt, but the hit area is 44 pt.
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("关闭")

            Spacer()

            if images.count > 1 {
                Text("\(index + 1) / \(images.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.45), in: Capsule())
                    .contentTransition(.numericText())
            }

            Spacer()

            if !currentFailed {
            Button {
                Task { await save() }
            } label: {
                Group {
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.45), in: Circle())
                .frame(width: 44, height: 44)
            }
            .disabled(saving)
            .accessibilityLabel("保存到相册")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        HStack(spacing: 18) {
            if let current, current.width > 0, current.height > 0 {
                Text("\(current.width) × \(current.height)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .contentTransition(.opacity)
            }
            Spacer()
            if let current, let link = URL(string: current.link), !current.link.isEmpty {
                ShareLink(item: link) {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("分享这张图片")
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func save() async {
        guard !saving, let url = current?.fullImageURL else { return }
        saving = true
        withAnimation(OolongMotion.fadeIn) { notice = "正在保存…" }
        defer { saving = false }

        do {
            // The bytes as downloaded, not a re-encode of the decoded
            // picture: a GIF stays a GIF, and nothing is recompressed.
            if let data = try? await RemoteImageLoader.downloadData(from: url) {
                try await PhotoSaver.save(data: data)
            } else if let cached = RemoteImageCache.shared.image(for: url) {
                try await PhotoSaver.save(cached)
            } else {
                withAnimation(OolongMotion.fadeIn) { notice = "无法保存：图片还没下载好" }
                return
            }
            withAnimation(OolongMotion.fadeIn) { notice = "已保存到相册" }
        } catch {
            withAnimation(OolongMotion.fadeIn) { notice = "无法保存：\(error.userMessage)" }
        }
    }
}

/// One page of the viewer: a long picture scrolls, anything else zooms.
struct PhotoPage: View {
    let content: RichContent
    @Binding var zoomed: Bool
    @Binding var zoomScale: CGFloat
    @Binding var zoomBaseOffsetX: CGFloat
    /// The viewer's size: a picture is long when, shown across this width, it is
    /// taller than this height — upstream's TallReadMode rule, not a fixed ratio.
    let containerSize: CGSize
    /// Whether the long picture's scroll (when this page is one) is at its top.
    /// Written by the page showing, read by the viewer's drag-to-close.
    @Binding var scrollAtTop: Bool
    /// Whether this page is the one showing: only it reports its scroll, so a
    /// neighbour kept alive by the strip never stands in for it.
    let isCurrent: Bool
    /// A single tap on the picture: the viewer toggles its bars.
    var onTap: (() -> Void)? = nil
    /// The tall picture's scroll top as it moves, showing page only.
    var onScrollMinY: ((CGFloat) -> Void)? = nil
    var onFailed: (() -> Void)? = nil
    var onLoaded: (() -> Void)? = nil
    /// The picture's real size once loaded, in points: the decoded width and
    /// height are often 0, so without this a long picture looks ordinary and
    /// opens whole-scaled instead of from the top.
    @State private var loadedSize: CGSize?
    /// The top of the long picture's scroll content, in the scroll view's own
    /// coordinates: 0 at the top, negative once scrolled down.
    @State private var scrollMinY: CGFloat = 0

    /// A long picture opens filling the width from the top and scrolls
    /// down, the way upstream's viewer does: at least 2.5 times as tall
    /// as wide, and shown whole it would be under two thirds of the
    /// width (or of a phone's 400 pt where the window is wider) — too
    /// narrow to read. A single screenshot shows whole; a few joined
    /// are read down. The server's own long flag no longer overrides
    /// this: it marked pictures the formula shows whole, and upstream
    /// dropped it for the same rule.
    private var isLong: Bool {
        let aspect: CGFloat
        if let size = loadedSize, size.width > 0 {
            aspect = size.height / size.width
        } else if content.width > 0, content.height > 0 {
            aspect = CGFloat(content.height) / CGFloat(content.width)
        } else {
            return false
        }
        guard aspect >= 2.5, containerSize.width > 0, containerSize.height > 0 else { return false }
        let widthAtFit = containerSize.height / aspect
        return widthAtFit < min(containerSize.width, 400) * 2 / 3
    }

    var body: some View {
        Group {
            if isLong {
                // A long picture is taller than the screen: fit it to the width and let it scroll.
                ScrollView(.vertical, showsIndicators: true) {
                    PhotoImage(url: content.fullImageURL, contentMode: .fit, onLoaded: { image in loadedSize = image.size; onLoaded?() }, onFailed: onFailed)
                        .frame(maxWidth: .infinity)
                        .background(
                            GeometryReader { proxy in
                                // Only the page showing reports its scroll: the strip
                                // keeps the neighbours alive too, and their scroll
                                // positions used to overwrite this flag, so a close
                                // randomly did nothing after paging past a long picture.
                                Color.clear.preference(key: ScrollTopKey.self, value: isCurrent ? proxy.frame(in: .named("photoScroll")).minY : nil)
                            }
                        )
                }
                .coordinateSpace(name: "photoScroll")
                .onPreferenceChange(ScrollTopKey.self) { minY in
                    guard isCurrent, let minY else { return }
                    scrollMinY = minY
                    scrollAtTop = minY >= -1
                    onScrollMinY?(minY)
                }
                .onTapGesture { onTap?() }
                .onAppear { if isCurrent { scrollAtTop = scrollMinY >= -1 } }
                .onChange(of: isCurrent) { value in
                    if value { scrollAtTop = scrollMinY >= -1 }
                }
            } else {
                ZoomableImage(url: content.fullImageURL, zoomed: $zoomed, externalScale: $zoomScale, baseOffsetX: $zoomBaseOffsetX, containerSize: containerSize, onLoaded: { image in loadedSize = image.size; onLoaded?() }, onTap: onTap, onFailed: onFailed)
                    .onAppear { if isCurrent { scrollAtTop = true } }
                    .onChange(of: isCurrent) { value in
                        if value { scrollAtTop = true }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The top of the long picture showing, in its scroll view's coordinates:
/// nil when no long picture is showing, so a neighbour's scroll never stands
/// in for the showing picture's (the preference merges every live page).
private struct ScrollTopKey: PreferenceKey {
    static var defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = next }
    }
}

/// A picture that zooms: pinch, and double-tap to go between fit and 2.5×.
struct ZoomableImage: View {
    let url: URL?
    @Binding var zoomed: Bool
    /// The scale and settled pan, reported to the viewer for edge paging.
    @Binding var externalScale: CGFloat
    @Binding var baseOffsetX: CGFloat
    var containerSize: CGSize = .zero
    var onLoaded: ((UIImage) -> Void)? = nil
    /// A single tap, told apart from the double tap that zooms.
    var onTap: (() -> Void)? = nil
    var onFailed: (() -> Void)? = nil

    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        Group {
            if scale > 1.05 {
                page.simultaneousGesture(panGesture)
            } else {
                page
            }
        }
        // A pinch that ends barely zoomed (1.01–1.05×) looks unzoomed but used to
        // keep `zoomed` true, which blocked drag-to-close until the next page.
        .onChange(of: scale) { value in
            zoomed = value > 1.05
            externalScale = value
        }
        .onChange(of: baseOffset) { value in baseOffsetX = value.width }
    }

    /// The picture, zoom and double-tap. The pan drag is NOT attached here: body adds it only
    /// while zoomed, so an unzoomed picture has no drag recogniser competing with the
    /// viewer's page swipe. (The image reloads from the shared cache if the branch swaps,
    /// so zooming in or out shows no flicker.)
    private var page: some View {
        PhotoImage(url: url, contentMode: .fit, onLoaded: onLoaded, onFailed: onFailed)
            .scaleEffect(scale)
            .offset(offset)
            .gesture(
                MagnificationGesture()
                    .onChanged { value in
                        scale = min(4, max(1, baseScale * value))
                    }
                    .onEnded { _ in
                        // Caught or interrupted midway, the picture settles
                        // where it is (or back to fit) instead of hanging.
                        if scale <= 1.05 {
                            withAnimation(OolongMotion.snap) { reset() }
                        } else {
                            withAnimation(OolongMotion.snap) { baseScale = scale }
                        }
                    }
            )
            .gesture(
                TapGesture(count: 2)
                    .onEnded {
                        withAnimation(OolongMotion.snap) {
                            if scale > 1 {
                                reset()
                            } else {
                                scale = 2.5
                                baseScale = 2.5
                            }
                        }
                    }
                    .exclusively(before: TapGesture(count: 1).onEnded { onTap?() })
            )
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                // The pan stops at the picture's edge; pushing past it is
                // the viewer's page drag, not more pan.
                let maxX = max(0, (containerSize.width * scale - containerSize.width) / 2)
                let maxY = max(0, (containerSize.height * scale - containerSize.height) / 2)
                offset = CGSize(
                    width: min(maxX, max(-maxX, baseOffset.width + value.translation.width)),
                    height: min(maxY, max(-maxY, baseOffset.height + value.translation.height))
                )
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func reset() {
        scale = 1
        baseScale = 1
        offset = .zero
        baseOffset = .zero
    }
}

/// Writing a picture into the photo library, asking for the add-only permission first.
enum PhotoSaver {
    enum SaveError: LocalizedError {
        case denied
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .denied: return "没有相册权限，去设置里打开"
            case .failed(let reason): return reason
            }
        }
    }

    static func save(_ image: UIImage) async throws {
        try await performSave {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    /// Saves the picture's bytes as downloaded — no re-encode, so a GIF
    /// stays a GIF — stamped with [creationDate] when given, which is
    /// what orders a batch in the gallery.
    static func save(data: Data, creationDate: Date? = nil) async throws {
        try await performSave {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
            if let creationDate { request.creationDate = creationDate }
        }
    }

    /// Saves every picture at [urls] in this order: each is stamped a
    /// second earlier than the one before, so a gallery showing the
    /// newest first has them in reading order. One that fails to
    /// download is skipped; returns how many were saved. Throws only
    /// when the permission is refused or none could be saved.
    @discardableResult
    static func saveAllPictures(urls: [URL]) async throws -> Int {
        guard !urls.isEmpty else { return 0 }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.denied
        }
        let base = Date()
        var saved = 0
        for (index, url) in urls.enumerated() {
            guard let data = try? await RemoteImageLoader.downloadData(from: url) else { continue }
            do {
                try await save(data: data, creationDate: base.addingTimeInterval(-TimeInterval(index)))
                saved += 1
            } catch let error as SaveError {
                if case .denied = error { throw error }
            } catch {
                continue
            }
        }
        guard saved > 0 else { throw SaveError.failed("图片还没下载好") }
        return saved
    }

    private static func performSave(_ change: @escaping () -> Void) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.denied
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(change) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: SaveError.failed("无法保存：\(error?.userMessage ?? "未知错误")"))
                }
            }
        }
    }
}
