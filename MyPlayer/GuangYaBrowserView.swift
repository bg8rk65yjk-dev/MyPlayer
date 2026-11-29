import SwiftUI

// MARK: - 光鸭云盘浏览

struct GuangYaBrowserView: View {
    let server: ServerConfig
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var metaStore: MetaStore

    @State private var client: GuangYaClient
    @State private var stack: [Node] = []
    @State private var entries: [WebDAVEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var playing: WebDAVEntry?
    @State private var detailEntry: WebDAVEntry?
    @State private var media: RemoteMedia?

    @State private var showOffline = false
    @State private var showTasks = false
    @State private var tasks: [GuangYaTask] = []
    @State private var offlineLink = ""
    @State private var offlineName = ""
    @State private var offlineBusy = false
    @State private var toast: String?
    @State private var scraping = false

    struct Node: Hashable {
        var id: String
        var name: String
    }

    init(server: ServerConfig) {
        self.server = server
        _client = State(initialValue: GuangYaClient(server: server))
    }

    private var title: String { stack.last?.name ?? server.name }

    var body: some View {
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
                            stack.append(Node(id: e.path, name: e.name))
                        } label: {
                            EntryRow(entry: e)
                        }
                        .buttonStyle(.plain)
                    } else if e.isPlayableVideo {
                        Button {
                            Task { await play(e) }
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
                            Button { Task { await copyToRoot(e) } } label: {
                                Label("转存到根目录", systemImage: "folder.badge.plus")
                            }
                        }
                    } else {
                        EntryRow(entry: e)
                            .opacity(0.45)
                            .contextMenu {
                                Button { Task { await copyToRoot(e) } } label: {
                                    Label("转存到根目录", systemImage: "folder.badge.plus")
                                }
                            }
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
                } label: { Image(systemName: "arrow.clockwise") }
                .disabled(isLoading)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showTasks = true; Task { await loadTasks() } } label: {
                    Image(systemName: "arrow.down.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showOffline = true } label: {
                    Image(systemName: "plus.circle")
                }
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
            if !stack.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("上级") { stack.removeLast() }
                }
            }
        }
        .overlay {
            if isLoading && entries.isEmpty { ProgressView("读取网盘…") }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 40)
                }
                .allowsHitTesting(false)
            }
        }
        .task {
            client.onTokensUpdate = { persistTokens(access: $0, refresh: $1) }
            await reload()
        }
        .onChange(of: stack) { _, _ in
            entries = []
            Task { await reload() }
        }
        .sheet(isPresented: $showOffline) {
            offlineSheet
        }
        .sheet(isPresented: $showTasks) {
            tasksSheet
        }
        .fullScreenCover(item: $playing) { entry in
            PlayerView(entry: entry, server: server, siblings: [], media: media)
                .environmentObject(store)
        }
        .sheet(item: $detailEntry) { entry in
            MetaDetailSheet(server: server, entry: entry)
                .environmentObject(metaStore)
        }
    }

    // MARK: 数据

    @MainActor private func reload() async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            let pid = stack.last?.id ?? ""
            entries = try await client.list(parentId: pid)
        } catch {
            errorText = error.localizedDescription
        }
    }

    @MainActor private func batchScrape() async {
        scraping = true
        defer { scraping = false }
        let result = await MetaStore.scrapeAll(entries: entries, server: server, store: metaStore)
        var report = "刮削完成：匹配 \(result.done)，未匹配 \(result.missed)"
        if let err = result.error { report += "；\(err)" }
        toast = report
    }

    private func persistTokens(access: String, refresh: String) {
        guard let idx = store.servers.firstIndex(where: { $0.id == server.id }) else { return }
        store.servers[idx].token = access
        store.servers[idx].refreshToken = refresh
        store.servers[idx].deviceId = client.deviceId
    }

    @MainActor private func play(_ entry: WebDAVEntry) async {
        guard let fid = entry.itemId else { return }
        do {
            let url = try await client.downloadURL(fileId: fid)
            media = RemoteMedia(url: url, headers: [:], subtitles: [])
            playing = entry
        } catch {
            toast = error.localizedDescription
        }
    }

    @MainActor private func copyToRoot(_ entry: WebDAVEntry) async {
        guard let fid = entry.itemId else { return }
        do {
            try await client.copyToRoot(fileId: fid)
            toast = "已转存到根目录"
        } catch {
            toast = error.localizedDescription
        }
    }

    @MainActor private func loadTasks() async {
        do {
            tasks = try await client.offlineTasks()
        } catch {
            toast = error.localizedDescription
        }
    }

    @MainActor private func submitOffline() async {
        let link = offlineLink.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty else { toast = "请粘贴链接"; return }
        offlineBusy = true
        defer { offlineBusy = false }
        do {
            try await client.offlineAdd(link: link, name: offlineName.trimmingCharacters(in: .whitespaces))
            toast = "已提交离线任务"
            showOffline = false
            offlineLink = ""
            offlineName = ""
            await loadTasks()
        } catch {
            toast = error.localizedDescription
        }
    }

    // MARK: 子界面

    private var offlineSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("磁力 / ed2k / 迅雷 / http 链接", text: $offlineLink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("保存文件名（可选）", text: $offlineName)
                } header: {
                    Text("离线下载")
                } footer: {
                    Text("任务提交后在「下载任务」里看进度；解析失败一般是链接本身已失效。")
                        .font(.caption2)
                }
            }
            .navigationTitle("添加离线任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showOffline = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(offlineBusy ? "提交中…" : "提交") { Task { await submitOffline() } }
                        .disabled(offlineBusy)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var tasksSheet: some View {
        NavigationStack {
            List {
                if tasks.isEmpty {
                    Text("暂无离线任务").foregroundStyle(.secondary)
                } else {
                    ForEach(tasks) { t in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.fileName).font(.subheadline).lineLimit(2)
                            HStack {
                                Text(t.statusText).font(.caption2).foregroundStyle(.secondary)
                                if let p = t.progress, p > 0 {
                                    Text(" \(p)%").font(.caption2).foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { tasks[$0].id }
                        Task {
                            try? await client.offlineDelete(taskIds: ids)
                            await loadTasks()
                        }
                    }
                }
            }
            .navigationTitle("下载任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showTasks = false }
                }
            }
        }
    }
}
