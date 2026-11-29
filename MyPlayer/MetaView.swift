import SwiftUI
import PhotosUI

// MARK: - 影视信息 / 刮削 / 手动编辑

struct MetaDetailSheet: View {
    let server: ServerConfig
    let entry: WebDAVEntry

    @EnvironmentObject var metaStore: MetaStore
    @Environment(\.dismiss) private var dismiss

    @State private var meta: MediaMeta?
    @State private var loading = false
    @State private var scrapeHint: String?
    @State private var showEdit = false
    @State private var showResults = false
    @State private var searchQuery = ""

    @State private var posterImage: UIImage?
    @State private var backdropImage: UIImage?

    @State private var posterPicker: PhotosPickerItem?
    @State private var backdropPicker: PhotosPickerItem?
    @State private var guessedEpisode: Int?

    private var key: String { MetaStore.makeKey(server: server, entry: entry) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    backdropBlock

                    HStack(alignment: .top, spacing: 14) {
                        posterBlock
                        infoBlock
                    }

                    if !(meta?.overview ?? "").isEmpty {
                        overviewBlock
                    }

                    actionsBlock
                }
                .padding(16)
            }
            .navigationTitle("影视信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if let cached = metaStore.meta(for: server, entry: entry) {
                    meta = cached
                    refreshImages()
                } else {
                    let guess = TitleGuesser.parse(entry.name)
                    searchQuery = guess.title
                    guessedEpisode = guess.episode
                    Task { await scrape(query: guess.title) }
                }
            }
            .sheet(isPresented: $showEdit) {
                MetaEditSheet(meta: $meta, onSave: { incoming in
                    var saved = incoming
                    saved.id = key
                    saved.editedManually = true
                    metaStore.save(saved)
                    meta = saved
                    refreshImages()
                })
                .environmentObject(metaStore)
            }
            .sheet(isPresented: $showResults) {
                MetaResultsSheet(query: $searchQuery) { candidate in
                    var m = candidate
                    m.id = key
                    metaStore.save(m)
                    meta = m
                    refreshImages()
                }
                .environmentObject(metaStore)
            }
            .onChange(of: posterPicker) { _, item in
                Task { await loadPicker(item, role: "poster") }
            }
            .onChange(of: backdropPicker) { _, item in
                Task { await loadPicker(item, role: "backdrop") }
            }
        }
    }

    // MARK: 区块

    private var backdropBlock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.08))
                .frame(height: 150)
            if let backdropImage {
                Image(uiImage: backdropImage)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var posterBlock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.08))
                .frame(width: 110, height: 160)
            if let posterImage {
                Image(uiImage: posterImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 110, height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "film")
                        .foregroundStyle(.secondary)
                    Text(meta?.title ?? entry.name)
                        .font(.system(size: 9))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 6)
                }
            }
        }
    }

    private var infoBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(meta?.title ?? entry.name)
                .font(.headline)
                .lineLimit(3)

            if let original = meta?.originalTitle, !original.isEmpty, original != meta?.title {
                Text(original)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                if let year = meta?.year, !year.isEmpty {
                    Text(year)
                }
                if let ep = meta?.episodeText {
                    Text(ep)
                }
                if let rating = meta?.ratingText {
                    Label(rating, systemImage: "star.fill")
                        .foregroundStyle(.yellow)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let genres = meta?.genreText, !genres.isEmpty {
                Text(genres)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if loading {
                ProgressView("刮削中…")
                    .font(.caption2)
            }
            if let hint = scrapeHint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var overviewBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简介").font(.subheadline.bold())
            Text(meta?.overview ?? "")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var actionsBlock: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    showResults = true
                } label: {
                    Label("重新刮削", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)

                Button {
                    showEdit = true
                } label: {
                    Label("编辑信息", systemImage: "pencil")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: $posterPicker, matching: .images) {
                    Label("更换海报", systemImage: "photo")
                }
                .buttonStyle(.bordered)

                PhotosPicker(selection: $backdropPicker, matching: .images) {
                    Label("更换背景", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 10) {
                Button(role: .destructive) {
                    metaStore.clearPoster(key: key)
                    meta?.posterFile = nil
                    refreshImages()
                } label: {
                    Label("恢复默认海报", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)

                Button(role: .destructive) {
                    metaStore.clearBackdrop(key: key)
                    meta?.backdropFile = nil
                    refreshImages()
                } label: {
                    Label("恢复背景", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: 逻辑

    private func refreshImages() {
        if let m = meta {
            posterImage = metaStore.loadImage(fileName: m.posterFile)
            backdropImage = metaStore.loadImage(fileName: m.backdropFile)
            if posterImage == nil, let p = m.posterPath, let url = TMDBClient.imageURL(p) {
                Task { posterImage = await PosterCache.shared.image(urlString: url.absoluteString) }
            }
            if backdropImage == nil, let b = m.backdropPath, let url = TMDBClient.imageURL(b, width: 780) {
                Task { backdropImage = await PosterCache.shared.image(urlString: url.absoluteString) }
            }
        } else {
            posterImage = nil
            backdropImage = nil
        }
    }

    private func scrape(query: String) async {
        loading = true
        scrapeHint = nil
        defer { loading = false }
        do {
            guard let found = try await TMDBClient.shared.searchMeta(query: query) else {
                scrapeHint = "没匹配到，可手动编辑或换关键词重搜"
                return
            }
            var m = found
            m.id = key
            m.episode = guessedEpisode
            metaStore.save(m)
            meta = m
            refreshImages()
        } catch {
            scrapeHint = "刮削失败：\(error.localizedDescription)"
        }
    }

    private func loadPicker(_ item: PhotosPickerItem?, role: String) async {
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let img = UIImage(data: data) else { return }
        let fileName = metaStore.saveImage(img, role: role)
        guard var m = meta else { return }
        if role == "poster" {
            m.posterFile = fileName
            m.posterPath = nil
        } else {
            m.backdropFile = fileName
            m.backdropPath = nil
        }
        m.editedManually = true
        metaStore.save(m)
        meta = m
        refreshImages()
    }
}

// MARK: - 手动编辑表单

struct MetaEditSheet: View {
    @Binding var meta: MediaMeta?
    let onSave: (MediaMeta) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var originalTitle = ""
    @State private var year = ""
    @State private var rating = ""
    @State private var genres = ""
    @State private var overview = ""
    @State private var episode = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("片名", text: $title)
                    TextField("原名（可选）", text: $originalTitle)
                    TextField("年份，例如 2024", text: $year)
                        .keyboardType(.numberPad)
                    TextField("集数（剧集填写）", text: $episode)
                        .keyboardType(.numberPad)
                    TextField("评分，例如 8.5", text: $rating)
                        .keyboardType(.decimalPad)
                    TextField("类型，用 / 分隔，例如 剧情 / 悬疑", text: $genres)
                } header: {
                    Text("基本信息")
                }

                Section {
                    TextEditor(text: $overview)
                        .frame(minHeight: 120)
                } header: {
                    Text("简介")
                }
            }
            .navigationTitle("编辑影视信息")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard let m = meta else { return }
                title = m.title
                originalTitle = m.originalTitle
                year = m.year
                rating = m.ratingText ?? ""
                genres = m.genreText
                overview = m.overview
                episode = m.episode.map { String($0) } ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var saved = meta ?? MediaMeta(id: UUID().uuidString, title: title)
                        saved.title = title
                        saved.originalTitle = originalTitle
                        saved.year = year
                        saved.rating = Double(rating.replacingOccurrences(of: " ", with: ""))
                        saved.genres = genres
                            .components(separatedBy: "/")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        saved.overview = overview
                        saved.episode = Int(episode.replacingOccurrences(of: " ", with: ""))
                        onSave(saved)
                        dismiss()
                    }
                    .disabled(title.isEmpty)
                }
            }
        }
    }
}

