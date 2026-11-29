import SwiftUI
import UIKit

// MusicX warm-light skin. The classic dark views and all playback/data services
// remain separate; these components are presentation only.
enum MXLight {
    static let background = Color.white
    static let ink = Color(red: 27/255, green: 26/255, blue: 23/255)
    static let muted = Color(red: 117/255, green: 111/255, blue: 101/255)
    static let teal = Color(red: 47/255, green: 93/255, blue: 98/255)
    static let red = Color(red: 217/255, green: 72/255, blue: 43/255)
    static let ochre = Color(red: 233/255, green: 180/255, blue: 76/255)
    static let line = Color(red: 230/255, green: 224/255, blue: 213/255)
    static let paper = Color(red: 255/255, green: 254/255, blue: 252/255)
    static let cream = Color(red: 236/255, green: 228/255, blue: 214/255)
    static let coal = Color(red: 59/255, green: 58/255, blue: 54/255)
    static let pink = Color(red: 242/255, green: 184/255, blue: 166/255)
    static let lightTeal = Color(red: 224/255, green: 233/255, blue: 231/255)
    static let headingMuted = Color(red: 107/255, green: 101/255, blue: 92/255)
    static let shadow = ink.opacity(0.075)
}

struct MXLightTrack: Identifiable {
    let id: Int
    let title: String
    let artist: String
    let album: String
    let artworkURL: URL?
    var duration: TimeInterval? = nil
    var source: MusicSource? = nil
}

struct MXLightCollection: Identifiable {
    let id: String
    let name: String
    let count: Int?
    let artworkURL: URL?
    var source: MusicSource? = nil
}

// The twelve fallback covers recreate the shapes in index.html (art c1...c12).
// Actual QQ/NetEase cover images always take precedence over geometric art.
struct MXLightArtwork: View {
    let url: URL?
    var size: CGFloat = 54
    var variant: Int = 0

    private var pattern: Int { ((variant % 12) + 12) % 12 + 1 }
    private var base: Color {
        switch pattern {
        case 1, 6, 12: MXLight.teal
        case 2, 8: MXLight.red
        case 3, 10: MXLight.coal
        case 4, 7: MXLight.ochre
        case 5, 11: MXLight.pink
        default: MXLight.cream
        }
    }

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        geometric
                    }
                }
            } else {
                geometric
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: max(7, size * 0.105),
                                    style: .continuous))
    }

    private var geometric: some View {
        GeometryReader { proxy in
            let n = proxy.size.width
            ZStack {
                base
                switch pattern {
                case 1:
                    Circle().fill(MXLight.ochre).frame(width: n * 0.63, height: n * 0.63)
                case 2:
                    Rectangle().fill(MXLight.background).frame(height: n / 3)
                case 3:
                    Circle().stroke(MXLight.ochre, lineWidth: max(3, n * 0.09))
                        .frame(width: n * 0.55, height: n * 0.55)
                case 4:
                    Circle().fill(MXLight.teal).frame(width: n * 0.54)
                        .offset(x: n * 0.41, y: n * 0.41)
                case 5:
                    Circle().fill(MXLight.red).frame(width: n * 0.42)
                case 6:
                    Circle().fill(MXLight.red).frame(width: n * 0.85)
                        .offset(x: n * 0.51, y: -n * 0.46)
                    Circle().fill(MXLight.ochre).frame(width: n * 0.60)
                        .offset(x: -n * 0.51, y: n * 0.49)
                case 7:
                    Rectangle().fill(MXLight.pink).frame(height: n * 0.34)
                case 8:
                    Circle().stroke(MXLight.ochre, lineWidth: max(3, n * 0.09))
                        .frame(width: n * 0.50)
                case 9:
                    Circle().fill(MXLight.teal).frame(width: n * 0.90)
                        .offset(y: n * 0.48)
                case 10:
                    Rectangle().fill(MXLight.pink).frame(width: n * 0.36, height: n * 1.5)
                        .rotationEffect(.degrees(45))
                case 11:
                    Circle().fill(MXLight.ochre).frame(width: n * 0.70)
                        .offset(x: -n * 0.45, y: -n * 0.45)
                default:
                    Rectangle().fill(MXLight.cream).frame(width: n * 1.2, height: n * 0.32)
                        .rotationEffect(.degrees(-24)).offset(y: n * 0.20)
                }
            }
            .frame(width: n, height: n)
            .clipped()
        }
    }
}

