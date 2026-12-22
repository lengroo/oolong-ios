# Oolong for iOS

An iOS port of [HuanCheng65/Oolong](https://github.com/HuanCheng65/Oolong), a third-party Baidu Tieba client (Android, Kotlin + Compose): the same Tieba HTTP/protobuf protocol, the same signing and privacy encoding, with the interface rewritten in SwiftUI. Sign-in matches upstream (Baidu passport web login with cookie hand-back).

Current version: **1.0.5 (build 48)**, iOS 16.0+, no third-party dependencies.

## Features

- **Forums**: forum search, recently visited, followed forums (horizontal cards + one-tap sign-in), thread lists (by reply time / post time / hot), pagination
- **Threads**: ascending / descending / hot order, OP-only, expandable sub-posts with tap-to-locate, like, favorite, report, delete, jump to page, long-press menu (favorite / share / copy link / dislike / report / block); optional open-newest-first by default
- **Replies**: reply to floors and sub-posts, emoticon panel, @-mentions
- **Posting**: new threads with tab (section) selection, visibility, and original/AI declaration; forum rules shown in sections
- **Drafts**: reply and thread drafts saved automatically (including un-uploaded images) and restored from the drafts box
- **Discover**: recommended feed, following feed, hot threads, topic rankings
- **Search**: suggestions + recent searches, native results for threads / forums / users, in-forum search; the search bar can sit beside the bottom bar or at the top of Home
- **Messages**: replies to me, @-mentions, likes, unread badges, and private messages (conversations, sending, read receipts, emoticons, image receiving, delete conversation)
- **Me**: profile, followed forums, favorites, blacklist, user pages (profile / threads / replies / followed forums / edit profile, including avatar change)
- **One-tap sign-in**: checks level gates and quotas first, skips already-signed forums, batch-signs the eligible ones and the rest one by one (aligned with upstream OKSigner); background sign-in supported
- **Images**: pinch/double-tap zoom, long-image scrolling, swipe paging with edge overflow, save to Photos, share
- **Video**: AVPlayer playback, scrubbing, picture in picture, save to Photos
- **Appearance**: light / dark / follow system, six accent themes + custom color, font size follows system or nine steps, floating capsule bottom bar + swipe to switch tabs
- **Settings**: appearance / browsing / posting & replies / blocking / privacy / one-tap sign-in / general, with keys aligned to upstream; General → Diagnostics has a **protocol self-check** to tell server changes apart from phone issues when a thread list comes up empty
- **Deep links**: `oolong://` and `tieba://`, plus `https://tieba.baidu.com/p/<tid>` and `/f?kw=<forum>`

## Install

Download `Oolong-1.0.5.ipa` (unsigned) from [Releases](../../releases):

- **TrollStore**: install the unsigned package directly.
- **Self-signing**: re-sign with the script in this repo, then install with your certificate + OTA:

```bash
./scripts/sign_ipa.sh Oolong-1.0.5.ipa cert.p12 <cert-password> app.mobileprovision
```

## Build from source

```bash
xcodegen generate && open Oolong.xcodeproj
```

The bundle id defaults to `oolong.client`; change it to one your certificate allows when signing.

You can also just push the repo: `.github/workflows/ios.yml` runs `xcodegen` + `xcodebuild archive` (`CODE_SIGNING_ALLOWED=NO`) on macOS and produces an unsigned `Oolong-unsigned.ipa` artifact. The `sign-ipa` job only runs on manual dispatch when the repo has the `P12_BASE64` / `P12_PASSWORD` / `PROVISION_BASE64` secrets configured; repos without a certificate still get the unsigned package and do not fail.

## Layout

```
Sources/
├── Core/Protobuf/     hand-written protobuf reader/writer (ProtoReader / ProtoWriter)
├── Core/Network/      device identity, common params, signing, privacy encoding, multipart, HTTP client, web login
├── Models/            models and response decoding
├── API/               OolongAPI (forum/thread/posting/upload), FormAPI, ProtobufAPI, AccountAPI
├── UI/                forums, threads, replies, discover, search, messages, me, user pages, web login
└── App/               entry point and the four tabs
Resources/             Info.plist, Assets (1024 icon)
tools/verify_protocol.py  protocol self-check without Xcode (talks to the server directly)
MIGRATION.md           item-by-item migration checklist against upstream
PORTING.md             protocol porting notes
```

## Protocol

This project only implements the protocol for talking to Tieba's servers, sharing the same HTTP/protobuf interface as upstream. `tools/verify_protocol.py` self-checks each endpoint directly against the server without Xcode; the in-app Settings → General → Protocol self-check runs the same set of read-only endpoints.

## Notes

Account credentials (BDUSS/STOKEN) are stored in the Keychain, not UserDefaults; plaintext copies left by older versions are migrated and deleted on first launch.

**This software and its source are for learning and exchange only; commercial use is strictly prohibited.**

## Credits

This project is a port of [HuanCheng65/Oolong](https://github.com/HuanCheng65/Oolong); Oolong is based on [TiebaLite](https://github.com/HuanCheng65/TiebaLite). Thanks to all of its contributors.

+ [Starry-OvO/aiotieba: Asynchronous I/O Client for Baidu Tieba](https://github.com/Starry-OvO/aiotieba)
+ [n0099/tbclient.protobuf: Baidu Tieba client Protocol Buffers definitions](https://github.com/n0099/tbclient.protobuf)

## License

[GPL-3.0](LICENSE)

When distributing this program (including the IPA), you must also provide the source and keep the upstream copyright notices.
