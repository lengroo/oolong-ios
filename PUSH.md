# 自己推到 GitHub 出 ipa（照抄即可）

## 0. 先确认包内容

```
Oolong-iOS/
├── project.yml                 # XcodeGen 工程描述（.xcodeproj 由它生成，不入库）
├── Sources/                    # 两万行 Swift
│   ├── Core/Protobuf/          # 手写 protobuf 读写
│   ├── Core/Network/           # 设备身份、公共参数、签名、隐私编码、multipart、HTTP 客户端
│   ├── Models/                 # 模型 + 响应解码
│   ├── API/OolongAPI.swift     # frs/page、pb/page、pb/floor、post/add、getuserinfo
│   ├── UI/                     # 逛吧、帖子列表、帖子详情、回复、登录、我的
│   └── App/OolongApp.swift
├── Resources/                  # Info.plist、Assets（1024 图标已带）
├── .github/workflows/ios.yml   # macos-15 上出未签名 ipa
├── scripts/build_ipa.sh        # 有 Mac 时本地出包
├── scripts/sign_ipa.sh         # 手机上 zsign 重签
└── tools/verify_protocol.py    # 免 Xcode 的协议自检（直连贴吧验证参数）
```

本目录已经是 git 仓库（分支 `main`，两个提交），**不用再 git init**。

## 1. 建仓库并推

在 GitHub 新建一个空仓库（不要勾 README / .gitignore / license），然后：

```bash
cd Oolong-iOS
git remote add origin https://github.com/<你的用户名>/Oolong-iOS.git
git push -u origin main
```

用 token 推（密码推送 GitHub 已停用）：

```bash
git remote set-url origin https://<用户名>:<个人访问令牌>@github.com/<用户名>/Oolong-iOS.git
git push -u origin main
```

## 2. 等 Actions

推上去就自动跑（`on: push: branches: [main]`，也可在 Actions 页手动 Run workflow）。
流程：`brew install xcodegen` → `xcodegen generate` → `xcodebuild archive`（
`CODE_SIGNING_ALLOWED=NO`）→ 打 `Payload/` 成 zip → 上传 artifact。

跑完在 **Actions → 这次运行 → Artifacts** 下载 `Oolong-unsigned-ipa`，里面是
`Oolong-unsigned.ipa`（未签名）。整轮 3~6 分钟。

## 3. 装上 iPhone

- **TrollStore 设备（iOS 14–16.6.1 / 17.0）**：未签名 ipa 直接分享给 TrollStore 装。
- **其他版本**： 本机重签（proot / Termux 都能跑，需 zsign）：

  ```bash
  ./scripts/sign_ipa.sh Oolong-unsigned.ipa cert.p12 证书密码 app.mobileprovision oolong.client Oolong
  ```

  bundle id 换成证书里允许的 id；脚本的用法写在 `scripts/sign_ipa.sh` 开头的注释里。

## 4. 常见报错

| 现象 | 处理 |
|---|---|
| `xcodegen: command not found` | 工作流里有 `brew install xcodegen`，本地跑要先装 |
| `Signing for "Oolong" requires a development team` | 说明漏了 `CODE_SIGNING_ALLOWED=NO`；工作流已带 |
| `No such module UIKit` | 用 macOS runner，别在 ubuntu runner 跑 |
| 装到手机上秒退 | 证书/描述文件与 bundle id 对不上，或设备未信任证书 |
| 打开后帖子列表空 | 贴吧接口变了，先跑 `python3 tools/verify_protocol.py` 看服务器还认不认这套参数 |

## 5. 想改就改的地方

- 版本号/客户端身份：`Sources/Core/Network/TiebaConfig.swift`
- 请求头与公共参数：`Sources/Core/Network/CommonParams.swift`
- 列表/帖子字段：`Sources/API/OolongAPI.swift` + `Sources/Models/Decoding.swift`
- 包名、图标、显示名：`project.yml`、`Resources/`
