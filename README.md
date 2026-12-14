# Oolong iOS（乌龙 iOS 版）

第三方贴吧客户端 [HuanCheng65/Oolong](https://github.com/HuanCheng65/Oolong)（Android，Kotlin + Compose）的 iOS 移植版：同一套贴吧 HTTP／protobuf 协议、同样的签名与隐私编码，界面用 SwiftUI 重写。登录与上游一致（百度 passport 网页登录 + cookie 回传）。

当前源码版本：**1.0.4（build 41）**（最新发布是 [1.0.4 build 39](../../releases)），iOS 16.0+，无第三方依赖。

## 功能

- **逛吧**：吧名搜索、最近逛过、关注吧（横向卡片 + 一键签到）、帖子列表（回复时间／发帖时间／热度）、分页
- **帖子页**：正序／倒序／热门、只看楼主、楼中楼展开、点赞、收藏、举报、删帖、跳到指定页、长按帖子菜单（收藏／分享／复制链接／不喜欢／举报／屏蔽）
- **回复**：回复楼层、楼中楼、表情面板
- **发现**：推荐流、关注流、热帖榜、话题榜
- **搜索**：联想词 + 最近搜过、帖子／吧／用户三段原生结果、吧内搜索；搜索栏可放在底栏旁或首页顶部
- **消息**：回复我的、@我的、赞我的，未读角标
- **我的**：资料、关注吧、收藏、黑名单、个人主页（资料／帖子／回复／关注吧／编辑资料，含换头像）
- **一键签到**：先查等级门槛与名额，过滤已签，符合的批量签、其余逐个签（对齐上游 OKSigner）；支持后台签到
- **图片**：双指／双击缩放、长图整图滚动、左右翻页、存相册、分享
- **视频**：AVPlayer 播放、进度拖动、画中画、保存到相册
- **外观**：浅色／深色／跟随系统，六种主题色 + 自定义，字体大小跟随系统或九档调节，悬浮胶囊底栏 + 左右滑切换 tab
- **设置**：外观／浏览／发帖与回帖／屏蔽／隐私／一键签到／通用，键名对齐上游；通用 → 诊断里有**协议自检**，帖子列表空时先用它区分是服务器变了还是手机的问题
- **深链**：`oolong://` 与 `tieba://`，以及 `https://tieba.baidu.com/p/<tid>`、`/f?kw=<吧名>`

## 安装

从 [Releases](../../releases) 下载 `Oolong-1.0.4.ipa`（未签名）：

- **TrollStore**：直接安装未签名包。
- **自签**：用仓库里的脚本重签，再用证书 + OTA 安装：

```bash
./scripts/sign_ipa.sh Oolong-1.0.4.ipa cert.p12 证书密码 app.mobileprovision
```

## 从源码构建

```bash
xcodegen generate && open Oolong.xcodeproj
```

Bundle id 默认 `oolong.client`，签名时换成证书允许的 id。

也可以直接推仓库：`.github/workflows/ios.yml` 在 macOS 上 `xcodegen` + `xcodebuild archive`（`CODE_SIGNING_ALLOWED=NO`），产出未签名 `Oolong-unsigned.ipa` artifact。`sign-ipa` 这个 job 只在手动触发、且仓库配了 `P12_BASE64` 与 `PROVISION_BASE64` 时才跑（`P12_PASSWORD` 可留空），没有证书的仓库照常拿到未签名包，不会失败。runner 上没有 iOS 模拟器时，测试步骤会退化成 `build-for-testing`，只编译不执行。

## 目录

```
Sources/
├── Core/Protobuf/     手写 protobuf 读写（ProtoReader / ProtoWriter）
├── Core/Network/      设备身份、公共参数、签名、隐私编码、multipart、HTTP 客户端、网页登录
├── Models/            模型与响应解码
├── API/               OolongAPI（吧页/帖子页/发帖/上传）、FormAPI、ProtobufAPI、AccountAPI
├── UI/                逛吧、帖子、回复、发现、搜索、消息、我的、个人主页、网页登录
└── App/               入口与四个 tab
Resources/             Info.plist、Assets（1024 图标）
tools/verify_protocol.py  免 Xcode 的协议自检（直连服务器）
MIGRATION.md           逐项对照上游的迁移清单
PORTING.md             协议移植细节
```

## 协议

本项目只实现与贴吧服务器通信的协议，与上游共用同一套 HTTP／protobuf 接口。`tools/verify_protocol.py` 可以不依赖 Xcode、直连服务器自检各接口；App 内的「设置 → 通用 → 协议自检」跑其中四个只读接口（`frs/page`、`pb/page`、`personalized`、`searchSug`）。

## 说明

账号凭证（BDUSS／STOKEN）存在 Keychain，不写 UserDefaults；旧版本留下的明文副本会在首次启动时迁移并删除。

**本软件及源码仅供学习交流使用，严禁用于商业用途。**

## 致谢

本项目基于 [HuanCheng65/Oolong](https://github.com/HuanCheng65/Oolong) 移植；Oolong 基于 [TiebaLite](https://github.com/HuanCheng65/TiebaLite)，感谢它的所有贡献者。

随包的表情图取自贴吧客户端的同一批素材（`Resources/Emoticons/README.md` 有重新打包的方法），图标为自绘（`Resources/AppIcon/README.md`），两者都只用于显示贴吧内容，不单独分发。

+ [Starry-OvO/aiotieba: Asynchronous I/O Client for Baidu Tieba](https://github.com/Starry-OvO/aiotieba)
+ [n0099/tbclient.protobuf: 百度贴吧客户端 Protocol Buffers 定义文件合集](https://github.com/n0099/tbclient.protobuf)

## 许可

[GPL-3.0](LICENSE)

分发本程序（包括 IPA）时须同时提供源码，并保留上游版权说明。
