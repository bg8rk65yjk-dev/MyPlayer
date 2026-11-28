import SwiftUI
import AVKit

// MARK: - 远端直连信息（Emby / Jellyfin）

struct RemoteSubtitle: Identifiable {
    let id = UUID()
    var name: String
    var url: URL
    var ext: String
}

struct RemoteMedia {
    var url: URL
    var headers: [String: String] = [:]
    var subtitles: [RemoteSubtitle] = []
}

struct PlayerView: View {
    let entry: WebDAVEntry
    let server: ServerConfig
    let siblings: [WebDAVEntry]
    /// Emby / Jellyfin 的直连信息；WebDAV 走 nil
    let media: RemoteMedia?

    @EnvironmentObject var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    @StateObject private var core = PlayerCore()

    @State private var showControls = true
    @State private var showSubtitlePicker = false
    @State private var subtitleName: String?
    @State private var danmakuHint: String?
    @State private var loadingDanmaku = false
    @State private var dragValue: Double?

    private let client: WebDAVClient

    init(entry: WebDAVEntry,
         server: ServerConfig,
         siblings: [WebDAVEntry],
         media: RemoteMedia? = nil) {
        self.entry = entry
        self.server = server
        self.siblings = siblings
        self.media = media
        self.client = WebDAVClient(server: server)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PlayerSurface(view: core.surfaceView)
                .ignoresSafeArea()

            // 弹幕
            if store.danmakuEnabled && !core.danmaku.isEmpty {
                DanmakuOverlay(items: core.danmaku, time: core.currentTime)
                    .padding(.top, 10)
                    .ignoresSafeArea(edges: .top)
            }

            // 字幕
            if !core.subtitleText.isEmpty {
                VStack {
                    Spacer()
                    Text(core.subtitleText)
                        .font(.system(size: store.subtitleFontSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.32))
                        .cornerRadius(6)
                        .padding(.bottom, store.subtitleBottomInset)
                }
                .allowsHitTesting(false)
            }

            // 状态与错误
            if let err = core.errorText {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(err).multilineTextAlignment(.center).font(.subheadline)
                    Text("提示：iOS 原生播放器不支持 MKV / AVI / ISO 等封装，参考「设置 → 关于播放格式」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("返回") { close() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(28)
                .background(.ultraThinMaterial)
                .cornerRadius(16)
                .padding(30)
            } else if !core.isReady {
                ProgressView("正在打开…")
                    .tint(.white)
                    .foregroundStyle(.white)
            }

            if showControls { controlsLayer }
        }
        .statusBarHidden()
        .onAppear(perform: start)
        .onDisappear { core.saveProgress() }
        .sheet(isPresented: $showSubtitlePicker) {
            if let media {
                RemoteSubtitlePicker(subtitles: media.subtitles) { picked in
                    Task { await loadRemoteSubtitle(picked) }
                }
            } else {
                SubtitlePicker(siblings: siblings, client: client) { picked in
                    Task { await loadSubtitle(picked) }
                }
            }
        }
    }

    // MARK: 控制层

