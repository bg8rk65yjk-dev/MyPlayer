import SwiftUI

// MARK: - 资源库入口（未选服务器时展示服务器列表）

struct BrowserView: View {
    let server: ServerConfig?
    @EnvironmentObject var store: SettingsStore

    var body: some View {
        if let server {
            ServerBrowserView(server: server)
        } else {
            NavigationStack {
                Group {
                    if store.servers.isEmpty {
                        ContentUnavailableView {
                            Label("还没有服务器", systemImage: "externaldrive.badge.questionmark")
                        } description: {
                            Text("到「服务器」页添加一个 WebDAV / Alist 地址")
                        }
                    } else {
                        List(store.servers) { s in
                            NavigationLink {
                                ServerBrowserView(server: s)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "externaldrive.connected.to.line.below")
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.name).font(.headline)
                                        Text(s.baseURL).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("资源库")
            }
        }
    }
}

// MARK: - 目录浏览

struct ServerBrowserView: View {
    let server: ServerConfig
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var metaStore: MetaStore

    @State private var pathStack: [String] = []
    @State private var entries: [WebDAVEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var playing: WebDAVEntry?
    @State private var detailEntry: WebDAVEntry?
    @State private var showPosterWall = false
    @State private var scraping = false
    @State private var scrapeReport: String?

    private var currentPath: String {
        pathStack.last ?? "/"
    }

    private var title: String {
        guard let last = pathStack.last else { return server.name }
        return (last as NSString).lastPathComponent
    }

    var body: some View {
        Group {
            if server.kind.isEmbyFamily {
                EmbyBrowserView(server: server)
            } else if server.kind.isGuangYa {
                GuangYaBrowserView(server: server)
            } else {
                webdavContent
            }
        }
    }

    private var webdavContent: some View {
        List {
            if let errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("重试") { Task { await reload() } }
                }
            }

            Section {
                ForEach(entries) { e in
                    if e.isDirectory {
                        Button {
                            pathStack.append(e.path)
                        } label: {
                            EntryRow(entry: e)
                        }
                        .buttonStyle(.plain)
                    } else if e.isPlayableVideo {
                        Button {
                            playing = e
                        } label: {
                            EntryRow(entry: e, playable: true)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                detailEntry = e
                            } label: {
                                Label("影视信息", systemImage: "info.circle")
                            }
                        }
                    } else {
                        EntryRow(entry: e)
                            .opacity(0.45)
                    }
                }
            } header: {
                if !entries.isEmpty { Text("\(entries.count) 项") }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
            if !pathStack.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("上级") { pathStack.removeLast() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showPosterWall = true
                } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .disabled(entries.filter { $0.isPlayableVideo }.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await batchScrape() }
                } label: {
                    if scraping {
                        ProgressView()
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                }
                .disabled(scraping || entries.filter { $0.isPlayableVideo }.isEmpty)
            }
        }
        .overlay {
            if isLoading && entries.isEmpty {
                ProgressView("读取目录…")
            }
            if let report = scrapeReport {
                VStack {
                    Spacer()
                    Text(report)
                        .font(.footnote)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 40)
                }
                .allowsHitTesting(false)
            }
        }
        .task { await reload() }
        .onChange(of: currentPath) { _, _ in
            entries = []
            Task { await reload() }
        }
        .sheet(isPresented: $showPosterWall) {
            PosterWallView(entries: entries.filter { $0.isPlayableVideo }, server: server) { picked in
                showPosterWall = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    playing = picked
                }
            }
            .environmentObject(store)
            .environmentObject(metaStore)
        }
        .sheet(item: $detailEntry) { entry in
            MetaDetailSheet(server: server, entry: entry)
                .environmentObject(metaStore)
        }
        .fullScreenCover(item: $playing) { entry in
            PlayerView(entry: entry,
                       server: server,
                       siblings: entries)
            .environmentObject(store)
        }
    }

    @MainActor private func reload() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            let client = WebDAVClient(server: server)
            entries = try await client.list(path: currentPath)
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor private func batchScrape() async {
        scraping = true
        scrapeReport = nil
        defer { scraping = false }
        let result = await MetaStore.scrapeAll(entries: entries, server: server, store: metaStore)
        var report = "刮削完成：匹配 \(result.done)，未匹配 \(result.missed)"
        if let err = result.error { report += "；\(err)" }
        scrapeReport = report
    }
}

// MARK: - 行样式

struct EntryRow: View {
    let entry: WebDAVEntry
    var playable: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 20))
                .frame(width: 28)
                .foregroundStyle(entry.isDirectory ? Color.blue : (playable ? Color.accentColor : Color.gray))

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.subheadline)
                    .lineLimit(2)
                Text(entry.sizeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if playable {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private var iconName: String {
        if entry.isDirectory { return "folder.fill" }
        if entry.isSubtitle { return "captions.bubble" }
        if entry.isPlayableVideo { return "film.fill" }
        return "doc"
    }
}
