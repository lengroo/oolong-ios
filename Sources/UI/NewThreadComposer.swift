import SwiftUI
import PhotosUI

/// The new-thread sheet: c/c/thread/add, with a title, content and pictures, in the shape of
/// ReplyComposer — the same uploader, the same emoticon picker, the same send-then-dismiss.
/// The forum id comes from the list that opened it, so the post always lands in that forum.
struct NewThreadComposer: View {
    let forumId: Int64
    let forumName: String
    let onPosted: (Int64) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = SettingsStore.shared

    @State private var title = ""
    @State private var content = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var showEmoticons = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var uploading = false
    /// The captcha the server asked for, and the answer it gave back once passed.
    @State private var captcha: CaptchaChallenge?
    @State private var captchaAnswer: CaptchaAnswer?
    @State private var showDiscardConfirm = false

    /// Whether the sheet holds an unsent title or text: swiping it away with a
    /// draft discards the draft, so the swipe is blocked and Cancel asks first.
    private var hasDraft: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

                TextField("标题", text: $title)
                    .font(.headline)
                    .padding(.horizontal)
                Text("发到 \(forumName.bidiIsolated)吧")
                    .font(.caption)
                    .foregroundStyle(OolongTheme.secondaryText)
                    .padding(.horizontal)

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

                if showEmoticons {
                    EmoticonPicker { token in
                        content += token
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundStyle(OolongTheme.errorText).padding(.horizontal)
                        .transition(.opacity)
                }

                if !picked.isEmpty && !uploading {
                    Button {
                        Task { await uploadPicked() }
                    } label: {
                        Label("上传 \(picked.count) 张图片", systemImage: "arrow.up.circle")
                    }
                    .padding(.horizontal)
                    .transition(.opacity)
                }

                Spacer()
            }
            .padding(.top, 8)
            .animation(OolongMotion.fadeIn, value: errorMessage)
            .animation(OolongMotion.fadeIn, value: picked.isEmpty)
            .navigationTitle("发帖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if hasDraft { showDiscardConfirm = true } else { dismiss() }
                    }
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
                            Text("发布").bold().transition(.opacity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OolongTheme.accentDeep)
                    .animation(OolongMotion.fadeIn, value: isSending)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
            }
            .interactiveDismissDisabled(hasDraft)
            .confirmationDialog("放弃这篇草稿？", isPresented: $showDiscardConfirm) {
                Button("放弃", role: .destructive) { dismiss() }
                Button("取消", role: .cancel) {}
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
        guard !picked.isEmpty else { return }
        uploading = true
        defer { uploading = false }
        for item in picked {
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { continue }
                let token = try await ImageUploader.upload(
                    image: image,
                    forumName: forumName,
                    original: false
                )
                if !content.isEmpty && !content.hasSuffix("\n") { content += "\n" }
                content += token
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        picked = []
    }

    private func send() async {
        // Pictures picked but not yet uploaded go up first, so a send never drops them.
        if !picked.isEmpty { await uploadPicked() }
        isSending = true
        errorMessage = nil
        defer { isSending = false }
        do {
            let tid = try await OolongAPI.shared.addThread(
                forumId: forumId,
                forumName: forumName,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                vcode: captchaAnswer?.vcode,
                vcodeMd5: captchaAnswer?.vcodeMd5,
                vcodeType: captchaAnswer?.vcodeType
            )
            captchaAnswer = nil
            onPosted(tid)
            dismiss()
        } catch let error as CaptchaRequired {
            // The post waits on the verification; the answer retries it from the sheet.
            captchaAnswer = nil
            captcha = error.challenge
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
