# 迁移清单（对照上游 oolong/client）

上游基线：HuanCheng65/Oolong `2373db12`（1.0.0-rc.9）。源码里「上游」对照注释
以此 commit 为准；上游再推进时先更新这一行，再逐处比对协议与行为差异。

登录与上游一致（wappass 网页登录 + BDUSS/STOKEN 回传），其余功能全量移植。

## A. 登录（与上游一致）

上游 `ui/login/LoginPage.kt` 打开
`https://wappass.baidu.com/passport?login&u=...tbwise%2Fmine`，
`LoginWebViewClient` 监听跳转到 `tieba.baidu.com/index/tbwise/` 时从 cookie 取
BDUSS / STOKEN / BAIDUID，再调 `c/s/login` 换身份与 tbs。

- [x] `WebLoginView`：WKWebView + nonPersistent 数据存储（避免"已登录"串号）
- [x] `LoginCookies`：从 cookie header 解析 BDUSS/STOKEN/BAIDUID
- [x] `c/s/login`：`bdusstoken=BDUSS|`、`stoken`、`first_login`、`channel_id`、
      `channel_uid`、`send_tb=0`，omit BDUSS，sign 不 sig
- [x] `c/s/initNickname`
- [x] `c/s/sync`：登记安装，回写 client_id / sample_id
- [x] 多账号：SessionStore 存账号列表、切换、退出

## B. 接口层（core/network 全量）

| 分组 | 接口 | 状态 |
|---|---|---|
| forum | frs/page、frs/generalTabList、getforumdetail、forumRuleDetail | ✅（frs/page、generalTabList、forumdetail 实测） |
| thread | pb/page、pb/floor、pb/picpage、post/threadstore、ueg/checkjubao、bawu/delpost、bawu/delthread | ✅（pb/page、pb/floor 实测） |
| post | post/add、post/addPollPost | ✅（需登录态） |
| agree | agree/opAgree（顶/踩/取消；帖/楼层/楼中楼） | ✅ |
| sign | forum/sign、forum/msign、forum/getforumlist | ✅ |
| like | forum/like、forum/unfavolike、forum/forumGuide | ✅ |
| store | post/addstore、post/rmstore、post/threadstore | ✅ |
| user | user/profile、feed/userpost、user/follow、user/unfollow、getUserBlackInfo、setUserBlack、profile/modify | ✅（profile 需带 friend_uid，已修正） |
| message | c/s/msg、feed/replyme、feed/atme、feed/agreeme | ✅ |
| search | searchSug、mo/q/search/{forum,thread,user} | ✅（searchSug 实测） |
| explore | excellent/personalized、concern/userlike、hotThreadList、recommend/topicList、material/{threadbang,forumbang}、hottopic/topicDetail、excellent/submitDislike、user/getDislikeList | ✅（personalized、hotThreadList、topicList 实测） |
| upload | s/uploadPicture、c/img/portrait | ✅（分块上传，需登录） |
| account | s/login、s/initNickname、s/sync、user/getuserinfo | ✅ |

### 实测记录（2026-11-29，直连 tiebac.baidu.com）

```
c/f/frs/page            error_code=0  threads=12   孙笑川 21841105
c/f/pb/page             error_code=0  posts=4
c/f/forum/getforumdetail error_code=0  name=孙笑川 members=8038496 threads=233137162
c/f/excellent/personalized error_code=0 threads=12
c/f/forum/hotThreadList error_code=0  fields=[1,2,3]
c/f/recommend/topicList error_code=0  fields=[8]
c/s/searchSug           error_code=0  fields=[1,2,4,8]
c/u/user/profile        error_code=0  (friend_uid 方式)
c/u/feed/userpost       error_code=0  post_list=6
```

## C. 界面

- [x] 逛吧（吧名输入、最近逛过、帖子列表、排序、加载更多）
- [x] 发现（推荐流 / 关注流 / 热榜 / 话题）
- [x] 搜索（联想 + 帖子/吧/用户三个原生结果页，接口 mo/q/search/*）
- [x] 消息（回复我的 / @我的 / 赞我的，未读角标）
- [x] 我的（账号、多账号切换、关注吧、收藏、退出）
- [x] 帖子页（正序/倒序/热门、只看楼主、楼中楼展开、点赞、收藏、举报、删除）
- [x] 回复（发帖、楼中楼回复）
- [x] 个人主页（资料、主题/回复列表、关注/取关）
- [x] 关注的吧（列表 + 一键签到）
- [x] 我的收藏
- [x] 图片查看器（双指缩放、双击放大、长图整图滚动、左右翻页、存相册、分享）
- [x] 图片加载缓存（内存 NSCache + 磁盘缓存，列表缩略图与查看器共用一次下载，冷启动不重下）
- [x] 视频播放（AVPlayer、进度拖动、画中画、保存到相册、封面卡片）
- [x] 设置页（浏览 / 图片与视频 / 外观 / 签到 / 存储 / 关于，共 16 项，键名对齐 SettingKeys.kt）
- [x] 吧务管理面板（删主题、删楼层，需吧务权限）

## D. 本地能力

- [x] SQLite 缓存（帖子列表与楼层，6 小时过期，设置页可清）
- [x] 图片异步加载（自定义 RemoteImageLoader + NSCache，替代 AsyncImage）
- [x] 后台签到（BGTaskScheduler，标识 oolong.client.sign，可手动触发）
- [x] 会话持久化（Keychain；旧版存在 UserDefaults 的账号在首次启动时迁移并清除）
- [x] 协议自检（设置 → 通用 → 诊断，四个只读接口，对应 tools/verify_protocol.py）
- [x] 深链（oolong:// 与 tieba://，以及 https://tieba.baidu.com/p/<tid>、/f?kw=<吧名>）
