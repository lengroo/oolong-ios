import SwiftUI
import PhotosUI
import AVFoundation

/// Private-message emoticons ride in the text as #(name); the classic
/// name-to-picture mapping is upstream's.
enum PrivateEmoticons {
    static let names: [String: String] = [
        "呵呵": "image_emoticon1", "哈哈": "image_emoticon2", "吐舌": "image_emoticon3",
        "啊": "image_emoticon4", "酷": "image_emoticon5", "怒": "image_emoticon6",
        "开心": "image_emoticon7", "汗": "image_emoticon8", "泪": "image_emoticon9",
        "黑线": "image_emoticon10", "鄙视": "image_emoticon11", "不高兴": "image_emoticon12",
        "真棒": "image_emoticon13", "钱": "image_emoticon14", "疑问": "image_emoticon15",
        "阴险": "image_emoticon16", "吐": "image_emoticon17", "咦": "image_emoticon18",
        "委屈": "image_emoticon19", "花心": "image_emoticon20", "呼~": "image_emoticon21",
        "笑眼": "image_emoticon22", "冷": "image_emoticon23", "太开心": "image_emoticon24",
        "滑稽": "image_emoticon25", "勉强": "image_emoticon26", "狂汗": "image_emoticon27",
        "乖": "image_emoticon28", "睡觉": "image_emoticon29", "惊哭": "image_emoticon30",
        "生气": "image_emoticon31", "惊讶": "image_emoticon32", "喷": "image_emoticon33",
        "爱心": "image_emoticon34", "心碎": "image_emoticon35", "玫瑰": "image_emoticon36",
        "礼物": "image_emoticon37", "彩虹": "image_emoticon38", "星星月亮": "image_emoticon39",
        "太阳": "image_emoticon40", "钱币": "image_emoticon41", "灯泡": "image_emoticon42",
        "茶杯": "image_emoticon43", "蛋糕": "image_emoticon44", "音乐": "image_emoticon45",
        "haha": "image_emoticon46", "胜利": "image_emoticon47", "大拇指": "image_emoticon48",
        "弱": "image_emoticon49", "OK": "image_emoticon50", "沙发": "image_emoticon77",
        "手纸": "image_emoticon78", "香蕉": "image_emoticon79", "便便": "image_emoticon80",
        "药丸": "image_emoticon81", "红领巾": "image_emoticon82", "蜡烛": "image_emoticon83",
        "三道杠": "image_emoticon84",
    ]

    /// The picker offers the classic set in id order.
    static var ordered: [(name: String, id: String)] {
        names.sorted { $0.value < $1.value }.map { (name: $0.key, id: $0.value) }
    }
}

/// A private message's text with #(name) emoticons drawn inline; unknown
/// names stay as the text they arrived as.
struct PrivateMessageText: View {
    let text: String
    @ObservedObject private var store = EmoticonStore.shared

    var body: some View {
        composed.fixedSize(horizontal: false, vertical: true)
    }

