import SwiftUI

// MARK: - Emby / Jellyfin 浏览

struct EmbyBrowserView: View {
    let server: ServerConfig
    @EnvironmentObject var store: SettingsStore

    @State private var client: EmbyClient
    @State private var stack: [Node] = []
    @State private var items: [EmbyItem] = []
    @State private var isLoading = false
    @State private var loadingItemId: String?
    @State private var errorText: String?

    @State private var playing: WebDAVEntry?
    @State private var media: RemoteMedia?

    struct Node: Hashable {
        var id: String
        var name: String
    }

    init(server: ServerConfig) {
        self.server = server
        _client = State(initialValue: EmbyClient(server: server))
    }

    private var title: String { stack.last?.name ?? server.name }

    var body: some View {
        List {
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("重试") { Task { await load() } }
                }
            }

            Section {
                ForEach(items) { item in
                    Button {
                        open(item)
                    } label: {
                        EmbyRow(item: item,
                                imageURL: client.imageURL(for: item, width: 200),
                                loading: loadingItemId == item.Id)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                if !items.isEmpty { Text("\(items.count) 项") }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
            if !stack.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("上级") { stack.removeLast() }
                }
            }
        }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView("读取媒体库…")
            }
        }
        .task { await ensureLoginAndLoad() }
        .onChange(of: stack) { _, _ in
            items = []
            Task { await load() }
        }
        .fullScreenCover(item: $playing) { entry in
            PlayerView(entry: entry, server: server, siblings: [], media: media)
                .environmentObject(store)
        }
    }

    // MARK: 数据

    @MainActor private func ensureLoginAndLoad() async {
        guard items.isEmpty else { return }
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            try await client.ensureAuth()
            items = try await currentList()
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor private func load() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            items = try await currentList()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func currentList() async throws -> [EmbyItem] {
        if let node = stack.last {
            return try await client.children(of: node.id)
        } else {
            return try await client.libraries()
        }
    }

    @MainActor private func open(_ item: EmbyItem) {
        if item.isFolder {
            stack.append(Node(id: item.Id, name: item.Name))
        } else if item.isPlayable {
            Task { await play(item) }
        }
    }

    @MainActor private func play(_ item: EmbyItem) async {
        loadingItemId = item.Id
        defer { loadingItemId = nil }
        do {
            var detail = item
            if (detail.MediaSources ?? []).isEmpty {
                detail = try await client.detail(id: item.Id)
            }
            let source = detail.MediaSources?.first
            guard let url = client.streamURL(for: detail, source: source) else {
                errorText = "无法生成播放地址"
                return
            }
            let subs = remoteSubtitles(for: detail, source: source)
            media = RemoteMedia(url: url, headers: client.playbackHeaders(), subtitles: subs)
            playing = client.entry(for: detail)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func remoteSubtitles(for item: EmbyItem, source: EmbyMediaSource?) -> [RemoteSubtitle] {
        guard let streams = source?.MediaStreams else { return [] }
        return streams
            .filter { $0.isSubtitle && (($0.IsTextSubtitleStream ?? false) || ($0.IsExternal ?? false)) }
            .compactMap { stream -> RemoteSubtitle? in
                guard let url = client.subtitleURL(videoId: item.Id,
                                                   sourceId: source?.Id,
                                                   streamIndex: stream.Index) else { return nil }
                let lang = (stream.Language ?? "").lowercased()
                let zh = lang.hasPrefix("zh") || lang == "chi" || lang == "chs" || lang == "cht"
                return RemoteSubtitle(name: (zh ? "中文 · " : "") + (stream.DisplayTitle ?? "字幕 \(stream.Index)"),
                                      url: url,
                                      ext: "srt")
            }
    }
}

// MARK: - 行样式

struct EmbyRow: View {
    let item: EmbyItem
    let imageURL: URL?
    var loading: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let imageURL {
                    AsyncImage(url: imageURL) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().aspectRatio(contentMode: .fill)
                        default:
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .frame(width: 46, height: 62)
            .clipShape(RoundedRectangle(cornerRadius: 5))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName)
                    .font(.subheadline)
                    .lineLimit(2)
                Text(subtitleText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if loading {
                ProgressView()
            } else if item.isFolder {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else if item.isPlayable {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private var placeholder: some View {
        ZStack {
            Color(.secondarySystemBackground)
            Image(systemName: item.isFolder ? "folder.fill" : "film.fill")
                .foregroundStyle(.tertiary)
        }
    }

    private var subtitleText: String {
        var parts: [String] = []
        if let type = item.itemType {
            let map = ["Movie": "电影", "Series": "剧集", "Season": "季",
                       "Episode": "剧集", "BoxSet": "合集", "Folder": "文件夹"]
            parts.append(map[type] ?? type)
        }
        if item.duration > 0 {
            let m = Int(item.duration) / 60
            parts.append(m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟")
        }
        if let s = item.ParentIndexNumber, let e = item.IndexNumber {
            parts.append("第 \(s) 季 第 \(e) 集")
        }
        return parts.isEmpty ? " " : parts.joined(separator: " · ")
    }
}