// MARK: - 刮削候选挑选

struct MetaResultsSheet: View {
    @Binding var query: String
    let onPick: (MediaMeta) -> Void

    @EnvironmentObject var metaStore: MetaStore
    @Environment(\.dismiss) private var dismiss

    @State private var results: [MediaMeta] = []
    @State private var searching = false
    @State private var searchError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("搜索片名 / 原名", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await search() } }
                }

                if searching {
                    HStack { ProgressView(); Text("搜索中…") }
                } else if let err = searchError {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                } else if results.isEmpty {
                    Text("没有候选结果").foregroundStyle(.secondary)
                } else {
                    ForEach(results) { item in
                        Button {
                            onPick(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                AsyncPoster(meta: item)
                                    .frame(width: 54, height: 80)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).font(.subheadline).lineLimit(2)
                                    Text([item.year, item.ratingText].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("选择匹配结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("搜索") { Task { await search() } }
                }
            }
            .task { await search() }
        }
    }

    private func search() async {
        searching = true
        searchError = nil
        defer { searching = false }
        do {
            results = try await TMDBClient.shared.searchResults(query: query)
        } catch {
            searchError = error.localizedDescription
            results = []
        }
    }
}

// MARK: - 复用海报缩略图（优先本地自定义，其次 TMDB）

struct AsyncPoster: View {
    let meta: MediaMeta?

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.white.opacity(0.08))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: meta?.id) { await load() }
    }

    private func load() async {
        guard let m = meta else { return }
        if let f = m.posterFile, let img = MetaStore.shared.loadImage(fileName: f) {
            image = img
            return
        }
        if let p = m.posterPath, let url = TMDBClient.imageURL(p) {
            image = await PosterCache.shared.image(urlString: url.absoluteString)
        }
    }
}