struct MXLightSectionTitle: View {
    let title: String
    var onMore: (() -> Void)? = nil
    var moreLabel = "查看全部"

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .tracking(1.9)
                .foregroundStyle(MXLight.headingMuted)
            Spacer()
            if let onMore {
                Button(action: onMore) {
                    HStack(spacing: 3) {
                        Text(moreLabel)
                        Image(systemName: "chevron.right").font(.system(size: 10))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(MXLight.muted)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct MXLightTrackRow: View {
    let track: MXLightTrack
    let index: Int
    let onPlay: () -> Void
    var onFavorite: (() -> Void)? = nil
    var favorite = false
    var isCurrent = false
    var isPlaying = false

    private var durationText: String? {
        guard let seconds = track.duration, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    MXLightArtwork(url: track.artworkURL, size: 48, variant: index)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(MXLight.ink)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(MXLight.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            HStack(spacing: 6) {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MXLight.red)
                        .accessibilityLabel(isPlaying ? "正在播放" : "当前歌曲已暂停")
                }
                if let durationText {
                    Text(durationText)
                        .font(.system(size: 12))
                        .foregroundStyle(MXLight.muted)
                        .monospacedDigit()
                }
            }
            Menu {
                Button("播放", systemImage: "play.fill", action: onPlay)
                if let onFavorite {
                    Button(favorite ? "取消收藏" : "收藏歌曲",
                           systemImage: favorite ? "heart.slash" : "heart",
                           action: onFavorite)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(MXLight.muted)
                    .frame(width: 28, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多操作：\(track.title)")
        }
        .padding(.vertical, 6)
    }
}

// Home-only presentation components. Real server artwork and existing actions remain authoritative.
struct MXStudioHomeTitle: View {
    let title: String
    var subtitle: String? = nil
    var onMore: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(Color.black)
            if let subtitle {
                Text(subtitle).font(.system(size: 15)).foregroundStyle(Color.gray)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

struct MXStudioHomeHero: View {
    let onOpen: (MXStudioFeatured) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            MXStudioHomeTitle(title: "专属精选推荐")
                .padding(.horizontal, MXStudioEditorialMetrics.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: MXStudioEditorialMetrics.spacing) {
                    ForEach(MXStudioFeatured.allCases) { item in
                        Button { onOpen(item) } label: {
                            let width = MXStudioEditorialMetrics.heroWidth
                            ZStack(alignment: .bottomLeading) {
                                HomeArtwork(name: item.asset)
                                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("专属精选").font(.system(size: 12))
                                    Text(item.title).font(.system(size: 20, weight: .bold))
                                    Text(item.subtitle).font(.system(size: 13)).lineLimit(2)
                                }.foregroundStyle(.white).padding(16).padding(.bottom, 6)
                            }
                            .overlay(alignment: .topTrailing) {
                                Text("MusicX Studio").font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white).padding(10)
                            }
                            .frame(width: width, height: width * 4 / 3)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }.buttonStyle(.plain).accessibilityLabel(item.title)
                    }
                }.padding(.horizontal, MXStudioEditorialMetrics.inset)
            }
        }
    }
}

struct MXStudioHomeSongs: View {
    let title: String
    let songs: [MXLightTrack]
    let onMore: () -> Void
    let onSong: (Int) -> Void
    var body: some View {
        MXStudioEditorialShelf(title: title, onMore: onMore) { width in
            if songs.isEmpty {
                Text("暂无可展示的歌曲").font(.system(size: 13)).foregroundStyle(.secondary)
                    .frame(width: width * 2, height: 70, alignment: .leading)
            } else {
                ForEach(songs.prefix(12)) { track in
                    Button { onSong(track.id) } label: {
                        MXStudioEditorialTile(title: track.title, subtitle: track.artist, width: width) {
                            MXStudioRemoteCover(url: track.artworkURL)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct MXStudioHomeChrome: View {
    let selectedTab: String
    let onTab: (String) -> Void
    let now: MXLightTrack?
    let isPlaying: Bool
    let isResolving: Bool
    let onPlayer: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void
    var collapsed = false
    var onExpand: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    private var ink: Color { scheme == .dark ? .white : .black }
    private var muted: Color { scheme == .dark ? .white.opacity(0.72) : .gray }
    private var selectedColor: Color { .blue }
    private var symbol: String {
        switch selectedTab {
        case "歌单": "music.note"
        case "音乐库": "music.note.list"
        default: "house.fill"
        }
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if collapsed, let now {
                HStack(spacing: 10) {
                    Button(action: onExpand) {
                        Image(systemName: symbol).font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(selectedColor).frame(width: 52, height: 52)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }.buttonStyle(.plain).accessibilityLabel("展开导航")
                    player(now, compact: true)
                    searchButton(size: 52)
                }.padding(.horizontal, 18)
            } else {
                VStack(spacing: 8) {
                    if let now {
                        player(now, compact: false).padding(.horizontal, 18)
                    }
                    HStack(spacing: 12) {
                        HStack(spacing: 0) {
                            tab("首页", symbol: "house.fill")
                            tab("歌单", symbol: "music.note")
                            tab("音乐库", symbol: "music.note.list")
                        }.padding(3).frame(maxWidth: .infinity).frame(height: 56)
                            .glassEffect(.regular.interactive(), in: .capsule)
                        searchButton(size: 56)
                    }.padding(.horizontal, 18)
                }
            }
        }.padding(.bottom, 3)
    }

    private func player(_ now: MXLightTrack, compact: Bool) -> some View {
        HStack(spacing: 6) {
            Button(action: onPlayer) {
                HStack(spacing: 8) {
                    MXLightArtwork(url: now.artworkURL, size: compact ? 38 : 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(now.title).font(.system(size: compact ? 13 : 15, weight: .semibold)).lineLimit(1)
                        Text(now.artist).font(.system(size: compact ? 11 : 13)).foregroundStyle(muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: onPlayPause) {
                Group {
                    if isResolving { ProgressView() }
                    else { Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: compact ? 20 : 23, weight: .semibold)) }
                }.frame(width: compact ? 30 : 36, height: 44)
            }.buttonStyle(.plain).accessibilityLabel(isPlaying ? "暂停" : "播放")
            if !compact {
                Button(action: onNext) {
                    Image(systemName: "forward.fill").font(.system(size: 23, weight: .semibold))
                        .frame(width: 36, height: 44)
                }.buttonStyle(.plain).accessibilityLabel("下一首")
            }
        }.foregroundStyle(ink)
            .padding(.horizontal, compact ? 9 : 14).frame(height: compact ? 52 : 62)
            .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func searchButton(size: CGFloat) -> some View {
        Button { onTab("搜索") } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 25, weight: .medium))
                .foregroundStyle(selectedTab == "搜索" ? selectedColor : ink)
                .frame(width: size, height: size)
                .glassEffect(.regular.interactive(), in: .circle)
        }.buttonStyle(.plain).accessibilityLabel("搜索")
    }

    private func tab(_ name: String, symbol: String) -> some View {
        Button { onTab(name) } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                Text(name).font(.system(size: 11, weight: .medium))
            }.foregroundStyle(selectedTab == name ? selectedColor : ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if selectedTab == name { Capsule().fill(ink.opacity(0.08)) }
                }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selectedTab == name ? .isSelected : [])
    }
}

struct MXLightSearch: View {
    @Binding var searchText: String
    @FocusState.Binding var searchFieldFocused: Bool
    let songs: [MXLightTrack]
    let qqSongs: [MXLightTrack]
    let neteaseSongs: [MXLightTrack]
    let qqError: String?
    let neteaseError: String?
    let playlists: [MXLightCollection]
    let currentTrackID: Int?
    let isPlaying: Bool
    let isLoading: Bool
    let onScene: (MXStudioCover) -> Void
    let onSong: (Int, String) -> Void
    let isFavorite: (Int) -> Bool
    let onFavorite: (Int) -> Void
    let onAlbum: (String, String) -> Void
    let onArtist: (String) -> Void
    let onPlaylist: (String) -> Void
    @State private var selectedSource = "全部来源"
    @State private var showAllSongs = false
    @State private var showSearchHistory = false
    @State private var confirmClearHistory = false
    @AppStorage("musicx.searchHistory.v1") private var searchHistoryJSON = "[]"

    private var history: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(searchHistoryJSON.utf8))) ?? []
    }

    private var sourceError: String? {
        switch selectedSource {
        case "QQ 音乐": qqError
        case "网易云": neteaseError
        default: nil
        }
    }

    private var visibleSongs: [MXLightTrack] {
        switch selectedSource {
        case "QQ 音乐": qqSongs
        case "网易云": neteaseSongs
        default: songs
        }
    }
    private var visiblePlaylists: [MXLightCollection] {
        switch selectedSource {
        case "QQ 音乐": playlists.filter { $0.source == .qq }
        case "网易云": playlists.filter { $0.source == .netease }
        default: playlists
        }
    }
    private var artists: [MXLightTrack] {
        var seen = Set<String>()
        return visibleSongs.filter { !$0.artist.isEmpty && seen.insert($0.artist).inserted }
    }
    private var albums: [MXLightTrack] {
        var seen = Set<String>()
        return visibleSongs.filter {
            !$0.album.isEmpty && seen.insert($0.album + "|" + $0.artist).inserted
        }
    }

    private var keyword: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let inset: CGFloat = 20
    private let secondaryInk = Color.gray

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if !keyword.isEmpty { sourceSelector }
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    if keyword.isEmpty {
                        if !history.isEmpty { recentSearches }
                        categorySection
                        if !searchFieldFocused { suggestions }
                    } else {
                        results
                    }
                }
                .padding(.horizontal, inset)
                .padding(.top, 20)
                .padding(.bottom, searchFieldFocused ? 24 : 156)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.white.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .sheet(isPresented: $showSearchHistory) {
            searchHistorySheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.light)
        }
        .onChange(of: searchText) { _, _ in showAllSongs = false }
        .onChange(of: selectedSource) { _, _ in showAllSongs = false }
        .onDisappear { searchFieldFocused = false }
    }

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("搜索").font(.system(size: 36, weight: .bold)).foregroundStyle(.black)
                Spacer()
                Button {
                    searchFieldFocused = false
                    showSearchHistory = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(.black).frame(width: 44, height: 44)
                        .glassEffect(.regular.interactive(), in: .circle)
                }.buttonStyle(.plain).accessibilityLabel("搜索历史")
            }
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18, weight: .medium)).foregroundStyle(secondaryInk)
                    TextField("歌曲、歌手、专辑、歌单", text: $searchText)
                        .font(.system(size: 16)).foregroundStyle(.black).tint(.blue)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .focused($searchFieldFocused)
                        .onSubmit {
                            saveHistory(searchText)
                            searchFieldFocused = false
                        }
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 17)).foregroundStyle(secondaryInk)
                                .frame(width: 28, height: 40)
                        }.buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 13).frame(height: 48)
                .background(Color(uiColor: .systemGray6), in: Capsule())
                if searchFieldFocused {
                    Button("取消") { searchFieldFocused = false }
                        .font(.system(size: 15, weight: .medium)).foregroundStyle(.blue)
                        .fixedSize().buttonStyle(.plain)
                }
            }
        }.padding(.horizontal, inset).padding(.top, 12).padding(.bottom, 8)
    }

    private var sourceSelector: some View {
        HStack(spacing: 8) {
            ForEach(["全部来源", "QQ 音乐", "网易云"], id: \.self) { name in
                Button {
                    selectedSource = name
                } label: {
                    Text(name).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selectedSource == name ? .blue : .black)
                        .frame(maxWidth: .infinity).frame(height: 35)
                        .background(selectedSource == name ? Color.blue.opacity(0.10) : Color(uiColor: .systemGray6), in: Capsule())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(selectedSource == name ? .isSelected : [])
            }
        }.padding(.horizontal, inset).padding(.top, 5).padding(.bottom, 6)
    }

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("最近搜索").font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
                Spacer()
                Button("查看全部") {
                    searchFieldFocused = false
                    showSearchHistory = true
                }.font(.system(size: 14, weight: .medium)).foregroundStyle(.blue)
            }
            ForEach(history.prefix(4), id: \.self) { term in
                HStack(spacing: 8) {
                    Button { chooseTerm(term) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock").foregroundStyle(secondaryInk)
                            Text(term).foregroundStyle(.black).lineLimit(1)
                            Spacer(minLength: 0)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { removeHistory(term) } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                            .foregroundStyle(secondaryInk).frame(width: 36, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("删除历史：\(term)")
                }
                Divider().opacity(0.5).padding(.leading, 30)
            }
        }
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("音乐分类").font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(MXStudioCover.categories) { cover in
                    Button {
                        searchFieldFocused = false
                        onScene(cover)
                    } label: {
                        GeometryReader { proxy in
                            ZStack(alignment: .bottomLeading) {
                                HomeArtwork(name: cover.asset)
                                LinearGradient(colors: [.clear, .black.opacity(0.60)], startPoint: .center, endPoint: .bottom)
                                Text(cover.title).font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(.white).padding(12)
                            }.frame(width: proxy.size.width, height: proxy.size.height)
                                .clipped().clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }.aspectRatio(1.55, contentMode: .fit)
                    }.buttonStyle(.plain).accessibilityLabel(cover.title)
                }
            }
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("搜索建议").font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
            ForEach(["周杰伦", "陈奕迅", "晴天", "夜曲", "后来"], id: \.self) { term in
                Button { chooseTerm(term) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").foregroundStyle(secondaryInk)
                        Text(term).foregroundStyle(.black)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.system(size: 13)).foregroundStyle(secondaryInk)
                    }.frame(minHeight: 37).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func chooseTerm(_ term: String) {
        saveHistory(term)
        searchText = term
        searchFieldFocused = false
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 24) {
            if isLoading && visibleSongs.isEmpty && visiblePlaylists.isEmpty {
                ProgressView("正在搜索").tint(.gray).frame(maxWidth: .infinity, minHeight: 100)
            }
            if !visibleSongs.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        resultTitle("歌曲")
                        Spacer()
                        if visibleSongs.count > 4 {
                            Button(showAllSongs ? "收起" : "查看全部") {
                                showAllSongs.toggle()
                            }.font(.system(size: 14, weight: .medium)).foregroundStyle(.blue)
                        }
                    }.padding(.bottom, 6)
                    ForEach(showAllSongs ? visibleSongs : Array(visibleSongs.prefix(4))) { song in
                        searchSongRow(song)
                    }
                }
            }
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    resultTitle("歌手").padding(.bottom, 6)
                    ForEach(Array(artists.prefix(5))) { track in
                        resultRow(title: track.artist, subtitle: "歌手", url: nil, circle: true) {
                            saveHistory(searchText)
                            searchFieldFocused = false
                            onArtist(track.artist)
                        }
                    }
                }
            }
            if !albums.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    resultTitle("专辑").padding(.bottom, 6)
                    ForEach(Array(albums.prefix(5))) { track in
                        resultRow(title: track.album, subtitle: track.artist, url: track.artworkURL) {
                            saveHistory(searchText)
                            searchFieldFocused = false
                            onAlbum(track.album, track.artist)
                        }
                    }
                }
            }
            if !visiblePlaylists.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    resultTitle("歌单").padding(.bottom, 6)
                    ForEach(Array(visiblePlaylists.prefix(5))) { item in
                        resultRow(title: item.name, subtitle: item.count.map { "\($0) 首" } ?? "歌单", url: item.artworkURL) {
                            saveHistory(searchText)
                            searchFieldFocused = false
                            onPlaylist(item.id)
                        }
                    }
                }
            }
            if !isLoading && visibleSongs.isEmpty && visiblePlaylists.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 34, weight: .light))
                    Text(sourceError == nil ? "暂时没有搜索结果" : "当前来源搜索失败")
                        .font(.system(size: 16, weight: .medium))
                    if sourceError == nil { Text("试试其他关键词或切换来源").font(.system(size: 13)) }
                }.foregroundStyle(secondaryInk).frame(maxWidth: .infinity, minHeight: 150)
            }
        }
    }

    private func resultTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 23, weight: .bold)).foregroundStyle(.black)
    }

    private func searchSongRow(_ song: MXLightTrack) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    saveHistory(searchText)
                    searchFieldFocused = false
                    onSong(song.id, selectedSource)
                } label: {
                    HStack(spacing: 12) {
                        MXStudioRemoteCover(url: song.artworkURL)
                            .frame(width: 52, height: 52).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(song.title).font(.system(size: 16, weight: .medium)).foregroundStyle(.black).lineLimit(1)
                            Text(song.artist).font(.system(size: 13)).foregroundStyle(secondaryInk).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if song.id == currentTrackID {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .font(.system(size: 14)).foregroundStyle(.blue)
                }
                if let src = song.source {
                    Text(src == .qq ? "QQ" : src == .netease ? "网易云" : src.displayName)
                        .font(.system(size: 11)).foregroundStyle(secondaryInk).lineLimit(1)
                }
                Menu {
                    Button("播放", systemImage: "play.fill") {
                        saveHistory(searchText)
                        searchFieldFocused = false
                        onSong(song.id, selectedSource)
                    }
                    Button(isFavorite(song.id) ? "取消收藏" : "收藏歌曲",
                           systemImage: isFavorite(song.id) ? "heart.slash" : "heart") { onFavorite(song.id) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.black).frame(width: 32, height: 44)
                }.accessibilityLabel("更多操作：\(song.title)")
            }.padding(.vertical, 5)
            Divider().opacity(0.55).padding(.leading, 64)
        }
    }

    private func resultRow(title: String, subtitle: String, url: URL?, circle: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                MXStudioRemoteCover(url: url, symbol: circle ? "person.fill" : "music.note")
                    .frame(width: 52, height: 52).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: circle ? 26 : 6))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(.black).lineLimit(1)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(secondaryInk).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(secondaryInk)
            }.padding(.vertical, 5).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var searchHistorySheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if history.isEmpty {
                        Text("暂无搜索记录")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.gray)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    } else {
                        ForEach(history, id: \.self) { term in
                            HStack(spacing: 12) {
                                Button {
                                    saveHistory(term)
                                    searchText = term
                                    showSearchHistory = false
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .foregroundStyle(Color.gray)
                                        Text(term)
                                            .foregroundStyle(Color.black)
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 53)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button { removeHistory(term) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.gray)
                                        .frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("删除历史：\(term)")
                            }
                            Color.gray.opacity(0.20).frame(height: 0.5)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .background(Color.white)
            .navigationTitle("搜索历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !history.isEmpty {
                        Button("清空") { confirmClearHistory = true }
                            .foregroundStyle(Color.blue)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSearchHistory = false }
                        .foregroundStyle(Color.blue)
                }
            }
            .confirmationDialog("清空全部搜索历史？",
                                isPresented: $confirmClearHistory,
                                titleVisibility: .visible) {
                Button("清空历史", role: .destructive) { searchHistoryJSON = "[]" }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func saveHistory(_ raw: String) {
        let keyword = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        var terms = history
        terms.removeAll { $0.caseInsensitiveCompare(keyword) == .orderedSame }
        terms.insert(keyword, at: 0)
        if let encoded = try? JSONEncoder().encode(Array(terms.prefix(30))),
           let text = String(data: encoded, encoding: .utf8) {
            searchHistoryJSON = text
        }
    }

    private func removeHistory(_ keyword: String) {
        let remaining = history.filter { $0 != keyword }
        if let data = try? JSONEncoder().encode(remaining),
           let text = String(data: data, encoding: .utf8) {
            searchHistoryJSON = text
        }
    }
}

