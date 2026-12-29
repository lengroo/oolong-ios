import SwiftUI
import AVKit
import AVFoundation
import Photos

/// A video as a card shows it: the cover with a play mark and the length.
/// Full width for a landscape video; a portrait one takes 60% of the width
/// and no more than 4:3 tall, the way upstream's VideoCover does.
struct VideoCard: View {
    let video: TiebaVideo
    let onOpen: () -> Void
    /// The card's width, measured once the row lays out.
    @State private var width: CGFloat = 0

    /// The card's width: the whole row for landscape, 60% of it for portrait.
    private var cardWidth: CGFloat { video.aspect >= 1 ? width : width * 0.6 }
    /// The card's height: width over aspect, capped at 4:3 tall for portrait.
    private var cardHeight: CGFloat {
        guard width > 0 else { return 146.25 }
        return video.aspect >= 1 ? cardWidth / video.aspect : min(cardWidth / video.aspect, cardWidth * 4 / 3)
    }

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                PhotoImage(url: video.thumbnailURL)
                    .frame(width: cardWidth, height: cardHeight)
                    .clipped()

                Circle()
                    .fill(.black.opacity(0.45))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: "play.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .offset(x: 1)
                    )

                if !video.durationText.isEmpty {
                    Text(video.durationText)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(6)
                }
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressButtonStyle(scale: 0.985))
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: cardHeight)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: VideoCardWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(VideoCardWidthKey.self) { width = $0 }
    }
}

/// The width a video card's row gives it, so the card can size from its aspect.
private struct VideoCardWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// The video viewer: plays with AVPlayer, shows a scrubber and the length, saves the file to the
/// photo library, and keeps playing in picture-in-picture when the app is left.
struct VideoViewer: View {
    let video: TiebaVideo
    var title: String = ""

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = PlayerModel()
    @State private var notice: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let failure = model.failure {
                        VStack(spacing: 10) {
                            Image(systemName: "play.slash").font(.title2)
                            Text(failure).font(.subheadline)
                            Button("重试") { model.open(video.playURL) }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.bordered)
                                .tint(.white)
                        }
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .aspectRatio(video.aspect > 0 ? video.aspect : 16.0 / 9.0, contentMode: .fit)
                        .background(Color.black)
                    } else {
                    PlayerSurface(player: model.player)
                        .aspectRatio(video.aspect > 0 ? video.aspect : 16.0 / 9.0, contentMode: .fit)
                        .background(Color.black)
                    }

                    controls

                    Spacer(minLength: 0)
                }
            }
            .navigationTitle(title.isEmpty ? "视频" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await save() }
                    } label: {
                        if saving {
                            ProgressView()
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                    .disabled(saving || model.failure != nil)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.bottom, 30)
                        .transition(.opacity)
                }
            }
            .animation(OolongMotion.fadeIn, value: notice)
            .onAppear {
                model.open(video.playURL)
            }
            .retryOnReconnect(enabled: model.failure != nil) { model.open(video.playURL) }
            .onDisappear {
                model.stop()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Slider(
                value: Binding(
                    get: { model.progress },
                    set: { model.seek(to: $0) }
                ),
                in: 0...1
            )
            .tint(.white)

            HStack(spacing: 18) {
                Text(model.elapsedText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    model.togglePlay()
                } label: {
                    ToggleIcon(checked: model.isPlaying, on: "pause.fill", off: "play.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(PressButtonStyle(scale: 0.9))

                Spacer()

                Text(model.durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Color.black.opacity(0.9))
    }

    private func save() async {
        guard !saving, let url = video.playURL else { return }
        saving = true
        withAnimation(OolongMotion.fadeIn) { notice = "正在保存…" }
        defer { saving = false }
        do {
            let local = try await VideoDownloader.download(url)
            try await VideoSaver.save(local)
            withAnimation(OolongMotion.fadeIn) { notice = "已保存到相册" }
        } catch {
            withAnimation(OolongMotion.fadeIn) { notice = "无法保存：\(error.userMessage)" }
        }
    }
}

/// Hosts an AVPlayerLayer, so the player keeps its own controls out of the way.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer?

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        view.attachPipIfPossible()
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        uiView.playerLayer.player = player
        uiView.attachPipIfPossible()
    }
}

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private var pip: AVPictureInPictureController?

    /// Turns on picture-in-picture when the setting allows it, so leaving the app keeps the video
    /// playing in a small window.
    func attachPipIfPossible() {
        guard SettingsStore.shared.videoAutoPip else { return }
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        guard pip == nil else { return }
        let source = AVPictureInPictureController.ContentSource(playerLayer: playerLayer)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
    }
}

/// Drives the player: opens the stream, follows the time, keeps picture-in-picture going.
@MainActor
final class PlayerModel: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var elapsed: Double = 0
    /// Why playback couldn't start, in the user's words; nil while it can.
    @Published private(set) var failure: String?
    private var statusObserver: NSKeyValueObservation?
    private var failObserver: NSObjectProtocol?

    private(set) var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    var elapsedText: String { Self.format(elapsed) }
    var durationText: String { Self.format(duration) }

    func open(_ url: URL?) {
        guard let url else { failure = "无法播放这个视频"; return }
        failure = nil
        let item = AVPlayerItem(url: url)
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                self?.isPlaying = false
                self?.failure = (item.error?.isNetworkError ?? false) ? "无法连接网络" : "无法播放这个视频"
            }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] note in
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                self?.isPlaying = false
                self?.failure = (error?.isNetworkError ?? false) ? "无法连接网络" : "无法播放这个视频"
            }
        }
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = true
        self.player = player

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite { self.elapsed = seconds }
                if let total = item.duration.seconds.isFinite ? item.duration.seconds : nil, total > 0 {
                    self.duration = total
                    self.progress = min(1, max(0, self.elapsed / total))
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.player?.seek(to: .zero)
                self?.progress = 0
            }
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setActive(true)
        } catch {
            // Playing without a category still works; it just mixes with other audio.
        }

        player.play()
        isPlaying = true
    }

    func togglePlay() {
        guard let player else { return }
        if isPlaying {
            player.pause()
        } else {
            player.play()
        }
        isPlaying.toggle()
    }

    func seek(to fraction: Double) {
        guard let player, duration > 0 else { return }
        let target = CMTime(seconds: fraction * duration, preferredTimescale: 600)
        player.seek(to: target)
        progress = fraction
        elapsed = fraction * duration
    }

    func stop() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        statusObserver?.invalidate()
        statusObserver = nil
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = nil
        player?.pause()
        player = nil
        isPlaying = false
    }

    private static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Downloads a video into the temporary directory before saving it to the photo library.
enum VideoDownloader {
    static func download(_ url: URL) async throws -> URL {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw TiebaClientError.badStatus((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let suffix = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("oolong-\(UUID().uuidString).\(suffix)")
        try data.write(to: target)
        return target
    }
}

/// Writing a video file into the photo library, asking for the add-only permission first.
enum VideoSaver {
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

    static func save(_ file: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw SaveError.denied
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: SaveError.failed("无法保存：\(error?.userMessage ?? "未知错误")"))
                }
            }
        }
        try? FileManager.default.removeItem(at: file)
    }
}
