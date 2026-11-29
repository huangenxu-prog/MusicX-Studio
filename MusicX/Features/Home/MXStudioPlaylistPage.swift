import SwiftUI

/// A separate editorial destination for browsing real, playable collections.
/// The selected tab changes only the catalog query, never the playback engine.
struct MXStudioPlaylistPage: View {
    let serverItems: [StudioItem]
    let fallbackPlaylists: [MusicPlaylist]
    let onOpenTheme: (String, String, String) -> Void
    let onOpenStudio: (StudioItem) -> Void
    let onOpenPlaylist: (MusicPlaylist) -> Void

    private enum Category: String, CaseIterable {
        case recommended = "推荐"
        case mood = "心情"
        case scene = "场景"
        case era = "年代"
        case genre = "风格"

        var keywords: [String] {
            switch self {
            case .recommended: []
            case .mood: ["治愈", "深夜情歌"]
            case .scene: ["驾车听歌", "工作学习"]
            case .era: ["90年代华语金曲", "经典粤语"]
            case .genre: ["民谣", "流行音乐"]
            }
        }

        var feature: (title: String, subtitle: String, asset: String, keyword: String) {
            switch self {
            case .recommended: ("那些年，我们听过的歌", "在熟悉的旋律中，重温旧日时光。", "studio_featured_daily", "经典老歌")
            case .mood: ("留一点温柔给自己", "用旋律陪伴每一种心情。", "studio_featured_favorites", "治愈")
            case .scene: ("路上的每一段旋律", "让音乐陪你走过日常。", "studio_scene_drive", "驾车听歌")
            case .era: ("属于我们的黄金年代", "寻找记忆里的华语经典。", "studio_featured_memories", "90年代华语金曲")
            case .genre: ("听见不同的声音", "从熟悉的风格出发，探索更多音乐。", "studio_category_instrumental", "民谣")
            }
        }

        var heading: String {
            switch self {
            case .recommended: "为你精选的音乐合集"
            case .mood: "心情歌单"
            case .scene: "场景歌单"
            case .era: "年代歌单"
            case .genre: "音乐风格"
            }
        }
    }

    private enum Entry: Identifiable {
        case studio(StudioItem)
        case platform(MusicPlaylist)

        var id: String {
            switch self {
            case .studio(let item): "studio-" + item.id
            case .platform(let playlist): playlist.id
            }
        }
        var title: String {
            switch self {
            case .studio(let item): item.title
            case .platform(let playlist): playlist.name
            }
        }
        var artwork: URL? {
            switch self {
            case .studio(let item): item.artworkURL
            case .platform(let playlist): playlist.artworkURL
            }
        }
        var subtitle: String {
            switch self {
            case .studio: "MusicX Studio 推荐"
            case .platform(let playlist):
                if let count = playlist.trackCount, count > 0 {
                    playlist.source.displayName + " · " + String(count) + " 首"
                } else {
                    playlist.source.displayName
                }
            }
        }
    }

    @State private var selected = Category.recommended
    @State private var cached: [Category: [MusicPlaylist]] = [:]
    @State private var failures: Set<Category> = []
    @State private var loadingCategory: Category?
    @State private var requestID = UUID()
    private let inset: CGFloat = 20