struct MXLightLibrary: View {
    @Binding var segment: String
    let recent: [MXLightTrack]
    let favorites: [MXLightTrack]
    let playlists: [MXLightCollection]
    let currentTrackID: Int?
    let isPlaying: Bool
    let onSong: (Int, String) -> Void
    let onFavorite: (Int) -> Void
    let onPlaylist: (String) -> Void
    let onImport: () -> Void
    let onSettings: () -> Void

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("音乐库")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(MXLight.ink)
                        Text("所有喜欢的音乐，都在这里")
                            .font(.system(size: 13))
                            .foregroundStyle(MXLight.muted)
                    }
                    Spacer()
                    Button(action: onSettings) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 22)).frame(width: 40, height: 40)
                    }
                }
                .foregroundStyle(MXLight.ink)
                .padding(.bottom, 23)

                VStack(spacing: 0) {
                    shortcut("最近播放", icon: "clock", count: recent.count, value: "recent")
                    MXLight.line.frame(height: 0.5)
                    shortcut("收藏歌曲", icon: "heart", count: favorites.count, value: "favorites")
                    MXLight.line.frame(height: 0.5)
                    shortcut("我的歌单", icon: "list.bullet", count: playlists.count, value: "playlists")
                }
                .padding(.horizontal, 15)
                .background(MXLight.paper, in: RoundedRectangle(cornerRadius: 18))

                HStack {
                    MXLightSectionTitle(title: segment == "playlists" ? "我的歌单"
                                        : segment == "recent" ? "最近播放" : "收藏歌曲")
                    Spacer()
                    if segment != "playlists" {
                        Button("返回歌单") { segment = "playlists" }
                            .font(.system(size: 12)).foregroundStyle(MXLight.muted)
                    } else {
                        Button(action: onImport) {
                            Label("导入", systemImage: "plus").font(.system(size: 12))
                                .foregroundStyle(MXLight.red)
                        }
                    }
                }
                .padding(.top, 27)
                .padding(.bottom, 14)

                if segment == "playlists" {
                    if playlists.isEmpty {
                        Button(action: onImport) {
                            Label("导入 QQ 音乐或网易云歌单", systemImage: "plus")
                                .font(.system(size: 14))
                                .foregroundStyle(MXLight.teal)
                                .frame(maxWidth: .infinity, minHeight: 100)
                                .background(MXLight.cream, in: RoundedRectangle(cornerRadius: 18))
                        }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                            GridItem(.flexible(), spacing: 14)], spacing: 16) {
                            ForEach(Array(playlists.enumerated()), id: \.element.id) { index, item in
                                Button { onPlaylist(item.id) } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        GeometryReader { proxy in
                                            MXLightArtwork(url: item.artworkURL,
                                                           size: proxy.size.width, variant: index)
                                        }
                                        .aspectRatio(1, contentMode: .fit)
                                        Text(item.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(MXLight.ink).lineLimit(2)
                                        Text("\(item.source?.displayName ?? "歌单") · \(item.count ?? 0) 首")
                                            .font(.system(size: 12))
                                            .foregroundStyle(MXLight.muted).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    let visible = segment == "favorites" ? favorites : recent
                    if visible.isEmpty {
                        Text("这里还没有音乐")
                            .font(.system(size: 14)).foregroundStyle(MXLight.muted)
                            .padding(.vertical, 26)
                    } else {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { i, track in
                            MXLightTrackRow(track: track, index: i,
                                            onPlay: { onSong(track.id, segment) },
                                            onFavorite: { onFavorite(track.id) },
                                            favorite: favorites.contains { $0.id == track.id },
                                            isCurrent: track.id == currentTrackID,
                                            isPlaying: isPlaying)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 30)
        }
        .background(MXLight.background)
    }

    private func shortcut(_ title: String, icon: String, count: Int, value: String) -> some View {
        Button { segment = value } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(value == "favorites" ? MXLight.red : MXLight.muted)
                    .frame(width: 34, height: 34)
                    .background(MXLight.cream, in: Circle())
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(MXLight.ink)
                Spacer()
                Text("\(count) 首")
                    .font(.system(size: 12))
                    .foregroundStyle(MXLight.muted)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13))
                    .foregroundStyle(MXLight.muted)
            }
            .frame(height: 57)
        }.buttonStyle(.plain)
    }
}