    private var composed: Text {
        var out = Text("")
        var rest = Substring(text)
        while let open = rest.range(of: "#("),
              let close = rest[open.upperBound...].firstIndex(of: ")") {
            out = out + Text(String(rest[..<open.lowerBound]).bidiIsolated)
            let name = String(rest[open.upperBound..<close])
            if let id = PrivateEmoticons.names[name], let image = store.image(id) {
                out = out + Text(Image(uiImage: image)).baselineOffset(-2)
            } else {
                out = out + Text("#(\(name))")
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + Text(String(rest).bidiIsolated)
    }
}

/// The conversation list: last message, unread badge, draft preview.
struct PrivateChatList: View {
    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var store = PrivateMessageStore.shared
    @State private var deleting: PrivateMessageStore.ChatRow?

    var body: some View {
        Group {
            if !account.isSignedIn {
                Text("登录后查看私信")
                    .foregroundStyle(OolongTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 40)
            } else if store.chatRows().isEmpty {
                VStack(spacing: 8) {
                    if case .failed(let message) = store.state {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(OolongTheme.errorText)
                    } else if store.state == .connecting {
                        ProgressView()
                    }
                    Text("暂无私信")
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 40)
            } else {
                ForEach(store.chatRows()) { row in
                    NavigationLink {
                        PrivateChatView(peerId: row.chat.peerId)
                            .environmentObject(account)
                    } label: {
                        chatRow(row)
                    }
                    .contextMenu {
                        Button("删除会话", role: .destructive) { deleting = row }
                    }
                }
            }
        }
        .onAppear { store.startWatching() }
        .onDisappear { store.stopWatching() }
        .confirmationDialog("删除这个会话？", isPresented: Binding(
            get: { deleting != nil },
            set: { if !$0 { deleting = nil } }
        )) {
            Button("删除", role: .destructive) {
                if let deleting { store.deleteChat(peerId: deleting.chat.peerId) }
                deleting = nil
            }
            Button("取消", role: .cancel) { deleting = nil }
        }
    }

    private func preview(_ row: PrivateMessageStore.ChatRow) -> String {
        let draft = DraftStore.shared.privateDraft(peerId: row.chat.peerId)
        if !draft.isEmpty {
            return "草稿 " + draft.replacingOccurrences(of: "\n", with: " ")
        }
        guard let last = row.last else { return "" }
        return last.previewText
    }

    private func chatRow(_ row: PrivateMessageStore.ChatRow) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: row.chat.portraitURL, name: row.chat.displayName, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(row.chat.displayName.bidiIsolated)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                    Spacer()
                    if let last = row.last {
                        Text(Date(timeIntervalSince1970: TimeInterval(last.time)), style: .relative)
                            .font(.caption2)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                HStack {
                    Text(preview(row))
                        .font(.caption)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .lineLimit(1)
                    Spacer()
                    if row.unread > 0 {
                        Text(row.unread > 99 ? "99+" : "\(row.unread)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red, in: Capsule())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// One conversation: bubbles, pictures, the read receipt under the newest
/// read message of mine, failed sends with resend, and the input bar with
/// its draft and emoticons.
struct PrivateChatView: View {
    let peerId: Int64

    @EnvironmentObject private var account: AccountModel
    @ObservedObject private var store = PrivateMessageStore.shared
    @ObservedObject private var settings = SettingsStore.shared
    @State private var input = ""
    @State private var showEmoticons = false
    @State private var restored = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var viewerRequest: ViewerRequest?
    @State private var toast: PendingToast?

    private var chat: PrivateChat? { store.chat(peerId: peerId) }
    private var messages: [PrivateMessageItem] { store.messages(peerId: peerId) }
    private var outbox: [PrivateOutboxItem] { store.outbox(peerId: peerId) }

    /// The newest message of mine the peer has read: it alone says 已读.
    private var readReceiptId: Int64? {
        guard let peerReadUpTo = chat?.peerReadUpTo, peerReadUpTo > 0 else { return nil }
        return messages.last { $0.fromMe && $0.id <= peerReadUpTo }?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(messages) { message in
                            bubble(message)
                                .id(message.id)
                        }
                        ForEach(outbox) { item in
                            outboxBubble(item)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                }
                .onChange(of: messages.count + outbox.count) { _ in
                    if let last = outbox.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    } else if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
                .onAppear {
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            if settings.privateMessageWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(OolongTheme.warningText)
                    Text("在本应用发私信，账号可能受到限制")
                        .font(.footnote)
                    Spacer()
                    Button("不再提示") { settings.privateMessageWarning = false }
                        .font(.footnote)
                }
                .padding(10)
                .background(OolongTheme.warningText.opacity(0.12))
            }

            if showEmoticons {
                emoticonGrid
            }

            if let pickedImage {
                HStack(spacing: 8) {
                    Image(uiImage: pickedImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Button {
                        self.pickedImage = nil
                        pickedItem = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    .accessibilityLabel("移除图片")
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }

            inputBar
        }
        .actionToast($toast, bottomPadding: 76)
        .fullScreenCover(item: $viewerRequest) { request in
            PhotoViewer(images: request.images, startIndex: request.startIndex)
        }
        .onChange(of: pickedItem) { item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    pickedImage = image
                }
            }
        }
        .navigationTitle(chat?.displayName ?? "私信")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            store.startWatching()
            if !restored {
                restored = true
                if input.isEmpty {
                    input = DraftStore.shared.privateDraft(peerId: peerId)
                }
            }
            Task { await store.markRead(peerId: peerId) }
        }
        .onDisappear {
            DraftStore.shared.savePrivateDraft(peerId: peerId, text: input)
            store.stopWatching()
        }
        .onChange(of: messages.count) { _ in
            Task { await store.markRead(peerId: peerId) }
        }
        .task(id: input) {
            guard restored else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            DraftStore.shared.savePrivateDraft(peerId: peerId, text: input)
        }
    }

    private var emoticonGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 6)
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(Array(PrivateEmoticons.ordered.enumerated()), id: \.offset) { _, emoticon in
                    Button {
                        input += "#(\(emoticon.name))"
                    } label: {
                        EmoticonCell(id: emoticon.id)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(OolongTheme.padding)
        }
        .frame(height: 220)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Button {
                showEmoticons.toggle()
            } label: {
                Image(systemName: showEmoticons ? "face.smiling.fill" : "face.smiling")
                    .font(.system(size: 22))
            }
            .accessibilityLabel("表情")
            PhotosPicker(selection: $pickedItem, matching: .images) {
                Image(systemName: "photo")
                    .font(.system(size: 22))
            }
            .accessibilityLabel("选择图片")
            TextField("发私信…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Button("发送") {
                let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
                let image = pickedImage
                let picture = image?.jpegData(compressionQuality: 0.86)
                guard !text.isEmpty || picture != nil else { return }
                input = ""
                pickedImage = nil
                pickedItem = nil
                DraftStore.shared.savePrivateDraft(peerId: peerId, text: "")
                Task {
                    await store.send(
                        peerId: peerId, text: text,
                        picture: picture,
                        pictureWidth: image.map { Int($0.size.width * $0.scale) } ?? 0,
                        pictureHeight: image.map { Int($0.size.height * $0.scale) } ?? 0
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(OolongTheme.accentDeep)
            .disabled(
                input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && pickedImage == nil
            )
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func bubble(_ message: PrivateMessageItem) -> some View {
        if message.type == 30 {
            Text(message.text)
                .font(.caption)
                .foregroundStyle(OolongTheme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            HStack(alignment: .top, spacing: 8) {
                if message.fromMe { Spacer(minLength: 48) }
                if !message.fromMe {
                    AvatarView(url: chat?.portraitURL, name: chat?.displayName ?? "", size: 34)
                }
                VStack(alignment: message.fromMe ? .trailing : .leading, spacing: 3) {
                    if message.isUnsupported {
                        Text("暂不支持的消息")
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                OolongTheme.card,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .foregroundStyle(OolongTheme.secondaryText)
                    } else if message.type == 3, let voice = message.voice {
                        PrivateVoiceBubble(voice: voice, fromMe: message.fromMe)
                    } else if message.type == 2, let picture = message.picture,
                       let url = URL(string: picture) {
                        Button {
                            viewerRequest = ViewerRequest(
                                images: [RichContent(
                                    type: 3, text: "", link: "",
                                    src: picture, bigSrc: picture,
                                    width: message.pictureWidth,
                                    height: message.pictureHeight
                                )],
                                startIndex: 0
                            )
                        } label: {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                ProgressView()
                                    .frame(width: 160, height: 120)
                            }
                            .frame(maxWidth: 220, maxHeight: 300)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        PrivateMessageText(text: message.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                message.fromMe ? OolongTheme.accentDeep : OolongTheme.card,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .foregroundStyle(message.fromMe ? Color.white : Color.primary)
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = message.text
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                }
                            }
                    }
                    if message.id == readReceiptId {
                        Text("已读")
                            .font(.caption2)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                if !message.fromMe { Spacer(minLength: 48) }
            }
        }
    }

    private func outboxBubble(_ item: PrivateOutboxItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 6) {
                    if item.failed {
                        // The button beside a failed message shows that it
                        // sends again; the line under it says why it failed.
                        Button {
                            Task { await store.resend(recordId: item.recordId) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(OolongTheme.accentText)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("重新发送")
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    outboxContent(item)
                        .contextMenu {
                            if item.failed {
                                Button {
                                    Task { await store.resend(recordId: item.recordId) }
                                } label: {
                                    Label("重新发送", systemImage: "arrow.clockwise")
                                }
                            }
                            if !item.isPicture, !item.text.isEmpty {
                                Button {
                                    UIPasteboard.general.string = item.text
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                }
                            }
                            if item.failed {
                                Button(role: .destructive) {
                                    deleteFailed(item)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                }
                if item.failed {
                    Text(item.reason.map { "无法发送：\($0)" } ?? "无法发送")
                        .font(.caption2)
                        .foregroundStyle(OolongTheme.errorText)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    /// Takes a failed message out, with a way to have it back: undo puts
    /// it where it was, and only letting the note go deletes its picture.
    private func deleteFailed(_ item: PrivateOutboxItem) {
        guard let deleted = store.deleteFailed(recordId: item.recordId) else { return }
        toast?.onExpire?()
        toast = PendingToast(
            text: "已删除",
            buttonTitle: "撤销",
            action: { store.putBack(deleted) },
            onExpire: { store.forget(deleted) }
        )
    }

    @ViewBuilder
    private func outboxContent(_ item: PrivateOutboxItem) -> some View {
        if item.isPicture {
            // The waiting file shows until the server takes it; once
            // uploaded, its address does.
            if let url = store.waitingPictureURL(item),
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .opacity(item.failed ? 0.55 : 0.8)
            } else if let uploaded = item.uploaded,
                      let picture = PrivateMessageParsing.parsePicture(uploaded),
                      let url = URL(string: picture.url) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    ProgressView()
                        .frame(width: 160, height: 120)
                }
                .frame(maxWidth: 220, maxHeight: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(item.failed ? 0.55 : 0.8)
            } else {
                Text("[图片]")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        OolongTheme.accentDeep.opacity(item.failed ? 0.55 : 0.8),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .foregroundStyle(.white)
            }
        } else {
            PrivateMessageText(text: item.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    OolongTheme.accentDeep.opacity(item.failed ? 0.55 : 0.8),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .foregroundStyle(.white)
        }
    }
}

/// A voice message: tap to play or pause; the bubble widens with length.
private struct PrivateVoiceBubble: View {
    let voice: PrivateVoice
    let fromMe: Bool

    @State private var player: AVPlayer?
    @State private var playing = false

    var body: some View {
        Button {
            toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                Spacer(minLength: 0)
                Text(voice.seconds > 0 ? "\(voice.seconds)″" : "")
                    .font(.footnote)
            }
            .frame(width: 64 + CGFloat(min(max(voice.seconds, 0), 60)) * 2)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                fromMe ? OolongTheme.accentDeep : OolongTheme.card,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .foregroundStyle(fromMe ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暂停语音" : "播放语音")
        .onReceive(
            NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
        ) { _ in
            playing = false
            player?.seek(to: .zero)
        }
        .onDisappear {
            player?.pause()
            playing = false
        }
    }

    private func toggle() {
        if playing {
            player?.pause()
            playing = false
            return
        }
        if player == nil {
            guard let url = voice.url else { return }
            player = AVPlayer(url: url)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        player?.play()
        playing = true
    }
}

/// One emoticon cell, from the same store the post text draws with.
private struct EmoticonCell: View {
    let id: String
    @ObservedObject private var store = EmoticonStore.shared

    var body: some View {
        ZStack {
            if let image = store.image(id) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 30, height: 30)
            }
        }
        .frame(width: 48, height: 48)
        .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
