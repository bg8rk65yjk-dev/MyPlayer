import SwiftUI

// MARK: - 海报墙

struct PosterWallView: View {
    let entries: [WebDAVEntry]
    let server: ServerConfig
    let onPlay: (WebDAVEntry) -> Void

    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var metaStore: MetaStore
    @Environment(\.dismiss) private var dismiss

    @State private var detailEntry: WebDAVEntry?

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
                        Text("到「设置 → 海报墙」填入 TMDB 的 API Key（v3），即可自动刮削海报；也可以长按影片手动换海报。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 80)
                    .padding(.horizontal, 24)
                }

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(entries) { e in
                        let meta = metaStore.meta(for: server, entry: e)
                        Button {
                            onPlay(e)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                AsyncPoster(meta: meta)
                                    .aspectRatio(2/3, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                Text(meta?.title ?? e.name)
                                    .font(.caption2)
                                    .lineLimit(2)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                detailEntry = e
                            } label: {
                                Label("影视信息 / 编辑", systemImage: "info.circle")
                            }
                        }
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
            .sheet(item: $detailEntry) { entry in
                MetaDetailSheet(server: server, entry: entry)
                    .environmentObject(metaStore)
            }
        }
    }
}
