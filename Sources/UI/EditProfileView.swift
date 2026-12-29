import PhotosUI
import SwiftUI
import UIKit

/// Editing the logged-in user's own nickname, sex, intro and portrait:
/// upstream's EditProfilePage/EditProfileViewModel. Saving posts
/// c/c/profile/modify through FormAPI.modifyProfile (the call already
/// existed), and the portrait goes up with FormAPI.uploadPortrait
/// (POST c/c/img/portrait, multipart field "pic").
struct EditProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var account: AccountModel
    let uid: Int64
    let onSaved: () -> Void

    @State private var user: TiebaUser
    @State private var nickName: String
    @State private var sex: Int
    @State private var intro: String
    @State private var lastValidIntro: String
    @State private var saving = false
    @State private var uploading = false
    @State private var showPicker = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var errorMessage: String?
    @State private var showSexPicker = false
    @State private var introTooLong = false
    @State private var showDiscardConfirm = false

    init(user: TiebaUser, uid: Int64, onSaved: @escaping () -> Void) {
        self.uid = uid
        self.onSaved = onSaved
        _user = State(initialValue: user)
        _nickName = State(initialValue: user.displayName)
        _sex = State(initialValue: user.sex)
        _intro = State(initialValue: user.displayIntro)
        _lastValidIntro = State(initialValue: user.displayIntro)
    }

    /// Whether anything changed against the loaded profile: unchanged saves
    /// just close the page, upstream's EditProfileViewModel.save.
    private var changed: Bool {
        nickName != user.displayName || sex != user.sex || intro != user.displayIntro
    }

    /// Whether there are edits the server would take, which needs a
    /// nickname that is not blank.
    private var canSave: Bool {
        changed && !nickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Edits are not lost to a stray back: leaving with unsaved changes
    /// asks first, and while saving there is no leaving at all.
    private func leave() {
        if saving { return }
        if changed {
            showDiscardConfirm = true
        } else {
            dismiss()
        }
    }

    /// The counter upstream shows: characters except whitespace, max 500.
    private var introCount: Int {
        intro.filter { !$0.isWhitespace }.count
    }

    private var sexLabel: String {
        switch sex {
        case 1: return "男"
        case 2: return "女"
        default: return "未设置"
        }
    }

    var body: some View {
        Form {
            Section {
                // Avatar 64 with the camera badge: a semi-transparent black
                // full circle and a white 24pt camera, upstream's overlay.
                HStack {
                    Spacer()
                    Button { showPicker = true } label: {
                        ZStack {
                            AvatarView(url: user.portraitBigURL, name: user.displayName, size: 64, ring: true)
                            Circle()
                                .fill(Color.black.opacity(0.47))
                                .frame(width: 64, height: 64)
                            if uploading {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 24))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(uploading || saving)
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }

            Section {
                // The username is read-only, in the disabled colour.
                LabeledContent("用户名") {
                    Text(user.name)
                        .foregroundStyle(OolongTheme.secondaryText)
                }
                TextField("昵称", text: $nickName)
                Button { showSexPicker = true } label: {
                    HStack {
                        Text("性别")
                            .foregroundStyle(Color.primary)
                        Spacer()
                        Text(sexLabel)
                            .foregroundStyle(OolongTheme.secondaryText)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("简介")
                        Spacer()
                        Text("\(introCount)/500")
                            .font(.caption)
                            .foregroundStyle(OolongTheme.secondaryText)
                    }
                    TextEditor(text: $intro)
                        .frame(minHeight: 80)
                    if introTooLong {
                        Text("简介最多 500 字")
                            .font(.caption)
                            .foregroundStyle(OolongTheme.errorText)
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(OolongTheme.errorText)
                }
            }
        }
        .navigationTitle("编辑资料")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .interactiveDismissDisabled(changed || saving)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    leave()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                }
                .accessibilityLabel("返回")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if saving {
                    ProgressView()
                } else {
                    Button(action: { Task { await save() } }) {
                        Image(systemName: "checkmark")
                    }
                    .disabled(!canSave)
                    .accessibilityLabel("保存资料")
                }
            }
        }
        .confirmationDialog("放弃未保存的修改？", isPresented: $showDiscardConfirm) {
            Button("放弃修改", role: .destructive) { dismiss() }
            Button("继续编辑", role: .cancel) {}
        }
        .photosPicker(isPresented: $showPicker, selection: $pickedItem, matching: .images)
        .onChange(of: showPicker) { _ in
            if !showPicker, pickedItem != nil {
                Task { await uploadPicked() }
            }
        }
        .onChange(of: intro) { _ in
            // The counter counts non-whitespace characters and stops at 500:
            // a paste that would pass it is reverted to the last valid text.
            if introCount <= 500 {
                lastValidIntro = intro
                introTooLong = false
            } else {
                intro = lastValidIntro
                introTooLong = true
            }
        }
        .confirmationDialog("性别", isPresented: $showSexPicker) {
            Button("男") { sex = 1 }
            Button("女") { sex = 2 }
            Button("未设置") { sex = 0 }
            Button("取消", role: .cancel) {}
        }
        .modifier(PushDepthReporter())
    }

    /// Saves the edits and closes the page; with no edits it just closes.
    /// An empty nickname cannot be saved — upstream's save silently does
    /// nothing then, here the button is disabled instead.
    private func save() async {
        guard changed else {
            dismiss()
            return
        }
        guard canSave, !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await FormAPI.shared.modifyProfile(
                nickName: nickName, sex: sex, intro: intro,
                birthdayShown: user.birthdayShown, birthdayTime: user.birthdayTime
            )
            // The pages showing the user's own profile show it as edited
            // at once, without waiting for a refresh to notice.
            account.applyOwnProfileEdits(nickName: nickName, sex: sex, intro: intro)
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func uploadPicked() async {
        guard let item = pickedItem else { return }
        defer { pickedItem = nil }
        uploading = true
        defer { uploading = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else { return }
            if let inReview = try await FormAPI.shared.uploadPortrait(image: squareCropped(image)) {
                errorMessage = inReview
            } else {
                // The new portrait is live: reload it the way upstream does.
                if let fresh = try? await ProtobufAPI.shared.userProfile(uid: uid),
                   let freshUser = fresh.user {
                    user = freshUser
                    account.applyOwnPortrait(freshUser.portrait)
                }
                onSaved()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Centers a square crop on the picture: upstream lets the user crop the
    /// portrait square by hand; this build takes the middle square instead of
    /// adding a crop UI.
    private func squareCropped(_ image: UIImage) -> UIImage {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return image }
        let origin = CGPoint(x: (image.size.width - side) / 2, y: (image.size.height - side) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(at: CGPoint(x: -origin.x, y: -origin.y))
        }
    }
}
