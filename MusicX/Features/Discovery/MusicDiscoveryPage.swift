import SwiftUI

enum MusicDiscoveryRoute: Identifiable {
    case studio(StudioItem, StudioServer)
    case daily, playlists, charts, newReleases
    case chart(String)
    case playlist(String)
    case album(title: String, artist: String)
    var id: String {
        switch self {
        case .studio(let item, _): "studio-" + item.id
        case .daily: "daily"
        case .playlists: "playlists"
        case .charts: "charts"
        case .newReleases: "new-releases"
        case .chart(let name): "chart-\(name)"
        case .playlist(let name): "playlist-\(name)"
        case .album(let title, let artist): "album-\(title)-\(artist)"
        }
    }
}

struct MusicDiscoveryPage: View {
    let route: MusicDiscoveryRoute
    let onClose: () -> Void
    let onPlay: (MusicSong) -> Void
    let currentSong: MusicSong?
    let isPlaying: Bool
    let onTogglePlayback: () -> Void
    let onOpenPlayer: () -> Void
    let onQueueChanged: ([MusicSong]) -> Void
    let currentTime: TimeInterval
    let duration: TimeInterval
    let onOpenPlaylist: (String) -> Void
    let onSelectChart: (String) -> Void

    @State private var songs: [MusicSong] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    private var selectedChart: String {
        if case .chart(let name) = route { return name }
        return "热歌榜"
    }
    private var isChartRoute: Bool {
        switch route {
        case .charts, .chart: true
        default: false
        }
    }
    private let service = GDStudioMusicSearchService()

    private var title: String {
        switch route {
        case .studio(let item, _): item.title
        case .daily: "每日推荐"
        case .playlists: "精选歌单"
        case .charts, .chart: "排行榜"
        case .newReleases: "新歌速递"
        case .playlist(let name): name
        case .album(let title, _): title
        }
    }
    private var query: String {
        switch route {
        case .studio(let item, _): item.title
        case .daily: "陈奕迅"
        case .playlists: "周杰伦"
        case .charts: "陈奕迅"
        case .chart(let name): name == "新歌榜" ? "新歌" : name == "飙升榜" ? "飙升" : "热歌"
        case .newReleases: "新歌"
        case .playlist(let name):
            switch name {
            case "轻音乐": "轻音乐"
            case "华语流行": "华语流行"
            case "午后放松": "午后放松"
            case "深夜独白": "深夜"
            case "车载必听": "车载"
            default: name
            }
        case .album(let title, let artist): "\(title) \(artist)"
        }
    }

