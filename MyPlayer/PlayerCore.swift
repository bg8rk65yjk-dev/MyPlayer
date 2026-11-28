import SwiftUI
import AVKit
import Combine

#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

// MARK: - 画面容器

/// AVPlayerLayer 和 VLC 的 drawable 都塞进这个 UIView，尺寸变化时同步子层
final class PlayerSurfaceView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.sublayers?.forEach { $0.frame = bounds }
    }
}

// MARK: - 播放内核（AVPlayer / VLCKit 双路）

/// 统一播放内核：
/// - 默认用 AVPlayer（MP4/MOV/HLS）
/// - 如果工程里装了 MobileVLCKit（见 Podfile），MKV/AVI/RMVB 等自动走 VLC
@MainActor
final class PlayerCore: ObservableObject {

    // 画面承载视图：AVPlayerLayer 或 VLC drawable 都塞进这里
    let surfaceView = PlayerSurfaceView()

    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying = false
    @Published var isReady = false
    @Published var errorText: String?

    @Published var cues: [SubtitleCue] = []
    @Published var subtitleText: String = ""
    @Published var danmaku: [DanmakuItem] = []

    /// 字幕延迟（秒），正数表示字幕晚出现
    var subtitleDelay: Double = 0

    /// 当前是否走 VLC
    @Published var usingVLC = false

    var onProgress: ((Double, Double) -> Void)?

    private var avPlayer: AVPlayer?
    private var avLayer: AVPlayerLayer?
    private var timeObserver: Any?
    private var itemStatusCancellable: AnyCancellable?
    private var vlcTimer: Timer?

    #if canImport(MobileVLCKit)
    private var vlcPlayer: VLCMediaPlayer?
    #endif

    init() {
        surfaceView.backgroundColor = .black
        surfaceView.clipsToBounds = true
    }

    deinit {
        if let timeObserver, let avPlayer { avPlayer.removeTimeObserver(timeObserver) }
        vlcTimer?.invalidate()
    }

    // MARK: - 是否需要 VLC

    private static let vlcOnlyExts: Set<String> = [
        "mkv", "avi", "rmvb", "rm", "flv", "wmv", "asf", "mpg", "mpeg",
        "ts", "m2ts", "mov", "vob", "iso", "webm", "ogv", "3gp", "mts"
    ]

    private func needsVLC(_ ext: String) -> Bool {
        #if canImport(MobileVLCKit)
        return Self.vlcOnlyExts.contains(ext.lowercased())
        #else
        return false
        #endif
    }

    // MARK: - 加载

    func load(url: URL, ext: String, headers: [String: String], resumeAt: Double?) {
        if needsVLC(ext) {
            loadVLC(url: url, headers: headers, resumeAt: resumeAt)
        } else {
            loadAV(url: url, headers: headers, resumeAt: resumeAt)
        }
    }

    // MARK: AVPlayer 路径

    private func loadAV(url: URL, headers: [String: String], resumeAt: Double?) {
        usingVLC = false
        tearDownVLC()

        let options: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)

        let player = AVPlayer(playerItem: item)
        self.avPlayer = player

        avLayer?.removeFromSuperlayer()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.frame = surfaceView.bounds
        surfaceView.layer.addSublayer(layer)
        avLayer = layer

        addTimeObserver(player)

