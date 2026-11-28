# 打 ipa 说明（自签用）

本工程是源码，必须先编译才能得到 ipa。三种走法，选一个。

## 方案 A：GitHub Actions 免费编译（没有 Mac 就用这个）

1. 在 GitHub 新建一个**私有**仓库（Public 也行）
2. 把 `MyPlayer` 整个文件夹里的内容推到仓库根目录，结构要是这样：

```
.github/workflows/build-ipa.yml
project.yml
Podfile
README.md
build_ipa.sh
MyPlayer/
  ├── Info.plist
  └── *.swift
```

3. 推上去后打开仓库 → **Actions** 标签 → 左边选 `Build unsigned IPA` → 右上 **Run workflow**
4. 等 10~15 分钟（首次要装 CocoaPods，慢）
5. 跑完点进那次运行，页面底部 **Artifacts** 下载 `MyPlayer-ipa.zip`，解压出 `MyPlayer.ipa`

> 私有仓库的 macOS runner 会消耗 Actions 时长（macOS 按 10 倍计），一次大概算 100~150 分钟额度。每月 2000 分钟够跑十几次。
> 如果 `pod install` 失败，workflow 会自动降级成不装 VLC 的版本继续编译（`continue-on-error: true`），ipa 照样出，只是 MKV 放不了。

## 方案 B：有 Mac

```bash
cd MyPlayer
./build_ipa.sh          # 自动 xcodegen → pod install → 编译 → 打包
```

得到 `MyPlayer.ipa`，直接丢给 Esign / Sideloadly。

## 方案 C：租 Mac（MacinCloud 之类）

月租几十块，远程桌面里用 Xcode 打开工程，Product → Archive → Distribute → 选 Development/Ad Hoc 导出 ipa。适合想同时调试的情况。

---

## ipa 拿到之后怎么自签

### 1. Esign / Feather / Scarlet（手机上签，最省事）

1. 把 `MyPlayer.ipa` 存到「文件」App
2. Esign 里「导入」→ 选这个 ipa
3. 签名时用自己的证书（p12 + mobileprovision），或直接用 Apple ID 签名
4. 装完要在 **设置 → 通用 → VPN与设备管理** 里信任证书

### 2. Sideloadly（电脑签）

1. 电脑装 Sideloadly，手机连 USB
2. 拖入 `MyPlayer.ipa`，填 Apple ID
3. Start，等它把 App 装进手机

### 关键点

- **免费 Apple ID 签的 App 7 天过期**，到期重签一次；付费开发者账号 1 年
- ipa 里没有 `embedded.mobileprovision`，签名工具会自己塞进去，正常现象
- Bundle ID 是 `com.example.MyPlayer`，签名工具一般会要求改成你的唯一 ID（比如 `com.你的名字.myplayer`），随便改，不影响功能
- 如果装完打开闪退，多半是证书和 Bundle ID 不匹配，重签一次

---

## 编译失败怎么办

把 GitHub Actions 里红色那一步的日志贴给我，我按报错改代码。
常见的几类：

| 报错关键词 | 原因 |
|---|---|
| `Cannot find 'XXX' in scope` | 某个文件没被 sources 收进去，或类型名写错 |
| `No such module 'MobileVLCKit'` | pod install 没成功，忽略即可（会自动降级） |
| `ambiguous` / `type of expression` | SwiftUI 视图链太长，需要拆表达式 |
| `Sendable` / `actor-isolated` 警告 | Swift 6 严格并发，改成 Swift 5 模式即可 |
