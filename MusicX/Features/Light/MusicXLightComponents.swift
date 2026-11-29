import SwiftUI
import UIKit

// MusicX warm-light skin. The classic dark views and all playback/data services
// remain separate; these components are presentation only.
enum MXLight {
    static let background = Color(red: 247/255, green: 245/255, blue: 241/255)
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

struct MXLightHome<Published: View>: View {
    let usesStudio: Bool
    @ViewBuilder let published: () -> Published
    let songs: [MXLightTrack]
    let collections: [MXLightCollection]
    let currentTrackID: Int?
    let isPlaying: Bool
    let onDaily: () -> Void
    let onDailyPlay: () -> Void
    let onFavorites: () -> Void
    let onCharts: () -> Void
    let onChart: (String) -> Void
    let onNew: () -> Void
    let onAllCollections: () -> Void
    let onScene: (String) -> Void
    let onSong: (Int) -> Void
    let isFavorite: (Int) -> Bool
    let onFavorite: (Int) -> Void
    let onCollection: (String) -> Void
    let onAlbum: (String, String) -> Void
    let onArtist: (String) -> Void
    let onSettings: () -> Void
    var onRefresh: () async -> Void = {}

    private var albums: [MXLightTrack] {
        var seen = Set<String>()
        return songs.filter {
            !$0.album.isEmpty && seen.insert($0.album + "|" + $0.artist).inserted
        }
    }
    private var artists: [MXLightTrack] {
        var seen = Set<String>()
        return songs.filter { !$0.artist.isEmpty && seen.insert($0.artist).inserted }
    }
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top) {
                    Text("首页").font(.system(size: 36, weight: .bold)).foregroundStyle(Color.black)
                    Spacer()
                    Button(action: onSettings) {
                        Image(systemName: "gearshape").font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Color.black).frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1))
                    }.buttonStyle(.plain).accessibilityLabel("设置")
                }.padding(.horizontal, 18)
                if usesStudio {
                    published()
                } else {
                    MXStudioHomeHero(
                        onDaily: onDaily, onDailyPlay: onDailyPlay,
                        onRadio: { if let id = songs.randomElement()?.id { onSong(id) } }
                    )
                    MXStudioHomeSongs(title: "新歌速递", songs: Array(songs.prefix(6)),
                                      onMore: onNew, onSong: onSong)
                    VStack(alignment: .leading, spacing: 12) {
                        MXStudioHomeTitle(title: "排行榜", onMore: onCharts)
                        HStack(spacing: 10) {
                            ForEach(["热歌榜", "新歌榜", "飙升榜"], id: \.self) { name in
                                Button { onChart(name) } label: {
                                    HomeArtwork(name: name == "热歌榜" ? "chart_hot" : name == "新歌榜" ? "chart_new" : "chart_rising")
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .accessibilityLabel(name)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(.horizontal, 18)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(["驾车", "通勤", "专注", "放松", "睡前"], id: \.self) { title in
                                Button(title) { onScene(title) }
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.black)
                                    .padding(.horizontal, 17).frame(height: 40)
                                    .background(Color.gray.opacity(0.10), in: Capsule())
                            }
                        }.padding(.horizontal, 18)
                    }
                VStack(alignment: .leading, spacing: 13) {
                    MXLightSectionTitle(title: "精选专辑")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(albums.prefix(8).enumerated()), id: \.element.id) { i, song in
                                Button { onAlbum(song.album, song.artist) } label: {
                                    VStack(alignment: .leading, spacing: 7) {
                                        MXLightArtwork(url: song.artworkURL, size: 142, variant: i)
                                        Text(song.album)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(MXLight.ink).lineLimit(1)
                                        Text(song.artist).font(.system(size: 12))
                                            .foregroundStyle(MXLight.muted).lineLimit(1)
                                    }
                                    .frame(width: 142, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)

                VStack(alignment: .leading, spacing: 13) {
                    MXLightSectionTitle(title: "热门歌手")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(Array(artists.prefix(9).enumerated()), id: \.element.id) { i, track in
                                Button { onArtist(track.artist) } label: {
                                    VStack(spacing: 8) {
                                        MXLightArtwork(url: track.artworkURL, size: 73, variant: i)
                                            .clipShape(Circle())
                                        Text(track.artist).font(.system(size: 13))
                                            .foregroundStyle(MXLight.ink).lineLimit(1)
                                    }
                                    .frame(width: 73)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)

                    VStack(alignment: .leading, spacing: 12) {
                        MXStudioHomeTitle(title: "推荐歌单", onMore: onAllCollections)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                            ForEach(Array(collections.prefix(12).enumerated()), id: \.element.id) { index, item in
                                Button { onCollection(item.id) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        GeometryReader { proxy in
                                            MXLightArtwork(url: item.artworkURL, size: proxy.size.width, variant: index)
                                        }.aspectRatio(1, contentMode: .fit)
                                        Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    }.foregroundStyle(Color.black)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(.horizontal, 18)
                }
            }
            .padding(.top, 16)
            .padding(.bottom, 148)
        }
        .refreshable { await onRefresh() }
        .background(Color.white)
    }
}

// Home-only presentation components. Real server artwork and existing actions remain authoritative.
struct MXStudioHomeTitle: View {
    let title: String
    var subtitle: String? = nil
    var onMore: (() -> Void)? = nil
    var body: some View {
        Button { onMore?() } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(Color.black)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 13)).foregroundStyle(Color.gray)
                    }
                }
                Spacer()
                if onMore != nil {
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .medium)).foregroundStyle(Color.gray)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(onMore == nil)
    }
}