        itemStatusCancellable = item.publisher(for: \.status)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                guard let self else { return }
                switch status {
                case .readyToPlay:
                    let d = item.duration.seconds
                    self.duration = d.isFinite ? d : 0
                    self.isReady = true
                    self.errorText = nil
                    if let resumeAt, resumeAt > 1, resumeAt < max(self.duration - 5, 2) {
                        player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
                    }
                    player.play()
                    self.isPlaying = true
                case .failed:
                    self.errorText = item.error?.localizedDescription ?? "无法播放该文件"
                    self.isReady = false
                default:
                    break
                }
            }
    }

    private func addTimeObserver(_ player: AVPlayer) {
        if let timeObserver, let avPlayer {
            avPlayer.removeTimeObserver(timeObserver)
        }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                let t = time.seconds.isFinite ? time.seconds : 0
                self.applyTime(t)
            }
        }
    }

    private func applyTime(_ t: Double) {
        currentTime = t
        subtitleText = SubtitleParser.text(at: t, cues: cues, delay: subtitleDelay)
    }

    // MARK: VLC 路径

    private func loadVLC(url: URL, headers: [String: String], resumeAt: Double?) {
        #if canImport(MobileVLCKit)
        usingVLC = true
        tearDownAV()

        // 清理旧 drawable
        surfaceView.subviews.forEach { $0.removeFromSuperview() }

        var vlcURL = url
        if let user = headers["X-User"], let pass = headers["X-Pass"],
           let encoded = Self.urlWithCredentials(url, user: user, pass: pass) {
            vlcURL = encoded
        }

        let player = VLCMediaPlayer()
        player.drawable = surfaceView
        let media = VLCMedia(url: vlcURL)
        if let ua = headers["User-Agent"] {
            media.addOption(":http-user-agent=\(ua)")
        }
        media.addOption(":network-caching=1500")
        player.media = media
        vlcPlayer = player

        player.play()
        isPlaying = true
        isReady = true
        errorText = nil

        vlcTimer?.invalidate()
        vlcTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let vlc = self.vlcPlayer else { return }
                let ms = Double(vlc.time.intValue)
                let total = Double((vlc.media?.length as VLCTime?)?.intValue ?? 0)
                if total > 0 { self.duration = total / 1000.0 }
                // 起播后（时间开始走）再考虑恢复进度
                if let resumeAt, resumeAt > 1, self.currentTime < 1, self.duration > resumeAt + 5 {
                    vlc.time = VLCTime(int: Int32(resumeAt * 1000))
                    self.currentTime = resumeAt
                    return
                }
                self.applyTime(ms / 1000.0)
            }
        }

        // 首帧恢复进度（媒体解析完成前 duration 为 0，稍后由 timer 补）
        if let resumeAt, resumeAt > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, let vlc = self.vlcPlayer, self.currentTime < 1 else { return }
                vlc.time = VLCTime(int: Int32(resumeAt * 1000))
                self.currentTime = resumeAt
            }
        }
        #else
        errorText = "这个格式需要 VLC 内核。请在工程里执行 pod install 安装 MobileVLCKit 后重新编译。"
        isReady = false
        #endif
    }

    private static func urlWithCredentials(_ url: URL, user: String, pass: String) -> URL? {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let u = user.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? user
        let p = pass.addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed) ?? pass
        comps?.user = u
        comps?.password = p
        return comps?.url
    }

    // MARK: - 控制

    func togglePlay() {
        if usingVLC {
            #if canImport(MobileVLCKit)
            guard let vlc = vlcPlayer else { return }
            if vlc.isPlaying { vlc.pause() } else { vlc.play() }
            isPlaying = vlc.isPlaying
            #endif
        } else {
            guard let avPlayer else { return }
            if isPlaying {
                avPlayer.pause()
                isPlaying = false
            } else {
                avPlayer.play()
                isPlaying = true
            }
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration - 0.5, 0)))
        if usingVLC {
            #if canImport(MobileVLCKit)
            vlcPlayer?.time = VLCTime(int: Int32(clamped * 1000))
            #endif
        } else {
            avPlayer?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        }
        currentTime = clamped
        subtitleText = SubtitleParser.text(at: clamped, cues: cues, delay: subtitleDelay)
    }

    func skip(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    func saveProgress() {
        onProgress?(currentTime, duration)
    }

    func setSpeed(_ rate: Float) {
        if usingVLC {
            #if canImport(MobileVLCKit)
            vlcPlayer?.rate = rate
            #endif
        } else {
            avPlayer?.rate = rate
        }
    }

    // MARK: - 清理

    private func tearDownAV() {
        if let timeObserver, let avPlayer { avPlayer.removeTimeObserver(timeObserver) }
        timeObserver = nil
        avPlayer?.pause()
        avPlayer = nil
        avLayer?.removeFromSuperlayer()
        avLayer = nil
        itemStatusCancellable?.cancel()
        itemStatusCancellable = nil
    }

    private func tearDownVLC() {
        #if canImport(MobileVLCKit)
        vlcTimer?.invalidate()
        vlcTimer = nil
        vlcPlayer?.stop()
        vlcPlayer = nil
        #endif
        surfaceView.subviews.forEach { $0.removeFromSuperview() }
    }
}

// MARK: - 画面承载

struct PlayerSurface: UIViewRepresentable {
    let view: UIView

    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

// MARK: - 弹幕层

struct DanmakuOverlay: View {
    let items: [DanmakuItem]
    let time: Double
    var fontScale: Double = 1

    private var active: [DanmakuItem] {
        items.filter { time - $0.time >= 0 && time - $0.time <= 8 }
    }

    var body: some View {
        GeometryReader { geo in
            ForEach(Array(active.enumerated()), id: \.element.id) { idx, item in
                let life = time - item.time
                let progress = min(max(life / 8.0, 0), 1)
                let lane = idx % 8
                Text(item.text)
                    .font(.system(size: 15 * fontScale, weight: .semibold))
                    .foregroundStyle(color(item.color))
                    .shadow(color: .black.opacity(0.9), radius: 1.5, x: 0.5, y: 0.5)
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: geo.size.width - progress * (geo.size.width + 240),
                            y: CGFloat(lane) * (geo.size.height * 0.06) + 12)
                    .opacity(progress > 0.98 ? 0 : 1)
            }
        }
        .allowsHitTesting(false)
        .clipped()
    }

    private func color(_ rgb: UInt32) -> Color {
        let r = Double((rgb >> 16) & 0xFF) / 255
        let g = Double((rgb >> 8) & 0xFF) / 255
        let b = Double(rgb & 0xFF) / 255
        return Color(red: r, green: g, blue: b)
    }
}
