import SwiftUI

/// 诊断 → 协议自检：四个只读接口各跑一遍，把结果摊开给人看。
///
/// 贴吧的接口随手机会变，帖子列表空的时候很难判断是手机、网络还是客户端身份过期了。
/// 这页用同一套请求栈直接问服务器，失败的是哪个接口、报什么错，一眼能看到。
struct ProtocolCheckView: View {
    @StateObject private var check = ProtocolCheck()

    var body: some View {
        List {
            Section {
                ForEach(check.results) { result in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: Self.symbol(result.state))
                            .foregroundStyle(Self.tint(result.state))
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.title)
                                .font(.subheadline)
                            Text(result.request)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(OolongTheme.secondaryText)
                            if !result.note.isEmpty {
                                Text(result.note)
                                    .font(.footnote)
                                    .foregroundStyle(result.state == .failed ? OolongTheme.errorText : OolongTheme.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("接口")
            } footer: {
                Text("只用公开接口，不需要登录。失败只说明贴吧那边的版本或风控变了，不是这台手机的问题。")
            }

            Section {
                Button(check.running ? "检查中…" : "重新自检") {
                    Task { await check.run() }
                }
                .disabled(check.running)
            }
        }
        .navigationTitle("协议自检")
        .navigationBarTitleDisplayMode(.inline)
        .task { await check.run() }
        .modifier(PushDepthReporter())
    }

    private static func symbol(_ state: ProtocolCheck.State) -> String {
        switch state {
        case .idle: return "circle.dotted"
        case .running: return "arrow.triangle.2.circlepath"
        case .passed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private static func tint(_ state: ProtocolCheck.State) -> Color {
        switch state {
        case .idle: return OolongTheme.secondaryText
        case .running: return OolongTheme.accent
        case .passed: return OolongTheme.emphasis
        case .failed: return OolongTheme.errorText
        }
    }
}