struct MXStudioHomeHero: View {
    let onDaily: () -> Void
    let onDailyPlay: () -> Void
    let onRadio: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MXStudioHomeTitle(title: "一键随心听", subtitle: "每日推荐", onMore: onDaily)
                .padding(.horizontal, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    card("每日推荐", subtitle: "为你精选的专属歌单", artwork: "studio_home_vinyl",
                         open: onDaily, play: onDailyPlay)
                    card("随心听", subtitle: "发现更多好音乐", artwork: "daily_recommend",
                         open: onRadio, play: onRadio)
                }.padding(.horizontal, 18)
            }
        }
    }
    private func card(_ title: String, subtitle: String, artwork: String,
                      open: @escaping () -> Void, play: @escaping () -> Void) -> some View {
        let width = UIScreen.main.bounds.width * 0.65
        let height = width * 0.91
        return ZStack(alignment: .bottomTrailing) {
            Button(action: open) {
                ZStack(alignment: .bottomLeading) {
                    HomeArtwork(name: artwork)
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.system(size: 23, weight: .bold))
                        Text(subtitle).font(.system(size: 13)).lineLimit(1)
                    }.foregroundStyle(.white).padding(16).padding(.trailing, 32)
                }.frame(width: width, height: height).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button(action: play) {
                Image(systemName: "play.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 40, height: 40)
                    .background(.white.opacity(0.32), in: Circle())
            }.buttonStyle(.plain).padding(12).accessibilityLabel("播放" + title)
        }.frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct MXStudioHomeSongs: View {
    let title: String
    let songs: [MXLightTrack]
    let onMore: () -> Void
    let onSong: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MXStudioHomeTitle(title: title, onMore: onMore).padding(.horizontal, 18)
            if songs.isEmpty {
                ProgressView().frame(maxWidth: .infinity, minHeight: 64)
            } else {
                let width = max(1, (UIScreen.main.bounds.width - 36 - 20) / 3)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                            Button { onSong(track.id) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    MXLightArtwork(url: track.artworkURL, size: width, variant: index)
                                    Text(track.title).font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.black).lineLimit(1)
                                    Text(track.artist).font(.system(size: 12))
                                        .foregroundStyle(Color.gray).lineLimit(1)
                                }.frame(width: width, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 18)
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
    var body: some View {
        VStack(spacing: 8) {
            if let now {
                HStack(spacing: 8) {
                    Button(action: onPlayer) {
                        HStack(spacing: 9) {
                            MXLightArtwork(url: now.artworkURL, size: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(now.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text(now.artist).font(.system(size: 13)).foregroundStyle(Color.gray).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button(action: onPlayPause) {
                        Group {
                            if isResolving { ProgressView() }
                            else { Image(systemName: isPlaying ? "pause.fill" : "play.fill").font(.system(size: 23, weight: .semibold)) }
                        }.frame(width: 36, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel(isPlaying ? "暂停" : "播放")
                    Button(action: onNext) {
                        Image(systemName: "forward.fill").font(.system(size: 23, weight: .semibold))
                            .frame(width: 36, height: 44)
                    }.buttonStyle(.plain).accessibilityLabel("下一首")
                }.foregroundStyle(Color.black)
                    .padding(.horizontal, 15).frame(height: 62)
                    .background { glass(Capsule()) }
                    .padding(.horizontal, 12)
            }
            HStack {
                HStack(spacing: 0) {
                    tab("首页", symbol: "house.fill")
                    tab("音乐库", symbol: "music.note.list")
                }.frame(width: UIScreen.main.bounds.width * 0.59, height: 55)
                    .background { glass(Capsule()) }
                Spacer()
                Button { onTab("搜索") } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 25, weight: .medium))
                        .foregroundStyle(Color.black).frame(width: 60, height: 55)
                        .background { glass(Capsule()) }
                }.buttonStyle(.plain).accessibilityLabel("搜索")
            }.padding(.horizontal, 18)
        }.padding(.bottom, 3)
    }
    private func tab(_ name: String, symbol: String) -> some View {
        Button { onTab(name) } label: {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                Text(name).font(.system(size: 11, weight: .medium))
            }.foregroundStyle(selectedTab == name ? Color.blue : Color.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selectedTab == name ? .isSelected : [])
    }
    private func glass<S: Shape>(_ shape: S) -> some View {
        shape.fill(.ultraThinMaterial)
            .overlay(shape.stroke(.white.opacity(0.92), lineWidth: 1.2))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
    }
}

struct MXLightSearch: View {
    @Binding var searchText: String
    let songs: [MXLightTrack]
    let qqSongs: [MXLightTrack]
    let neteaseSongs: [MXLightTrack]
    let qqError: String?
    let neteaseError: String?
    let playlists: [MXLightCollection]
    let currentTrackID: Int?
    let isPlaying: Bool
    let isLoading: Bool
    let onScene: (String) -> Void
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

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("搜索")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(MXLight.ink)
                    Spacer()
                    Button { showSearchHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 23))
                            .foregroundStyle(MXLight.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("搜索历史")
                }
                .padding(.bottom, 23)

                HStack(spacing: 11) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20))
                        .foregroundStyle(MXLight.ink)
                    TextField("", text: $searchText,
                              prompt: Text("搜索歌曲、歌手、专辑、歌单")
                                .foregroundColor(MXLight.muted))
                        .font(.system(size: 15))
                        .foregroundStyle(MXLight.ink)
                        .tint(MXLight.red)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit { saveHistory(searchText) }
                        .onChange(of: searchText) { _, _ in showAllSongs = false }
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16))
                                .foregroundStyle(MXLight.muted)
                                .frame(width: 28, height: 36)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(MXLight.cream, in: Capsule())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(["全部来源", "QQ 音乐", "网易云"], id: \.self) { name in
                            Button { selectedSource = name } label: {
                                Text(name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(selectedSource == name ? .white : MXLight.ink)
                                    .padding(.horizontal, 17)
                                    .frame(height: 40)
                                    .background(selectedSource == name ? MXLight.ink : MXLight.cream, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.top, 13)

                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    MXLightSectionTitle(title: "热门搜索")
                        .padding(.top, 29)
                    ForEach(["周杰伦", "陈奕迅", "晴天", "夜曲", "后来"], id: \.self) { term in
                        Button {
                            saveHistory(term)
                            searchText = term
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 12))
                                    .foregroundStyle(MXLight.red)
                                Text(term).foregroundStyle(MXLight.ink)
                                Spacer()
                            }
                            .font(.system(size: 15))
                            .padding(.vertical, 13)
                        }.buttonStyle(.plain)
                    }
                    MXLightSectionTitle(title: "音乐分类").padding(.top, 24)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(Array(["华语流行","经典老歌","轻音乐","纯音乐","摇滚","欧美音乐"].enumerated()),
                                id: \.element) { i, item in
                            Button { onScene(item) } label: {
                                VStack(alignment: .leading, spacing: 12) {
                                    Image(systemName: ["music.note","opticaldisc","leaf","pianokeys",
                                                       "guitars","headphones"][i])
                                        .font(.system(size: 23))
                                    Text(item).font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundStyle(i % 2 == 0 ? MXLight.teal : MXLight.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 84)
                                .padding(.horizontal, 15)
                                .background(i % 2 == 0 ? MXLight.ochre.opacity(0.27) :
                                            MXLight.lightTeal,
                                            in: RoundedRectangle(cornerRadius: 18))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 14)
                } else {
                    MXLightSectionTitle(title: "歌曲")
                        .padding(.top, 29)
                    if isLoading && visibleSongs.isEmpty {
                        ProgressView("正在搜索").tint(MXLight.teal)
                            .frame(maxWidth: .infinity, minHeight: 85)
                    }
                    ForEach(Array((showAllSongs ? visibleSongs : Array(visibleSongs.prefix(4))).enumerated()),
                            id: \.element.id) { i, song in
                        HStack(spacing: 0) {
                            MXLightTrackRow(
                                track: song, index: i,
                                onPlay: {
                                    saveHistory(searchText)
                                    onSong(song.id, selectedSource)
                                },
                                onFavorite: { onFavorite(song.id) },
                                favorite: isFavorite(song.id),
                                isCurrent: song.id == currentTrackID,
                                isPlaying: isPlaying)
                            if let src = song.source {
                                Text(src == .qq ? "QQ 音乐" : src == .netease ? "网易云" : src.displayName)
                                    .font(.system(size: 10))
                                    .foregroundStyle(MXLight.muted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 5)
                                    .background(MXLight.cream, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                    if visibleSongs.count > 4 && !showAllSongs {
                        Button { showAllSongs = true } label: {
                            Text("查看全部歌曲")
                                .font(.system(size: 14))
                                .foregroundStyle(MXLight.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(MXLight.cream, in: Capsule())
                        }
                        .padding(.top, 5)
                        .buttonStyle(.plain)
                    }

                    if !artists.isEmpty {
                        MXLightSectionTitle(title: "歌手").padding(.top, 27)
                        ForEach(Array(artists.prefix(5).enumerated()), id: \.element.id) { i, track in
                            Button { onArtist(track.artist) } label: {
                                HStack(spacing: 12) {
                                    MXLightArtwork(url: track.artworkURL, size: 48, variant: i)
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(track.artist).font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(MXLight.ink)
                                        Text("歌手").font(.system(size: 12)).foregroundStyle(MXLight.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(MXLight.muted)
                                }.padding(.vertical, 6)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !albums.isEmpty {
                        MXLightSectionTitle(title: "专辑").padding(.top, 27)
                        ForEach(Array(albums.prefix(5).enumerated()), id: \.element.id) { i, track in
                            Button {
                                saveHistory(searchText)
                                onAlbum(track.album, track.artist)
                            } label: {
                                HStack(spacing: 12) {
                                    MXLightArtwork(url: track.artworkURL, size: 48, variant: i+3)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(track.album).font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(MXLight.ink).lineLimit(1)
                                        Text(track.artist).font(.system(size: 12)).foregroundStyle(MXLight.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(MXLight.muted)
                                }.padding(.vertical, 6)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !visiblePlaylists.isEmpty {
                        MXLightSectionTitle(title: "歌单").padding(.top, 27)
                        ForEach(Array(visiblePlaylists.prefix(5).enumerated()), id: \.element.id) { i, item in
                            Button {
                                saveHistory(searchText)
                                onPlaylist(item.id)
                            } label: {
                                HStack(spacing: 12) {
                                    MXLightArtwork(url: item.artworkURL, size: 48, variant: i)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.name).font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(MXLight.ink).lineLimit(1)
                                        if let count = item.count {
                                            Text("\(count) 首").font(.system(size: 12)).foregroundStyle(MXLight.muted)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(MXLight.muted)
                                }.padding(.vertical, 6)
                            }.buttonStyle(.plain)
                        }
                    }
                    if !isLoading && visibleSongs.isEmpty && visiblePlaylists.isEmpty {
                        VStack(spacing: 8) {
                            Text(sourceError == nil ? "暂时没有搜索结果" : "当前来源搜索失败")
                                .font(.system(size: 14))
                                .foregroundStyle(MXLight.muted)
                            if let sourceError {
                                Text(sourceError)
                                    .font(.system(size: 12))
                                    .foregroundStyle(MXLight.muted)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .frame(maxWidth: .infinity).padding(.top, 25)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 30)
        }
        .background(MXLight.background)
        .sheet(isPresented: $showSearchHistory) {
            searchHistorySheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.light)
        }
    }

    private var searchHistorySheet: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if history.isEmpty {
                        Text("暂无搜索记录")
                            .font(.system(size: 14))
                            .foregroundStyle(MXLight.muted)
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
                                            .foregroundStyle(MXLight.muted)
                                        Text(term)
                                            .foregroundStyle(MXLight.ink)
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
                                        .foregroundStyle(MXLight.muted)
                                        .frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("删除历史：\(term)")
                            }
                            MXLight.line.frame(height: 0.5)
                        }
                    }
                }
                .padding(.horizontal, 24)
            }
            .background(MXLight.background)
            .navigationTitle("搜索历史")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !history.isEmpty {
                        Button("清空") { confirmClearHistory = true }
                            .foregroundStyle(MXLight.red)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showSearchHistory = false }
                        .foregroundStyle(MXLight.teal)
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
    @Binding var appearance: String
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

                    sectionLabel("外观")
                    card {
                        HStack(spacing: 12) {
                            Image(systemName: "paintbrush")
                                .font(.system(size: 17))
                                .frame(width: 34, height: 34)
                                .background(MXLight.cream, in: Circle())
                            Text("外观主题")
                                .font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Picker("外观主题", selection: $appearance) {
                                Text("经典版").tag("classic")
                                Text("浅色版").tag("light")
                            }
                            .tint(MXLight.teal)
                            .labelsHidden()
                        }
                        .foregroundStyle(MXLight.ink)
                        .frame(height: 57)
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