    private var controlsLayer: some View {
        VStack {
            HStack {
                Button { close() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                Spacer()
                VStack(spacing: 2) {
                    Text(entry.name)
                        .font(.caption)
                        .lineLimit(1)
                    if let subtitleName {
                        Text("字幕：\(subtitleName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { store.danmakuEnabled.toggle() } label: {
                    Image(systemName: store.danmakuEnabled ? "text.bubble.fill" : "text.bubble")
                        .font(.headline)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()

            if let danmakuHint {
                Text(danmakuHint)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 6)
            }

            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Text(timeText(dragValue ?? core.currentTime))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 48, alignment: .leading)

                    Slider(value: Binding(
                        get: { dragValue ?? core.currentTime },
                        set: { dragValue = $0 }
                    ), in: 0...max(core.duration, 1), onEditingChanged: { editing in
                        if !editing, let v = dragValue {
                            core.seek(to: v)
                            dragValue = nil
                        }
                    })
                    .tint(.white)

                    Text(timeText(core.duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(width: 48, alignment: .trailing)
                }

                HStack(spacing: 30) {
                    Button { core.skip(-10) } label: {
                        Image(systemName: "gobackward.10").font(.title2)
                    }
                    Button { core.togglePlay() } label: {
                        Image(systemName: core.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 30))
                    }
                    Button { core.skip(10) } label: {
                        Image(systemName: "goforward.10").font(.title2)
                    }
                    Spacer()
                    Button { showSubtitlePicker = true } label: {
                        Image(systemName: "captions.bubble").font(.title3)
                    }
                    Button { Task { await matchDanmaku() } } label: {
                        if loadingDanmaku {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "text.bubble").font(.title3)
                        }
                    }
                }
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.55)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
        .onTapGesture { withAnimation { showControls.toggle() } }
        .transition(.opacity)
    }

    // MARK: 启动

    @MainActor private func start() {
        core.subtitleDelay = store.subtitleDelay
        let key = "\(server.id.uuidString)\(entry.path)"
        let record = store.record(for: key)
        core.onProgress = { pos, dur in
            guard dur > 0, pos > 0 else { return }
            store.saveRecord(key: key, position: pos, duration: dur)
        }

        if let media {
            core.load(url: media.url,
                      ext: entry.fileExtension,
                      headers: media.headers,
                      resumeAt: record?.position)
            if let zh = media.subtitles.first(where: { $0.name.hasPrefix("中文") }) ?? media.subtitles.first {
                Task { await loadRemoteSubtitle(zh) }
            }
            return
        }

        guard let url = client.url(for: entry.path) else {
            core.errorText = "路径无法转换为 URL"
            return
        }
        core.load(url: url,
                  ext: entry.fileExtension,
                  headers: client.playbackHeaders(),
                  resumeAt: record?.position)

        // 自动匹配同名字幕
        if let match = bestSubtitleMatch() {
            Task { await loadSubtitle(match) }
        }
    }

    @MainActor private func loadRemoteSubtitle(_ sub: RemoteSubtitle) async {
        do {
            let text = try await EmbyClient(server: server).fetchSubtitleText(sub.url)
            let cues = SubtitleParser.parse(text: text, ext: sub.ext)
            core.cues = cues
            subtitleName = sub.name
        } catch {
            subtitleName = "字幕加载失败"
        }
    }

    @MainActor private func close() {
        core.saveProgress()
        dismiss()
    }

    // MARK: 字幕

    private func bestSubtitleMatch() -> WebDAVEntry? {
        let base = ((entry.name as NSString).lastPathComponent as NSString).deletingPathExtension
        let candidates = siblings.filter { $0.isSubtitle }
        guard !candidates.isEmpty else { return nil }

        // 同目录、同文件名优先；其次是带中文/简体的
        if let exact = candidates.first(where: {
            (($0.name as NSString).deletingPathExtension) == base
        }) {
            return exact
        }
        let samePrefix = candidates.filter {
            (($0.name as NSString).deletingPathExtension).hasPrefix(base)
        }
        if let zh = samePrefix.first(where: {
            $0.name.lowercased().contains("zh") || $0.name.contains("简") || $0.name.contains("中")
        }) {
            return zh
        }
        return samePrefix.first
    }

    @MainActor private func loadSubtitle(_ item: WebDAVEntry) async {
        do {
            let text = try await client.fetchText(path: item.path)
            let cues = SubtitleParser.parse(text: text, ext: item.fileExtension)
            await MainActor.run {
                core.cues = cues
                subtitleName = item.name
            }
        } catch {
            await MainActor.run { subtitleName = "字幕加载失败" }
        }
    }

    // MARK: 弹幕

    @MainActor private func matchDanmaku() async {
        let api = store.danmakuAPI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !api.isEmpty else {
            danmakuHint = "请先在设置里填写弹幕 API 地址"
            return
        }

        loadingDanmaku = true
        danmakuHint = "正在匹配弹幕…"
        defer { Task { @MainActor in loadingDanmaku = false } }

        let guess = TitleGuesser.parse(entry.name)
        do {
            let client = DanmakuClient(base: api)
            let items = try await client.fetch(title: guess.title, episode: guess.episode)
            await MainActor.run {
                core.danmaku = items
                loadingDanmaku = false
                danmakuHint = items.isEmpty
                    ? "没匹配到「\(guess.title)」的弹幕"
                    : "已加载 \(items.count) 条弹幕（\(guess.title)）"
            }
        } catch {
            await MainActor.run {
                loadingDanmaku = false
                danmakuHint = "弹幕接口失败：\(error.localizedDescription)"
            }
        }
    }

    private func timeText(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - 字幕选择

struct SubtitlePicker: View {
    let siblings: [WebDAVEntry]
    let client: WebDAVClient
    let onPick: (WebDAVEntry) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if siblings.filter({ $0.isSubtitle }).isEmpty {
                    Text("这个文件夹里没有字幕文件")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(siblings.filter { $0.isSubtitle }) { item in
                        Button {
                            onPick(item)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).font(.subheadline)
                                Text(item.sizeText).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 远端字幕选择

struct RemoteSubtitlePicker: View {
    let subtitles: [RemoteSubtitle]
    let onPick: (RemoteSubtitle) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if subtitles.isEmpty {
                    Text("这个视频没有可用的字幕轨")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(subtitles) { sub in
                        Button {
                            onPick(sub)
                            dismiss()
                        } label: {
                            Text(sub.name).font(.subheadline)
                        }
                    }
                }
            }
            .navigationTitle("选择字幕")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 标题 / 集数猜测

enum TitleGuesser {
    static func parse(_ fileName: String) -> (title: String, episode: Int?) {
        var name = (fileName as NSString).deletingPathExtension
        var episode: Int?

        // S01E02
        if let r = name.range(of: #"[Ss]\d{1,2}[Ee]\d{1,4}"#, options: .regularExpression) {
            let token = String(name[r])
            let numStr = token.uppercased().components(separatedBy: "E").last ?? ""
            episode = Int(numStr)
            name.removeSubrange(r)
        } else if let r = name.range(of: #"第\s?(\d{1,4})\s?[集话話]"#, options: .regularExpression) {
            let token = String(name[r])
            let digits = token.filter { $0.isNumber }
            episode = Int(digits)
            name.removeSubrange(r)
        } else if let r = name.range(of: #"\bEP?\d{1,4}\b"#, options: [.regularExpression, .caseInsensitive]) {
            let digits = String(name[r]).filter { $0.isNumber }
            episode = Int(digits)
            name.removeSubrange(r)
        }

        // 去掉方括号、画质、编码、年份等噪声
        name = name
            .replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\([^\)]*\)"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(2160p|1080p|720p|480p|4K|8K|HDR|HDR10|DV|BluRay|WEB-DL|WEBRip|HEVC|H264|H265|x264|x265|AAC|DTS|REMUX)\b"#,
                                  with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\b(19|20)\d{2}\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[._\-]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        return (name, episode)
    }
}
