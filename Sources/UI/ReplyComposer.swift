import SwiftUI
import PhotosUI

/// The reply sheet: c/c/post/add, with the business fields PostRepository.toRequest sends.
struct ReplyComposer: View {
    let threadId: Int64
    let forumId: Int64
    let forumName: String
    let replyTo: PostModel?
    /// Called after the reply is on the server, before the sheet closes, so the
    /// thread page can show it — without this the new reply only appears after
    /// a manual refresh.
    let onSent: ((AddPostResult) -> Void)?
    /// The thread's participants, offered first in the @ list.
    var participants: [(user: TiebaUser, role: String)] = []
    /// The thread's title, kept on the draft for the drafts list.
    var threadTitle: String = ""

    @EnvironmentObject private var account: AccountModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = SettingsStore.shared

    @State private var content = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var showEmoticons = false
    @State private var picked: [PhotosPickerItem] = []
    /// Picked pictures as data, so a draft can keep them before upload.
    @State private var pickedData: [Data] = []
    @State private var restored = false
    @State private var uploading = false
    /// The captcha the server asked for, and the answer it gave back once passed.
    @State private var captcha: CaptchaChallenge?
    @State private var captchaAnswer: CaptchaAnswer?

    init(threadId: Int64, forumId: Int64, forumName: String, replyTo: PostModel?, onSent: ((AddPostResult) -> Void)? = nil, participants: [(user: TiebaUser, role: String)] = [], threadTitle: String = "") {
        self.threadId = threadId
        self.forumId = forumId
        self.forumName = forumName
        self.replyTo = replyTo
        self.onSent = onSent
        self.participants = participants
        self.threadTitle = threadTitle
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                // Upstream's risk notice; dismissing it turns the setting off for good.
                if settings.postOrReplyWarning {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(OolongTheme.warningText)
                        Text("在本应用回帖，账号可能受到限制")
                            .font(.footnote)
                        Spacer()
                        Button("不再提示") {
                            withAnimation(OolongMotion.dismiss) { settings.postOrReplyWarning = false }
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                    .padding(10)
                    .background(OolongTheme.warningText.opacity(0.12), in: RoundedRectangle(cornerRadius: OolongTheme.smallRadius, style: .continuous))
                    .padding(.horizontal)
                    .transition(.opacity)
                }

                if let replyTo, let author = replyTo.author {
                    // Replies the server picked come without their floor.
                    Text(replyTo.floor > 0
                        ? "回复 \(author.displayName) 的 \(replyTo.floorLabel)"
                        : "回复 \(author.displayName)")
                        .font(.caption)
                        .foregroundStyle(OolongTheme.secondaryText)
                        .padding(.horizontal)
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $content)
                        .font(.body)
                        .padding(8)
                        .frame(minHeight: 180)
                        .background(OolongTheme.card, in: RoundedRectangle(cornerRadius: OolongTheme.corner, style: .continuous))
                    if content.isEmpty {
                        Text("写点什么…")
                            .font(.body)
                            .foregroundStyle(OolongTheme.secondaryText.opacity(0.7))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal)

                MentionCandidates(text: content, participants: participants) { user in
                    if let updated = MentionCode.insert(user, into: content) {
                        content = updated
                    }
                }

                if showEmoticons {
                    EmoticonPicker { token in
                        content += token
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let errorMessage {
                    HStack(spacing: 10) {
                        Text(errorMessage).font(.footnote).foregroundStyle(OolongTheme.errorText)
                        Spacer()
                        Button("重新发送") { Task { await send() } }
                            .font(.footnote.weight(.semibold))
                            .disabled(isSending)
                    }
                    .padding(.horizontal)
                    .transition(.opacity)
                }

                if !pickedData.isEmpty && !uploading {
                    Button {
                        Task { await uploadPicked() }
                    } label: {
                        Label("上传 \(pickedData.count) 张图片", systemImage: "arrow.up.circle")
                    }
                    .padding(.horizontal)
                    .transition(.opacity)
                }

                Spacer()
            }
            .padding(.top, 8)
            .animation(OolongMotion.fadeIn, value: errorMessage)
            .animation(OolongMotion.fadeIn, value: pickedData.isEmpty)
            .navigationTitle("回复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .bottomBar) {
                    HStack {
                        PhotosPicker(selection: $picked, maxSelectionCount: 9, matching: .images) {
                            Image(systemName: "photo.on.rectangle")
                        }
                        .accessibilityLabel("选择图片")
                        Button {
                            withAnimation(OolongMotion.settle) { showEmoticons.toggle() }
                        } label: {
                            ToggleIcon(checked: showEmoticons, on: "face.smiling.fill", off: "face.smiling")
                        }
                        .accessibilityLabel("表情")
                        Button {
                            showEmoticons = false
                            if let last = content.last, last.isLetter || last.isNumber {
                                content += " @"
                            } else {
                                content += "@"
                            }
                        } label: {
                            Image(systemName: "at")
                        }
                        .accessibilityLabel("提到某人")
                        if uploading {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await send() }
                    } label: {
                        if isSending {
                            ProgressView().transition(.opacity)
                        } else {
                            Text("发送").bold().transition(.opacity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OolongTheme.accentDeep)
                    .animation(OolongMotion.fadeIn, value: isSending)
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
            }
            .task {
                restoreDraft()
            }
            .task(id: content) {
                guard restored else { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                saveDraft()
            }
            .onChange(of: picked) { items in
                Task {
                    var loaded: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            loaded.append(data)
                        }
                    }
                    pickedData = loaded
                    saveDraft()
                }
            }
            .onDisappear {
                if restored { saveDraft() }
            }
            .sheet(item: $captcha) { challenge in
                CaptchaView(challenge: challenge) { vcode in
                    captchaAnswer = CaptchaAnswer(vcode: vcode, vcodeMd5: challenge.vcodeMd5, vcodeType: challenge.vcodeType)
                    captcha = nil
                    Task { await send() }
                } onCancel: {
                    captcha = nil
                }
            }
        }
    }

    /// Uploads the picked pictures and drops their tokens into the text, in the order picked.
    /// Chooses the pictures and drops their tokens into the text. It does not send.
    private func uploadPicked() async {
        guard !pickedData.isEmpty else { return }
        uploading = true
        defer { uploading = false }
        // Only the pictures that went up leave the queue: one that failed
        // stays picked (and in the draft) for the next try, and sending
        // again after only the text failed uploads nothing twice.
        var remaining: [Data] = []
        for data in pickedData {
            do {
                guard let image = UIImage(data: data) else {
                    remaining.append(data)
                    continue
                }
                let token = try await ImageUploader.upload(
                    image: image,
                    forumName: forumName,
                    original: false
                )
                if !content.isEmpty && !content.hasSuffix("\n") { content += "\n" }
                content += token
            } catch {
                remaining.append(data)
                errorMessage = "无法上传图片：\(error.userMessage)"
            }
        }
        pickedData = remaining
        if remaining.isEmpty { picked = [] }
    }

    private var draftKey: String {
        DraftStore.replyKey(
            owner: account.session?.uid ?? "",
            threadId: threadId,
            postId: replyTo?.id ?? 0
        )
    }

    private func restoreDraft() {
        guard !restored else { return }
        restored = true
        guard let draft = DraftStore.shared.replyDraft(threadId: threadId, postId: replyTo?.id ?? 0)
        else { return }
        // Join what was left here instead of replacing what is already typed.
        content = [draft.text, content].filter { !$0.isEmpty }.joined(separator: "\n")
        if pickedData.isEmpty { pickedData = DraftStore.shared.pictureData(draft) }
    }

    private func saveDraft() {
        var draft = Draft(
            key: draftKey,
            owner: account.session?.uid ?? "",
            kind: replyTo == nil ? .replyThread : .replyFloor
        )
        draft.forumId = forumId
        draft.forumName = forumName
        draft.threadId = threadId
        draft.postId = replyTo?.id ?? 0
        draft.threadTitle = threadTitle
        draft.floor = replyTo?.floor ?? 0
        draft.replyToName = replyTo?.author?.displayName ?? ""
        draft.replyToPortrait = replyTo?.author?.portrait ?? ""
        draft.replyUserId = replyTo?.author?.id ?? 0
        draft.text = content
        draft.pictureFiles = DraftStore.shared.storePictures(pickedData, key: draftKey)
        DraftStore.shared.save(draft)
    }

    private func send() async {
        guard !isSending else { return }
        // Pictures picked but not yet uploaded go up first, so a send never drops them.
        if !pickedData.isEmpty { await uploadPicked() }
        // An upload that failed keeps its pictures picked; sending the text
        // alone would drop them, so stop here with the draft intact.
        if !pickedData.isEmpty { saveDraft(); return }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
            let result = try await OolongAPI.shared.addPost(
                threadId: threadId,
                forumId: forumId,
                forumName: forumName,
                content: text,
                replyToPostId: replyTo?.id,
                replyToUserId: replyTo?.author?.id,
                posterName: account.user?.displayName ?? "",
                vcode: captchaAnswer?.vcode,
                vcodeMd5: captchaAnswer?.vcodeMd5,
                vcodeType: captchaAnswer?.vcodeType
            )
            captchaAnswer = nil
            content = ""
            pickedData = []
            DraftStore.shared.delete(key: draftKey)
            onSent?(result)
            dismiss()
        } catch let error as CaptchaRequired {
            // The post waits on the verification; the answer retries it from
            // the sheet, which opens by itself. The draft is kept meanwhile.
            captchaAnswer = nil
            saveDraft()
            captcha = error.challenge
        } catch {
            // What was written stays: in the editor and in the draft.
            saveDraft()
            errorMessage = "无法发送：\(error.userMessage)"
        }
    }
}