    private var entries: [Entry] {
        var all: [Entry] = []
        if selected == .recommended {
            all += serverItems.filter { $0.kind == "playlist" }.map { .studio($0) }
        }
        all += (cached[selected] ?? []).map { .platform($0) }
        if selected == .recommended {
            all += fallbackPlaylists.map { .platform($0) }
        }
        var names = Set<String>()
        var ids = Set<String>()
        return all.filter { item in
            let name = item.title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                          locale: .current).filter { $0.isLetter || $0.isNumber }
            guard !name.isEmpty, !names.contains(name), !ids.contains(item.id) else { return false }
            names.insert(name)
            ids.insert(item.id)
            return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("歌单").font(.system(size: 36, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, inset).padding(.top, 12).padding(.bottom, 14)
            categoryBar
            ScrollViewReader { reader in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 25) {
                        Color.clear.frame(height: 0).id("playlist-top")
                        VStack(alignment: .leading, spacing: 13) {
                            Text("本期精选").font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
                            featuredCard
                        }
                        VStack(alignment: .leading, spacing: 14) {
                            Text(selected.heading)
                                .font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
                            if !entries.isEmpty {
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top),
                                                    GridItem(.flexible(), spacing: 14, alignment: .top)],
                                          spacing: 22) {
                                    ForEach(entries) { entry in playlistCard(entry) }
                                }
                            } else if loadingCategory == selected || !failures.contains(selected) {
                                ProgressView("正在加载歌单")
                                    .tint(.gray).frame(maxWidth: .infinity, minHeight: 120)
                            } else {
                                VStack(spacing: 12) {
                                    Text("暂时没有可展示的歌单")
                                        .font(.system(size: 14)).foregroundStyle(.gray)
                                    Button("重新加载") { Task { await load(selected, force: true) } }
                                        .font(.system(size: 14, weight: .medium)).foregroundStyle(.blue)
                                }.frame(maxWidth: .infinity, minHeight: 120)
                            }
                        }
                    }.padding(.horizontal, inset).padding(.top, 6).padding(.bottom, 28)
                }
                .refreshable { await load(selected, force: true) }
                .onChange(of: selected) { _, _ in reader.scrollTo("playlist-top", anchor: .top) }
            }
        }
        .background(Color.white)
        .environment(\.colorScheme, .light)
        .task(id: selected) { await load(selected) }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(Category.allCases, id: \.self) { category in
                    Button {
                        selected = category
                    } label: {
                        Text(category.rawValue).font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(selected == category ? Color.white : .black)
                            .padding(.horizontal, 19).frame(height: 37)
                            .background(selected == category ? Color.black : Color(uiColor: .systemGray6), in: Capsule())
                    }.buttonStyle(.plain)
                        .accessibilityAddTraits(selected == category ? .isSelected : [])
                }
            }.padding(.horizontal, inset)
        }.padding(.bottom, 11)
    }

    private var featuredCard: some View {
        let theme = selected.feature
        return Button {
            onOpenTheme(theme.title, theme.asset, theme.keyword)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                GeometryReader { proxy in
                    HomeArtwork(name: theme.asset)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .overlay(alignment: .bottom) {
                            LinearGradient(colors: [.clear, Color(red: 0.11, green: 0.14, blue: 0.17)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: proxy.size.height * 0.30)
                        }
                }.aspectRatio(16.0 / 9.0, contentMode: .fit)
                VStack(alignment: .leading, spacing: 7) {
                    Text("MusicX Studio 精选")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.68))
                    Text(theme.title).font(.system(size: 23, weight: .bold)).foregroundStyle(.white)
                        .lineLimit(2)
                    Text(theme.subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.80))
                    HStack(spacing: 4) {
                        Text("探索主题歌单").font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }.foregroundStyle(.white.opacity(0.82)).padding(.top, 5)
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 17).padding(.top, 7).padding(.bottom, 19)
            }.background(Color(red: 0.11, green: 0.14, blue: 0.17))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }

    private func playlistCard(_ entry: Entry) -> some View {
        Button {
            switch entry {
            case .studio(let item): onOpenStudio(item)
            case .platform(let playlist): onOpenPlaylist(playlist)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { proxy in
                    MXStudioRemoteCover(url: entry.artwork, symbol: "music.note.list")
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }.aspectRatio(1, contentMode: .fit)
                Text(entry.title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.black).lineLimit(2, reservesSpace: true)
                    .padding(.top, 2)
                Text(entry.subtitle).font(.system(size: 12)).foregroundStyle(.gray).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(.plain).accessibilityLabel(entry.title)
    }

    @MainActor private func load(_ category: Category, force: Bool = false) async {
        let id = UUID()
        requestID = id
        loadingCategory = category
        failures.remove(category)
        defer { if requestID == id { loadingCategory = nil } }
        let key = "studio-playlists-v1|" + category.rawValue
        let saved: MusicCatalogStore.Snapshot<[MusicPlaylist]>? = await MusicCatalogStore.shared.snapshot(for: key)
        guard !Task.isCancelled, requestID == id else { return }
        if let saved, !saved.value.isEmpty {
            cached[category] = saved.value
            if !force && !saved.needsRefresh { return }
        }
        do {
            let engine = MusicCatalogSearchEngine()
            let fresh: [MusicPlaylist]
            if category == .recommended {
                fresh = try await engine.featuredPlaylists(count: 30, forceRefresh: force)
            } else {
                // Each query uses the existing dual-platform playlist provider.
                let keywords = category.keywords
                async let first: [MusicPlaylist]? = try? await engine.searchPlaylists(keyword: keywords[0], count: 14)
                async let second: [MusicPlaylist]? = try? await engine.searchPlaylists(keyword: keywords[1], count: 14)
                let a = (await first) ?? []
                let b = (await second) ?? []
                var merged: [MusicPlaylist] = []
                for index in 0..<max(a.count, b.count) {
                    if index < a.count { merged.append(a[index]) }
                    if index < b.count { merged.append(b[index]) }
                }
                var seen = Set<String>()
                fresh = merged.filter { seen.insert($0.id).inserted }
            }
            guard !Task.isCancelled, requestID == id else { return }
            if fresh.isEmpty { failures.insert(category); return }
            cached[category] = fresh
            await MusicCatalogStore.shared.save(fresh, for: key, refreshAfter: 6 * 60 * 60)
        } catch {
            guard !Task.isCancelled, requestID == id else { return }
            failures.insert(category)
        }
    }
}
