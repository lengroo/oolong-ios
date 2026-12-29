import SwiftUI
import PhotosUI

/// The new-thread sheet: c/c/thread/add, with a title, content and pictures, in the shape of
/// ReplyComposer — the same uploader, the same emoticon picker, the same send-then-dismiss.
/// The forum id comes from the list that opened it, so the post always lands in that forum.
struct NewThreadComposer: View {
    let forumId: Int64
    let forumName: String
    let onPosted: (Int64) -> Void
    /// The forum's postable tabs, when the list that opened this knew them.
    var tabs: [ForumTab] = []
    /// A draft being continued from the drafts list, restored once.
    var draft: Draft? = nil

    @EnvironmentObject private var account: AccountModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var settings = SettingsStore.shared

    @State private var title = ""
    @State private var content = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var showEmoticons = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var pickedData: [Data] = []
    @State private var hiddenFromProfile = false
    @State private var statement: ThreadStatement?
    @State private var selectedTab: ForumTab?
    @State private var draftKey: String?
    @State private var restored = false
    @State private var showSaveConfirm = false
    @State private var uploading = false
    /// The captcha the server asked for, and the answer it gave back once passed.
    @State private var captcha: CaptchaChallenge?
    @State private var captchaAnswer: CaptchaAnswer?

    /// Whether the sheet holds an unsent title or text: swiping it away with a
    /// draft discards the draft, so the swipe is blocked and Cancel asks first.
    private var hasDraft: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !pickedData.isEmpty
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

                HStack(spacing: 8) {
                    if !tabs.isEmpty {
                        Menu {
                            Button("不选分区") { selectedTab = nil }
                            ForEach(tabs) { tab in
                                Button(tab.tabName) { selectedTab = tab }
                            }
                        } label: {
                            optionCapsule(selectedTab?.tabName ?? "分区")
                        }
                    }
                    Menu {
                        Button("全场景可见") { hiddenFromProfile = false }
                        Button("个人主页不可见") { hiddenFromProfile = true }
                    } label: {
                        optionCapsule(hiddenFromProfile ? "主页不可见" : "全场景可见", icon: hiddenFromProfile ? "eye.slash" : "eye")
                    }
                    Menu {
                        Button("不声明") { statement = nil }
                        ForEach(ThreadStatement.allCases, id: \.self) { item in
                            Button(item.rawValue) { statement = item }
                        }
                    } label: {
                        optionCapsule(statement?.shortName ?? "声明", icon: "seal")
                    }
                    Spacer()
                }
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

                MentionCandidates(text: content, participants: []) { user in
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
                        Button("重新发布") { Task { await send() } }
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
            .navigationTitle("发帖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if hasDraft { showSaveConfirm = true } else { dismiss() }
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
                            Text("发布").bold().transition(.opacity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OolongTheme.accentDeep)
                    .animation(OolongMotion.fadeIn, value: isSending)
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
            }
            .interactiveDismissDisabled(hasDraft)
            .confirmationDialog("保存为草稿？", isPresented: $showSaveConfirm) {
                Button("保存草稿") {
                    saveDraft()
                    dismiss()
                }
                Button("不保存", role: .destructive) {
                    if let draftKey { DraftStore.shared.delete(key: draftKey) }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
            .task { restoreDraft() }
            .onChange(of: picked) { items in
                Task {
                    var loaded: [Data] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            loaded.append(data)
                        }
                    }
                    pickedData = loaded
                }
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

    private func optionCapsule(_ title: String, icon: String? = nil) -> some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(title)
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(OolongTheme.card, in: Capsule())
        .foregroundStyle(.primary)
    }

    private func restoreDraft() {
        guard !restored else { return }
        restored = true
        guard let draft else { return }
        draftKey = draft.key
        if title.isEmpty { title = draft.title }
        content = [draft.text, content].filter { !$0.isEmpty }.joined(separator: "\n")
        hiddenFromProfile = draft.hiddenFromProfile
        statement = draft.statement
        if let tabId = draft.tabId {
            selectedTab = tabs.first { $0.tabId == tabId }
                ?? ForumTab(tabId: tabId, tabName: draft.tabName, tabType: 15)
        }
        if pickedData.isEmpty { pickedData = DraftStore.shared.pictureData(draft) }
    }

    private func saveDraft() {
        let owner = account.session?.uid ?? ""
        let key = draftKey ?? "\(owner)/thread/\(UUID().uuidString)"
        draftKey = key
        var saved = Draft(key: key, owner: owner, kind: .newThread)
        saved.forumId = forumId
        saved.forumName = forumName
        saved.title = title
        saved.text = content
        saved.hiddenFromProfile = hiddenFromProfile
        saved.statement = statement
        saved.tabId = selectedTab?.tabId
        saved.tabName = selectedTab?.tabName ?? ""
        saved.pictureFiles = DraftStore.shared.storePictures(pickedData, key: key)
        DraftStore.shared.save(saved)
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
            let tid = try await OolongAPI.shared.addThread(
                forumId: forumId,
                forumName: forumName,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                content: content.trimmingCharacters(in: .whitespacesAndNewlines),
                hiddenFromProfile: hiddenFromProfile,
                statement: statement,
                tab: selectedTab,
                nameShow: account.user?.displayName ?? "",
                vcode: captchaAnswer?.vcode,
                vcodeMd5: captchaAnswer?.vcodeMd5,
                vcodeType: captchaAnswer?.vcodeType
            )
            captchaAnswer = nil
            if let draftKey { DraftStore.shared.delete(key: draftKey) }
            onPosted(tid)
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