/// Reused by both the main tabs and every light-themed detail route.
struct MXLightMiniPlayer: View {
    let now: MXLightTrack
    let isPlaying: Bool
    let isResolving: Bool
    let onPlayer: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void

    var body: some View {
        // A full-width hit target sits beneath the two transport buttons.
        // Tapping the empty middle area opens the player; the two controls
        // still receive their own taps and do not trigger the player sheet.
        ZStack(alignment: .trailing) {
            Button(action: onPlayer) {
                HStack(spacing: 10) {
                    MXLightArtwork(url: now.artworkURL, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(now.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(MXLight.ink).lineLimit(1)
                        Text(now.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(MXLight.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 11)
                .padding(.trailing, 100)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开播放器：\(now.title)")

            HStack(spacing: 8) {
                Button(action: onPlayPause) {
                    Group {
                        if isResolving { ProgressView().tint(MXLight.teal) }
                        else { Image(systemName: isPlaying ? "pause.fill" : "play.fill") }
                    }
                    .frame(width: 38, height: 48)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(isPlaying ? "暂停" : "播放")
                Button(action: onNext) {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 38, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("下一首")
            }
            .buttonStyle(.plain)
            .padding(.trailing, 10)
        }
        .foregroundStyle(MXLight.ink)
        .frame(height: 60)
        .background(MXLight.paper.opacity(0.99), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17)
            .stroke(.white.opacity(0.8), lineWidth: 0.8)
            .allowsHitTesting(false))
        .shadow(color: MXLight.ink.opacity(0.10), radius: 9, y: 3)
        .padding(.horizontal, 12)
    }
}

struct MXLightChrome: View {
    let selectedTab: String
    let onTab: (String) -> Void
    let now: MXLightTrack?
    let isPlaying: Bool
    let isResolving: Bool
    let onPlayer: () -> Void
    let onPlayPause: () -> Void
    let onNext: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let now {
                MXLightMiniPlayer(now: now, isPlaying: isPlaying, isResolving: isResolving,
                                  onPlayer: onPlayer, onPlayPause: onPlayPause, onNext: onNext)
            }
            HStack(spacing: 5) {
                tab("首页", icon: "house")
                tab("搜索", icon: "magnifyingglass")
                tab("音乐库", icon: "music.note")
            }
            .padding(7)
            .frame(height: 64)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule().stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.98), .white.opacity(0.25)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ), lineWidth: 1.2
                        )
                    }
            }
            .overlay(Capsule().stroke(MXLight.teal.opacity(0.13), lineWidth: 0.7))
            .shadow(color: MXLight.teal.opacity(0.14), radius: 12, y: 4)
            .padding(.horizontal, 20)
        }
        .padding(.top, 6)
        .padding(.bottom, 3)
        .background(MXLight.background.opacity(0.15))
    }

    private func tab(_ name: String, icon: String) -> some View {
        let active = selectedTab == name
        let symbol: String
        switch name {
        case "首页": symbol = active ? "house.fill" : "house"
        case "搜索": symbol = "magnifyingglass"
        default: symbol = "music.note"
        }
        return Button { onTab(name) } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: active ? .semibold : .regular))
                    .frame(height: 26)
                Text(name).font(.system(size: 11, weight: active ? .bold : .medium))
            }
            .foregroundStyle(active ? MXLight.red : MXLight.muted)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(active ? MXLight.red.opacity(0.11) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct MXLightSettings: View {
    let onSources: () -> Void
    let onBackup: () -> Void
    let onRestore: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("musicx.playbackQuality") private var qualityRaw = MusicQuality.high.rawValue
    @State private var showingLocalQuality = false

    private var qualityName: String {
        switch MusicQuality(rawValue: qualityRaw) ?? .high {
        case .standard: return "偏好 128 kbps"
        case .high: return "偏好 320 kbps"
        case .lossless: return "无损"
        case .hires: return "Hi-Res"
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 19)).frame(width: 40, height: 42, alignment: .leading)
                }
                Spacer()
                Text("更多").font(.system(size: 16, weight: .bold))
                Spacer()
                // Keep the centered title without a decorative, inert action.
                Color.clear.frame(width: 40, height: 42)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(MXLight.ink)
            .padding(.horizontal, 24)
            .padding(.top, 6)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Repeat mode lives on the player; playlist import lives in Music Library.
                    // Keep quality here for changing it without an active song.
                    sectionLabel("播放")
                    card {
                        row("音质选择", icon: "speaker.wave.2", hint: qualityName) {
                            showingLocalQuality = true
                        }
                    }

                    sectionLabel("音乐数据")
                    card {
                        Menu {
                            Button("导出收藏与歌单", systemImage: "square.and.arrow.up",
                                   action: onBackup)
                            Button("从备份恢复", systemImage: "square.and.arrow.down",
                                   action: onRestore)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "externaldrive")
                                    .font(.system(size: 17))
                                    .frame(width: 34, height: 34)
                                    .background(MXLight.cream, in: Circle())
                                Text("音乐数据备份")
                                    .font(.system(size: 15, weight: .semibold))
                                Spacer()
                                Text("导出 / 恢复")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MXLight.muted)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13))
                            }
                            .foregroundStyle(MXLight.ink)
                            .frame(height: 57)
                            .contentShape(Rectangle())
                        }
                    }

                    sectionLabel("高级功能")
                    card {
                        row("音源管理", icon: "music.note.list", action: onSources)
                    }

                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 30)
            }
        }
        .background(MXLight.background.ignoresSafeArea())
        .preferredColorScheme(.light)
        .sheet(isPresented: $showingLocalQuality) {
            MXLightQualityPicker(selectedQualityRaw: $qualityRaw)
                .presentationDetents([.height(405)])
                .presentationDragIndicator(.hidden)
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .tracking(1.8)
            .foregroundStyle(MXLight.muted)
            .padding(.top, 25)
            .padding(.bottom, 11)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 15)
            .background(MXLight.paper, in: RoundedRectangle(cornerRadius: 18))
    }

    private func row(_ title: String, icon: String, hint: String? = nil,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundStyle(MXLight.ink)
                    .frame(width: 34, height: 34)
                    .background(MXLight.cream, in: Circle())
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(MXLight.ink)
                Spacer(minLength: 6)
                if let hint {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(MXLight.muted)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13))
                    .foregroundStyle(MXLight.ink)
            }
            .frame(height: 57)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StudioRadioCard: View {
    let title: String
    let light: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("不知道听什么？")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(red: 216/255, green: 210/255, blue: 198/255))
                    Text(title)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                }
                Spacer()
                Image(systemName: "play.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(MXLight.red, in: Circle())
            }
            .padding(.horizontal, 20)
            .frame(height: 139)
            .background(light ? MXLight.ink : MusicXTheme.background, in: RoundedRectangle(cornerRadius: 24))

        }.buttonStyle(.plain)
    }
}
