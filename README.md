# MyPlayer（iOS 播放器）

对标 SenPlayer 的核心链路自建版本：**WebDAV / Emby / Jellyfin 浏览 → 播放 → 字幕 → 弹幕 → 海报墙 → 记住进度**。

## 功能

| 模块 | 状态 | 说明 |
|---|---|---|
| WebDAV 浏览 | ✅ | PROPFIND 列目录、Basic 认证、https 自签证书自动信任、逐级进入 |
| 播放 | ✅ | AVPlayer（MP4/MOV/HLS）；装了 Podfile 里的 MobileVLCKit 后 MKV/AVI/RMVB/TS 自动走 VLC |
| 字幕 | ✅ | 自动匹配同目录同名文件；手动挑选；srt / vtt / ass(简版)；字号、位置、延迟可调 |
| 弹幕 | ✅ | 兼容弹弹play 接口（如自建 danmu_api），按文件名猜剧名+集数自动匹配 |
| 海报墙 | ✅ | WebDAV 目录靠 TMDB 刮削（要填 Key）；Emby 直接显示服务器自带封面 |
| 进度记忆 | ✅ | 退出存进度，再次进同一集自动续播 |
| 多服务器 | ✅ | 任意多个 WebDAV 源，测试连接 / 编辑 / 删除 |
| Emby / Jellyfin | ✅ | 登录、媒体库、电影/剧集/季/集逐级浏览、服务器海报、原生字幕轨 |
| 光鸭云盘 | ✅ | access/refresh token 登录、目录浏览、直链播放、离线下载、转存到根目录 |
| Plex | ❌ | 未接 |
| 网盘直连（115/123/阿里/百度） | ❌ | 各家私有 SDK，未接 |
| 蓝光 ISO、杜比视界、AI 超分插帧 | ❌ | 未做 |
| iCloud 多端同步、画中画、投屏、IPTV | ❌ | 未做 |

## 编译

### 1. 生成工程

```bash
brew install xcodegen
cd MyPlayer
xcodegen generate
```

### 2. 装 VLC 内核（要放 MKV 就必做）

```bash
sudo gem install cocoapods      # 没装过才需要
pod install                      # 约 300MB，慢
open MyPlayer.xcworkspace        # 以后都开 .xcworkspace
```

不装 pod 也能编译，只是 MKV 会提示「需要 VLC 内核」。代码里用 `#if canImport(MobileVLCKit)` 隔离，互不影响。

### 3. 真机安装

Xcode 选 target → Signing & Capabilities → Team 选你的 Apple ID → 连手机 Run。
免费账号签的 App **7 天过期**，到期重新 Run。

### 不想用 XcodeGen 的手动路线

1. Xcode → New Project → iOS App，名字 `MyPlayer`，Interface **SwiftUI**
2. 删掉自带的 `ContentView.swift`、`MyPlayerApp.swift`
3. 把 `MyPlayer/` 下所有 `.swift` 拖进工程（Add to target 勾选）
4. Build Settings 里 `INFOPLIST_FILE` 改成 `MyPlayer/Info.plist`，`GENERATE_INFOPLIST_FILE` 设 NO
5. 要 VLC 就把 `Podfile` 放到工程根目录，`pod install`，之后开 `.xcworkspace`

## 首次使用

1. 「服务器」页 → 添加服务器，先选类型

   **WebDAV**
   - Alist：`http://IP:5244/dav`
   - 群晖：`http://IP:5005`（开启 WebDAV 后）
   - 不要带结尾斜杠

   **Emby / Jellyfin**
   - 地址填根地址：`http://IP:8096`，不要带 `/web`
   - 账号密码就是网页版登录用的
   - 「测试连接」会自动登录并把 Token 存进配置，之后不用再登

2. 点「测试连接」，WebDAV 要看到「连接成功，根目录 N 项」、Emby 要看到「登录成功（用户名），媒体库 N 个」再保存
3. 「资源库」→ 选服务器 → 进目录 → 点视频
4. 「设置」：
   - 弹幕 API：`https://xxx.hf.space/你的TOKEN`
   - TMDB Key：themoviedb.org 注册 → Settings → API 申请 v3 Key（免费）
5. WebDAV 目录页右上角「田」图标打开海报墙；Emby 不用，列表里本来就是服务器封面

## 字幕匹配规则

同目录下按优先级：
1. 与视频完全同名（`电影.mp4` ↔ `电影.srt`）
2. 同前缀且文件名含 `zh` / `简` / `中`
3. 同前缀的任意字幕

都没有就点播放页的字幕按钮手动选。

## 弹幕匹配规则

从文件名解析剧名和集数（支持 `S01E02`、`第08集`、`EP08`），去掉 `[1080p]`、`4K`、`HDR`、`BluRay`、年份等噪声后去搜索。匹配不准就改名，或者用干净的剧名去搜。

## 代码结构

```
MyPlayer/
├── project.yml          # XcodeGen 配置
├── Podfile              # 可选：MobileVLCKit
├── README.md
└── MyPlayer/
    ├── Info.plist
    ├── MyPlayerApp.swift     # 入口 + Tab
    ├── Models.swift
    ├── SettingsStore.swift   # 服务器/设置/进度持久化
    ├── WebDAVClient.swift    # PROPFIND + 认证 + 自签证书
    ├── BrowserView.swift     # 目录浏览 + 海报墙入口（按类型分发）
    ├── EmbyClient.swift      # Emby/Jellyfin 登录、列表、直连、字幕
    ├── EmbyBrowserView.swift # Emby 媒体库浏览
    ├── GuangYaClient.swift   # 光鸭云盘 API（登录/列表/直链/离线/转存）
    ├── GuangYaBrowserView.swift # 光鸭云盘浏览 + 离线任务
    ├── PosterWallView.swift  # 海报网格
    ├── TMDBClient.swift      # TMDB 查询 + 海报缓存
    ├── ServerListView.swift  # 服务器增删改 + 测试
    ├── SettingsView.swift    # 弹幕/TMDB/字幕样式
    ├── SubtitleParser.swift  # srt/vtt/ass
    ├── DanmakuClient.swift   # 弹弹play 兼容
    ├── PlayerCore.swift      # 播放内核（AVPlayer / VLC 双路）+ 弹幕层
    └── PlayerView.swift      # 播放界面
```

## 播 Emby 的技术细节

- 播放走 `Videos/{id}/stream?static=true` 原码流，不转码，清晰度不打折；MKV 靠 VLC 内核，MP4 走 AVPlayer
- 字幕走 `Videos/{id}/{sourceId}/Subtitles/{index}/Stream.srt`，内嵌字幕轨也会被服务器抽成 srt；默认自动挑第一条中文
- 进度按条目 Id 记，同一个账号在别的设备看过的进度不会同步（Emby 自己的进度接口还没接）

## 下一步可加

1. Emby 双向进度同步（`/Sessions/Playing` 上报 + 读取 UserData.PlayedPercentage）
2. Emby 继续观看 / 最近添加 首页
3. 海报墙增量加载：滑到底再请求，避免一次性打 TMDB
4. 剧集聚合：同一剧的多集折叠成一张卡
5. 双击快进、上下滑调亮度/音量等手势
6. 画中画（AVPlayer 路径可直接开，VLC 路径需要额外处理）
