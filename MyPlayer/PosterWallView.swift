import SwiftUI

// MARK: - 海报墙

struct PosterWallView: View {
    let entries: [WebDAVEntry]
    let server: ServerConfig
    let onPlay: (WebDAVEntry) -> Void

    @EnvironmentObject var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                if store.tmdbKey.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("还没有填 TMDB API Key")
                            .font(.headline)
                        Text("到「设置 → 海报墙」填入 TMDB 的 API Key（v3），即可自动刮削海报。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 80)
                    .padding(.horizontal, 24)
                }

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(entries) { e in
                        Button {
                            onPlay(e)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                PosterThumb(title: TitleGuesser.parse(e.name).title)
                                    .aspectRatio(2/3, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Text(e.name)
                                    .font(.caption2)
                                    .lineLimit(2)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .navigationTitle("海报墙")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 单张海报

struct PosterThumb: View {
    let title: String

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.white.opacity(0.08))

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if failed {
                VStack(spacing: 6) {
                    Image(systemName: "film")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .padding(.horizontal, 4)
                }
            } else {
                ProgressView()
            }
        }
        .clipped()
        .task(id: title) { await load() }
    }

    private func load() async {
        guard !title.isEmpty else { failed = true; return }
        guard let found = await TMDBClient.shared.posterPath(title: title),
              let url = TMDBClient.imageURL(found.path) else {
            failed = true
            return
        }
        if let img = await PosterCache.shared.image(urlString: url.absoluteString) {
            image = img
        } else {
            failed = true
        }
    }
}