    var body: some View {
        ZStack {
            ZStack {
                MusicXTheme.background
                RadialGradient(colors: [MusicXTheme.blue.opacity(0.16), .clear], center: .top, startRadius: 12, endRadius: 520)
                RadialGradient(colors: [Color.purple.opacity(0.08), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 420)
            }.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    topBar
                    switch route {
                    case .studio(let item, _): detailBanner(item.title, subtitle: item.artist)
                    case .daily: dailyHeader
                    case .playlists: playlistIntro
                    case .charts, .chart: chartIntro
                    case .newReleases: newReleasesHeader
                    case .playlist(let name): detailBanner(name, subtitle: "精选歌单")
                    case .album(let title, let artist): albumBanner(title: title, artist: artist)
                    }
                    if case .playlists = route {
                        playlistGrid
                    } else {
                        if case .charts = route { chartTabs }
                        if case .chart = route { chartTabs }
                        if case .album = route { albumNote }
                        trackList
                    }
                }
                .padding(.horizontal, 22).padding(.top, 12).padding(.bottom, 36)
            }
        }
        .preferredColorScheme(.dark)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            miniPlayerBar(song: currentSong)
        }
        .task(id: route.id) { await loadSongs() }
    }

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                    .frame(width: 42, height: 42, alignment: .leading).contentShape(Rectangle())
            }
            Spacer()
            Text(title).font(.system(size: 16, weight: .semibold))
            Spacer()
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .frame(width: 42, alignment: .trailing).foregroundStyle(.white.opacity(0.75))
        }.foregroundStyle(.white).padding(.bottom, 4)
    }

    private var dailyHeader: some View {
        VStack(alignment: .leading, spacing: 15) {
            ZStack(alignment: .bottomLeading) {
                Image("daily_recommend").resizable().scaledToFill()
                LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "sun.horizon.fill").font(.system(size: 72, weight: .ultraLight)).foregroundStyle(.white.opacity(0.13)).frame(maxWidth: .infinity, alignment: .topTrailing).padding(22)
                VStack(alignment: .leading, spacing: 7) {
                    Text("为你精选").font(.system(size: 27, weight: .bold))
                    Text("根据在线曲库整理 · 每日更新").font(.system(size: 13)).foregroundStyle(.white.opacity(0.72))
                }.padding(22)
            }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 24))
            playAllBar
        }
    }

    private var newReleasesHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("新歌速递").font(.system(size: 28, weight: .bold))
            Text("MusicX 新歌精选 · 持续更新").font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
        }
    }

    private var playlistIntro: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Capsule().fill(MusicXTheme.blue).frame(width: 4, height: 25)
                Text("编辑精选").font(.system(size: 28, weight: .bold))
            }
            Text("从不同风格与场景中，发现值得收藏的歌单")
                .font(.system(size: 14)).foregroundStyle(MusicXTheme.muted)
        }
    }

    private var chartIntro: some View {
        ZStack(alignment: .bottomLeading) {
            Image(chartArtworkName).resizable().scaledToFill()
            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(selectedChart).font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("当下最热门的 50 首 · 每日更新")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.88))
                }
                Spacer(minLength: 4)
                Button {
                    onQueueChanged(songs)
                    if let first = songs.first { onPlay(first) }
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MusicXTheme.background)
                        .padding(.horizontal, 18).padding(.vertical, 14)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(songs.isEmpty)
            }.padding(20)
        }
        .frame(height: 194).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.13), lineWidth: 1))
    }

    private var chartArtworkName: String {
        switch selectedChart {
        case "新歌榜": "chart_new"
        case "飙升榜": "chart_rising"
        default: "chart_hot"
        }
    }

    // These names map to the six imported high-resolution catalog image sets.
    private func categoryArtworkName(for name: String) -> String {
        switch name {
        case "华语流行", "华语流行精选": "category_chinese_pop"
        case "经典老歌", "经典金曲精选": "category_classic"
        case "轻音乐", "影视原声精选": "category_light"
        case "纯音乐", "独立音乐精选": "category_instrumental"
        case "摇滚", "通勤驾驶精选": "category_rock"
        case "本周编辑精选": "category_singers"
        default: "category_singers"
        }
    }

    private func detailBanner(_ name: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            ZStack(alignment: .bottomLeading) {
                Image(categoryArtworkName(for: name)).resizable().scaledToFill()
                LinearGradient(colors: [.black.opacity(0.02), .black.opacity(0.66)], startPoint: .top, endPoint: .bottom)
                Circle().fill(MusicXTheme.blue.opacity(0.18)).frame(width: 210, height: 210).blur(radius: 42).offset(x: 210, y: -70)
                Image(systemName: "waveform").font(.system(size: 100, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.14)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(26)
                VStack(alignment: .leading, spacing: 7) {
                    Text(name).font(.system(size: 27, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.70))
                    Text("为你精选 · 在线曲目").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.48)).padding(.top, 5)
                }.padding(24)
            }
            .frame(height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.13), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.22), radius: 20, y: 10)
            playAllBar
        }
    }

    private func albumBanner(title: String, artist: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) {
                artwork(title: title, subtitle: artist, colors: [Color(red: 0.20, green: 0.42, blue: 0.68), Color(red: 0.10, green: 0.16, blue: 0.30)], height: 148)
                    .frame(width: 148, height: 148)
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.system(size: 29, weight: .bold))
                    Text(artist).font(.system(size: 16, weight: .medium)).foregroundStyle(MusicXTheme.blue)
                    Text("专辑 · 共 \(songs.count) 首").font(.system(size: 13)).foregroundStyle(MusicXTheme.muted)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button {
                    onQueueChanged(songs)
                    if let first = songs.first { onPlay(first) }
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(MusicXTheme.background)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(songs.isEmpty)
                Button {
                    let shuffled = songs.shuffled()
                    onQueueChanged(shuffled)
                    if let first = shuffled.first { onPlay(first) }
                } label: {
                    Label("随机播放", systemImage: "shuffle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(Color.white.opacity(0.025), in: Capsule())
                        .overlay(Capsule().stroke(MusicXTheme.blue.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(songs.isEmpty)
            }
        }
    }

    private func artwork(title: String, subtitle: String, colors: [Color], height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "waveform").font(.system(size: 70, weight: .ultraLight)).foregroundStyle(.white.opacity(0.16)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(18)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
            }.padding(18)
        }.frame(height: height).clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var playAllBar: some View {
        HStack {
            Button {
                onQueueChanged(songs)
                if let first = songs.first { onPlay(first) }
            } label: {
                Label("播放全部", systemImage: "play.fill")
                    .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 20).padding(.vertical, 13)
                    .background(LinearGradient(colors: [MusicXTheme.blue, Color(red: 0.20, green: 0.43, blue: 0.84)], startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.20), lineWidth: 1))
                    .shadow(color: MusicXTheme.blue.opacity(0.22), radius: 12, y: 5)
            }.buttonStyle(.plain)
            Spacer()
            Text("\(songs.count) 首 · 在线曲目").font(.system(size: 12, weight: .medium)).foregroundStyle(MusicXTheme.muted)
        }
    }

    private func miniPlayerBar(song: MusicSong?) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 12) {
                Button(action: onOpenPlayer) {
                    HStack(spacing: 11) {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(LinearGradient(colors: [MusicXTheme.blue, MusicXTheme.blue.opacity(0.42)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 40, height: 40)
                            .overlay(Image(systemName: song == nil ? "music.note" : "waveform").foregroundStyle(.white))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song?.title ?? "尚未播放").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(song?.artist ?? "选择一首歌曲开始聆听").font(.system(size: 11)).foregroundStyle(MusicXTheme.muted).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: onTogglePlayback) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 42, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(song == nil)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.10))
                    Capsule().fill(MusicXTheme.blue).frame(width: geometry.size.width * progressFraction)
                }
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 16).padding(.top, 7).padding(.bottom, 5)
        .background(MusicXTheme.background.opacity(0.98))
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
    }

    private var progressFraction: CGFloat {
        guard duration > 0 else { return 0 }
        return CGFloat(min(max(currentTime / duration, 0), 1))
    }

    private var playlistGrid: some View {
        let items: [(String, String, String)] = [
            ("本周编辑精选", "本周精选", "category_singers"),
            ("华语流行精选", "宝藏好歌 · 优质华语流行歌曲合集", "category_chinese_pop"),
            ("经典金曲精选", "经久不衰的动人歌声", "category_classic"),
            ("独立音乐精选", "Indie Music | 独立音乐聚落", "category_instrumental"),
            ("影视原声精选", "问心系列 · 影视原声带", "category_light"),
            ("通勤驾驶精选", "通勤路上 · 有前行感的节奏", "category_rock")
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 18) {
            ForEach(items, id: \.0) { item in
                Button { onOpenPlaylist(item.0) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(item.2)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity)
                                .frame(height: 126)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.black.opacity(0.42), in: Circle())
                                .overlay(Circle().stroke(.white.opacity(0.38), lineWidth: 1))
                                .padding(10)
                        }
                        Text(item.0).font(.system(size: 16, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                        Text(item.1).font(.system(size: 12, weight: .medium)).foregroundStyle(MusicXTheme.muted).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var chartTabs: some View {
        HStack(spacing: 8) {
            ForEach(["热歌榜", "新歌榜", "飙升榜"], id: \.self) { name in
                Button { onSelectChart(name) } label: {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(selectedChart == name ? .white : MusicXTheme.muted)
                         .padding(.horizontal, 17).padding(.vertical, 11)
                        .background(selectedChart == name ? MusicXTheme.blue.opacity(0.92) : Color.white.opacity(0.055), in: Capsule())
                        .overlay(Capsule().stroke(selectedChart == name ? Color.white.opacity(0.22) : Color.white.opacity(0.08), lineWidth: 1))
                }.buttonStyle(.plain)
            }
        }
    }

    private var albumNote: some View {
        Text("曲目根据在线音源搜索结果整理，具体收录信息以音源返回为准。")
            .font(.system(size: 12)).foregroundStyle(MusicXTheme.muted)
    }

    private func songArtwork(_ song: MusicSong, index: Int, isCurrent: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(colors: index.isMultiple(of: 2)
                    ? [Color(red: 0.20, green: 0.42, blue: 0.68), Color(red: 0.10, green: 0.16, blue: 0.30)]
                    : [Color(red: 0.40, green: 0.25, blue: 0.49), Color(red: 0.17, green: 0.14, blue: 0.30)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            if let url = song.artworkURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                    else { Image(systemName: isCurrent ? "waveform" : "music.note").font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.78)) }
                }
            } else {
                Image(systemName: isCurrent ? "waveform" : "music.note").font(.system(size: 20, weight: .medium)).foregroundStyle(.white.opacity(0.78))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isCurrent && isPlaying {
                Image(systemName: "waveform").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(5).background(MusicXTheme.blue, in: Circle()).padding(4)
            }
        }
        .clipped()
    }

    private var trackList: some View {
        VStack(spacing: 10) {
            if isLoading {
                ProgressView().tint(MusicXTheme.blue).frame(maxWidth: .infinity).padding(.vertical, 28)
            } else if let errorMessage, songs.isEmpty {
                Text(errorMessage).font(.system(size: 13)).foregroundStyle(MusicXTheme.muted).frame(maxWidth: .infinity).padding(.vertical, 24)
            } else if songs.isEmpty {
                Text("暂时没有找到曲目").font(.system(size: 13)).foregroundStyle(MusicXTheme.muted).frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                    let isCurrent = currentSong?.id == song.id
                    Button { onPlay(song) } label: {
                        HStack(spacing: 12) {
                            if isChartRoute {
                                Text(String(index + 1)).font(.system(size: 16, weight: .bold, design: .rounded))
                                    .foregroundStyle(isCurrent ? MusicXTheme.blue : (index < 3 ? MusicXTheme.blue : MusicXTheme.muted)).frame(width: 22)
                            }
                            songArtwork(song, index: index, isCurrent: isCurrent)
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(song.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(isCurrent ? MusicXTheme.blue : .white).lineLimit(1)
                                Text(song.artist).font(.system(size: 12)).foregroundStyle(isCurrent ? .white.opacity(0.78) : MusicXTheme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if isCurrent && isPlaying {
                                Image(systemName: "waveform").font(.system(size: 13, weight: .semibold)).foregroundStyle(MusicXTheme.blue)
                            }
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(MusicXTheme.muted.opacity(0.7))
                        }
                         .padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        .background(isCurrent ? MusicXTheme.blue.opacity(0.12) : Color.white.opacity(0.018), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(isCurrent ? MusicXTheme.blue.opacity(0.30) : Color.white.opacity(0.045), lineWidth: 1))
                        .overlay(alignment: .leading) {
                            if isCurrent { Capsule().fill(MusicXTheme.blue).frame(width: 3).padding(.vertical, 8) }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 4)
    }

    @MainActor
    private func loadSongs() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if case .playlists = route {
            songs = []
            return
        }
        do {
            let result: [MusicSong]
            switch route {
            case .studio(let item, let server):
                result = try await server.songs(for: item)
            case .charts:
                result = try await service.toplist("热歌榜", count: 50)
            case .chart(let name):
                result = try await service.toplist(name, count: 50)
            case .newReleases:
                result = try await service.toplist("新歌榜", count: 50)
            case .album:
                result = try await service.search(keyword: query, source: .netease, count: 50, albumOnly: true)
            case .playlist:
                result = try await service.playlistTracks(keyword: query, count: 50)
            default:
                result = try await service.search(keyword: query, source: .netease, count: 30)
            }
            guard !Task.isCancelled else { return }
            songs = result
            onQueueChanged(songs)
            if songs.isEmpty { errorMessage = "音源没有返回匹配的歌曲，请稍后重试" }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
