import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Reference screens 07/08/09/10/11: visual presentation with live provider data.
struct MXReferenceDetail: View {
    let route: MusicDiscoveryRoute
    let favorites: [MusicSong]
    let onBack: () -> Void
    @Environment(\.dismiss) private var dismiss
    let onPlay: (MusicSong, [MusicSong]) -> Void
    let onOpen: (MusicDiscoveryRoute) -> Void
    let isFavorite: (MusicSong) -> Bool
    let onFavorite: (MusicSong) -> Void
    let currentTrackID: Int?
    let isPlaying: Bool
    var onChromeScroll: (Bool) -> Void = { _ in }
    var onArtistImmersion: (Bool) -> Void = { _ in }

    @State private var tracks: [MusicSong] = []
    @State private var playlists: [MusicPlaylist] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var chart = "热歌榜"
    @State private var immersiveImage: UIImage?
    @State private var immersiveColor = Color(red: 0.12, green: 0.16, blue: 0.22)
    @State private var descriptionExpanded = false
    @State private var artistImage: UIImage?
    @State private var artistShortSide: Int = 0
    @State private var relatedArtistPlaylists: [MusicPlaylist] = []

    static func usesImmersive(_ route: MusicDiscoveryRoute) -> Bool {
        switch route {
        case .daily, .featuredPick, .chart, .playlist, .playlistByID: return true
        case .musicCategory(_, let subtitle, let artwork, _): return subtitle != "歌手" && !artwork.isEmpty
        case .studio(let dest): return dest.kind != "artist" && dest.kind != "album"
        default: return false
        }
    }

    private var isImmersive: Bool { Self.usesImmersive(route) || (isArtist && artistShortSide >= 1000 && artistImage != nil) }

    private var isArtist: Bool {
        if case .studio(let dest) = route { return dest.kind == "artist" }
        if case .musicCategory(_, let subtitle, _, _) = route {
            return subtitle == "歌手"
        }
        return false
    }

    private var isAlbum: Bool {
        if case .studio(let dest) = route { return dest.kind == "album" }
        if case .album = route { return true }
        return false
    }

    private var isCharts: Bool {
        switch route {
        case .charts, .chart: return true
        default: return false
        }
    }

    private var isPlaylistGrid: Bool {
        switch route {
        case .featuredPlaylists, .playlists: return true
        default: return false
        }
    }

    private var isDaily: Bool {
        if case .daily = route { return true }
        return false
    }

    private var visibleTitle: String {
        switch route {
        case .studio(let dest): dest.title
        case .daily: "每日推荐"
        case .newReleases: "新歌速递"
        case .featuredPick: "我喜欢"
        case .charts, .chart: "排行榜"
        case .featuredPlaylists, .playlists: "推荐歌单"
        case .playlistByID(let playlist): playlist.name
        case .playlist(let name): name
        case .album(let name, _): name
        case .albums: "专辑"
        case .musicCategory(let title, _, _, _): title
        }
    }

    private var contentTitle: String {
        switch route {
        case .playlistByID(let playlist): playlist.name
        case .playlist(let name): name
        case .album(let name, _): name
        case .musicCategory(let title, _, _, _): title
        case .featuredPick: "我喜欢"
        case .newReleases: "新歌速递"
        default: visibleTitle
        }
    }

    private var fixedArtwork: String? {
        switch route {
        case .studio(let dest): return dest.localArtwork
        case .featuredPick: return "studio_featured_favorites"
        case .daily: return "studio_featured_daily"
        case .chart(let name): return MXStudioChart.allCases.first(where: { $0.route == name }).map { "studio_chart_" + $0.rawValue }
        case .musicCategory(_, _, let artwork, _): return artwork.isEmpty ? nil : artwork
        default: return nil
        }
    }

    private var headerCover: URL? {
        switch route {
        case .studio(let dest): dest.artwork ?? tracks.first?.artworkURL
        case .playlistByID(let playlist): playlist.artworkURL ?? tracks.first?.artworkURL
        default: tracks.first?.artworkURL ?? playlists.first?.artworkURL
        }
    }

    private var albumArtist: String? {
        if case .album(_, let artist) = route { return artist }
        return nil
    }

    private var playlistInfo: MusicPlaylist? {
        if case .playlistByID(let item) = route { return item }
        return nil
    }

    var body: some View {
        Group {
            if isImmersive { immersivePage }
            else { standardPage }
        }
        .task(id: route.id) { await load() }
        .task(id: route.id) {
            guard isArtist else { return }
            await loadArtistArtwork()
        }
        .task(id: route.id) {
            guard isArtist else { return }
            let found = (try? await MusicCatalogSearchEngine().searchPlaylists(keyword: contentTitle, count: 18)) ?? []
            guard !Task.isCancelled else { return }
            relatedArtistPlaylists = found.filter { $0.name.localizedCaseInsensitiveContains(contentTitle) }
        }
    }

    private var standardPage: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if isDaily {
                        dailyIntro
                    } else if isCharts {
                        chartIntro
                    } else if isArtist {
                        artistIntro
                    } else if isAlbum {
                        albumIntro
                    } else if isPlaylistGrid {
                        MXLightSectionTitle(title: "精选推荐歌单")
                            .padding(.bottom, 18)
                    } else {
                        playlistIntro
                    }

                    if isLoading {
                        ProgressView("正在加载音乐")
                            .tint(MXLight.teal)
                            .frame(maxWidth: .infinity, minHeight: 85)
                    }
                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 13))
                            .foregroundStyle(MXLight.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                    }

                    if isPlaylistGrid {
                        playlistGrid
                    } else if !tracks.isEmpty {
                        songListSection
                    }
                    if isArtist { artistCollections(dark: false) }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
        }
        .background(MXLight.background.ignoresSafeArea())
        .environment(\.colorScheme, .light)
    }

    private var artworkKey: String {
        fixedArtwork ?? headerCover?.absoluteString ?? ""
    }

    private var immersiveDescription: String? {
        if let text = playlistInfo?.description, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        if let asset = fixedArtwork, let feature = MXStudioFeatured.allCases.first(where: { $0.asset == asset }) { return feature.subtitle }
        return nil
    }

    private var immersivePage: some View {
        ZStack(alignment: .top) {
            immersiveColor.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if isArtist { immersiveArtistHeader } else { immersiveHeader }
                    if let description = immersiveDescription {
                        Button { descriptionExpanded.toggle() } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(description).font(.system(size: 15))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .lineLimit(descriptionExpanded ? nil : 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if description.count > 48 {
                                    Text(descriptionExpanded ? "收起" : "更多")
                                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                                }
                            }
                        }.buttonStyle(.plain).padding(.horizontal, 20).padding(.bottom, 18)
                    }
                    if isLoading {
                        ProgressView("正在加载音乐").tint(.white)
                            .foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 85)
                    }
                    if let errorText {
                        VStack(spacing: 10) {
                            Text(errorText).font(.system(size: 14)).foregroundStyle(.white.opacity(0.85))
                            Button("重试") { Task { await load(forceRefresh: true) } }
                                .buttonStyle(.bordered).tint(.white)
                        }.frame(maxWidth: .infinity).padding(20)
                    }
                    if isArtist {
                        HStack {
                            Text("热门歌曲").font(.system(size: 23, weight: .bold))
                            Spacer()
                            Text("共 \(tracks.count) 首").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                        }.foregroundStyle(.white).padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { _, song in
                            immersiveTrack(song)
                        }
                    }.padding(.horizontal, 20)
                    if isArtist { artistCollections(dark: true).padding(.horizontal, 20) }
                }.padding(.bottom, 160)
            }
            .ignoresSafeArea(edges: .top)
            .onScrollGeometryChange(for: Int.self) { geometry in
                Int(max(0, geometry.contentOffset.y + geometry.contentInsets.top) / 12)
            } action: { old, new in
                if new <= 1 { onChromeScroll(false) }
                else if new >= 4 && new > old { onChromeScroll(true) }
                else if new < old { onChromeScroll(false) }
            }
            immersiveNavigation.zIndex(2)
        }
        .environment(\.colorScheme, .dark)
        .task(id: artworkKey) { if !isArtist { await loadImmersiveArtwork() } }
        .onAppear { onChromeScroll(false) }
    }

    private var immersiveHeader: some View {
        let width = UIScreen.main.bounds.width
        return VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Group {
                    if let fixedArtwork {
                        HomeArtwork(name: fixedArtwork)
                    } else if let immersiveImage {
                        Image(uiImage: immersiveImage).resizable().interpolation(.high).scaledToFill()
                    } else {
                        MXStudioPlaceholder(kind: .playlist, variant: 1)
                    }
                }.frame(width: width, height: width * 1.02).clipped()
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.54),
                    .init(color: immersiveColor.opacity(0.35), location: 0.74),
                    .init(color: immersiveColor, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            }.frame(width: width, height: width * 1.02).clipped()
            VStack(spacing: 6) {
                Text(contentTitle).font(.system(size: 24, weight: .bold))
                    .multilineTextAlignment(.center).foregroundStyle(.white)
                HStack(spacing: 6) {
                    if let playlistInfo {
                        MXStudioSourceMark(source: playlistInfo.source, tint: .white.opacity(0.72))
                        Text("歌单").font(.system(size: 14)).foregroundStyle(.white.opacity(0.75))
                    } else if case .studio(let dest) = route, let source = dest.item?.source {
                        MXStudioSourceMark(source: source, tint: .white.opacity(0.72))
                        Text("MusicX Studio").font(.system(size: 19)).foregroundStyle(.white.opacity(0.94))
                    } else {
                        Text("MusicX Studio").font(.system(size: 19)).foregroundStyle(.white.opacity(0.94))
                    }
                }
                if !isLoading {
                    Text("\(tracks.count) 首歌曲").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.66))
                }
            }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 16)
            HStack(spacing: 14) {
                Button {
                    let shuffled = tracks.shuffled()
                    if let first = shuffled.first { onPlay(first, shuffled) }
                } label: {
                    Image(systemName: "shuffle").font(.system(size: 21, weight: .medium))
                        .frame(width: 48, height: 48)
                        .glassEffect(.regular.interactive(), in: .circle)
                }.buttonStyle(.plain).accessibilityLabel("随机播放")
                Button {
                    if let first = tracks.first { onPlay(first, tracks) }
                } label: {
                    Label("播放", systemImage: "play.fill").font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(immersiveColor)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(.white, in: Capsule())
                }.buttonStyle(.plain).frame(maxWidth: 175)
                Color.clear.frame(width: 48, height: 48).accessibilityHidden(true)
            }.foregroundStyle(.white)
                .disabled(tracks.isEmpty)
                .opacity(tracks.isEmpty ? 0.55 : 1)
                .padding(.horizontal, 30).padding(.bottom, 20)
        }
    }

    private var immersiveNavigation: some View {
        GlassEffectContainer(spacing: 12) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 21, weight: .medium))
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                        .glassEffect(.regular.interactive(), in: .circle)
                }.buttonStyle(.plain).accessibilityLabel("返回")
                Spacer()
                Menu {
                    if let first = tracks.first {
                        Button("播放全部", systemImage: "play.fill") { onPlay(first, tracks) }
                        Button("随机播放", systemImage: "shuffle") {
                            let shuffled = tracks.shuffled()
                            if let first = shuffled.first { onPlay(first, shuffled) }
                        }
                    }
                    Button("刷新", systemImage: "arrow.clockwise") { Task { await load(forceRefresh: true) } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 21, weight: .semibold))
                        .frame(width: 46, height: 46)
                        .glassEffect(.regular.interactive(), in: .circle)
                }.accessibilityLabel("更多")
            }.foregroundStyle(.white).padding(.horizontal, 16).padding(.top, 5)
        }
    }

    private func immersiveTrack(_ song: MusicSong) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { onPlay(song, tracks) } label: {
                    HStack(spacing: 12) {
                        MXStudioRemoteCover(url: song.artworkURL)
                            .frame(width: 48, height: 48).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(song.title).font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.white).lineLimit(1)
                            HStack(spacing: 5) {
                                Text(song.artist).font(.system(size: 14))
                                    .foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                                MXStudioSourceMark(source: song.source, tint: .white.opacity(0.65))
                            }
                        }
                        Spacer(minLength: 0)
                        if stableID(song) == currentTrackID {
                            Image(systemName: isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 13)).foregroundStyle(.white)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Menu {
                    Button("播放", systemImage: "play.fill") { onPlay(song, tracks) }
                    Button(isFavorite(song) ? "取消收藏" : "收藏歌曲",
                           systemImage: isFavorite(song) ? "heart.slash" : "heart") { onFavorite(song) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8)).frame(width: 28, height: 44)
                }.accessibilityLabel("更多操作：" + song.title)
            }.padding(.vertical, 5)
            Rectangle().fill(.white.opacity(0.18)).frame(height: 0.5).padding(.leading, 60)
        }
    }

    @MainActor private func loadImmersiveArtwork() async {
        immersiveImage = nil
        immersiveColor = Color(red: 0.12, green: 0.16, blue: 0.22)
        let image: UIImage?
        if let fixedArtwork {
            image = UIImage(named: fixedArtwork)
        } else if let url = headerCover, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            if let data = await StudioArtworkRepository.shared.data(for: url) {
                image = UIImage(data: data)
            } else { image = nil }
        } else { image = nil }
        guard !Task.isCancelled, let image else { return }
        immersiveImage = image
        updateImmersiveColor(image)
    }

    private func updateImmersiveColor(_ image: UIImage) {
        if let input = CIImage(image: image) {
            let filter = CIFilter.areaAverage()
            filter.inputImage = input
            filter.extent = input.extent
            if let output = filter.outputImage {
                var rgba = [UInt8](repeating: 0, count: 4)
                let context = CIContext(options: [.workingColorSpace: NSNull()])
                rgba.withUnsafeMutableBytes { buffer in
                    guard let address = buffer.baseAddress else { return }
                    context.render(output, toBitmap: address, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                }
                let r = Double(rgba[0]) / 255, g = Double(rgba[1]) / 255, b = Double(rgba[2]) / 255
                let peak = max(r, max(g, b))
                let scale = peak > 0.38 ? 0.38 / peak : 1
                immersiveColor = Color(red: max(0.035, r * scale), green: max(0.035, g * scale), blue: max(0.035, b * scale))
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19))
                    .frame(width: 44, height: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("返回")
            Spacer(minLength: 0)
            Text(visibleTitle.count > 16 ? "" : visibleTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(MXLight.ink)
                .lineLimit(1)
            Spacer(minLength: 0)
            Menu {
                if let first = tracks.first {
                    Button("播放全部", systemImage: "play.fill") {
                        onPlay(first, tracks)
                    }
                    Button("随机播放", systemImage: "shuffle") {
                        if let random = tracks.randomElement() { onPlay(random, tracks) }
                    }
                }
                Button("返回", systemImage: "chevron.left") { dismiss() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 21, weight: .semibold))
                    .frame(width: 40, height: 42, alignment: .trailing)
            }
        }
        .foregroundStyle(MXLight.ink)
        .padding(.horizontal, 24)
        .padding(.top, 5)
    }

    private var playlistIntro: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top, spacing: 18) {
                if let artwork = fixedArtwork {
                    HomeArtwork(name: artwork).frame(width: 135, height: 135)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if case .musicCategory(_, _, let artwork, _) = route, !artwork.isEmpty {
                    Image(artwork).resizable().scaledToFill().frame(width: 135, height: 135)
                        .clipped().clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    MXLightArtwork(url: headerCover, size: 135, variant: 0, kind: .playlist)
                        .shadow(color: MXLight.shadow, radius: 12, y: 5)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let playlistInfo {
                        HStack(spacing: 5) {
                            MXStudioSourceMark(source: playlistInfo.source)
                            Text("推荐歌单").font(.system(size: 12)).foregroundStyle(MXLight.muted)
                        }
                    }
                    Text(contentTitle)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(MXLight.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(tracks.count) 首歌曲")
                        .font(.system(size: 13)).foregroundStyle(MXLight.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let info = playlistInfo, let description = info.description,
               !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(description)
                    .font(.system(size: 13)).foregroundStyle(MXLight.muted)
                    .lineLimit(3)
            }
            playActions
        }
    }

    private var albumIntro: some View {
        VStack(spacing: 12) {
            MXLightArtwork(url: headerCover, size: 224, variant: 3, kind: .album)
                .shadow(color: MXLight.shadow, radius: 14, y: 7)
                .padding(.top, 4)
            Text(contentTitle)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(MXLight.ink)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            if let albumArtist {
                Text(albumArtist)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(MXLight.teal)
            }
            Text("专辑 · \(tracks.count) 首")
                .font(.system(size: 13))
                .foregroundStyle(MXLight.muted)
            HStack(spacing: 12) {
                Button {
                    if let first = tracks.first { onPlay(first, tracks) }
                } label: {
                    Label("播放全部", systemImage: "play.fill")
                }
                .buttonStyle(MXReferencePill(isPrimary: true))
                .disabled(tracks.isEmpty)
                Button {
                    for track in tracks where !isFavorite(track) {
                        onFavorite(track)
                    }
                } label: {
                    Label("收藏歌曲", systemImage: "heart")
                }
                .buttonStyle(MXReferencePill(isPrimary: false))
                .disabled(tracks.isEmpty)
            }
            .padding(.top, 12)
        }
        .frame(maxWidth: .infinity)
    }

    private var artistIntro: some View {
        VStack(spacing: 12) {
            Group {
                if let artistImage {
                    Image(uiImage: artistImage).resizable().interpolation(.high).scaledToFill()
                } else {
                    MXStudioPlaceholder(kind: .artist)
                }
            }
            .frame(width: artistShortSide >= 400 ? 148 : 104, height: artistShortSide >= 400 ? 148 : 104)
            .clipShape(Circle())
            .padding(.top, 6)
            Text(contentTitle).font(.system(size: 30, weight: .bold)).foregroundStyle(.black)
            Text("歌手 · \(tracks.count) 首相关歌曲")
                .font(.system(size: 13)).foregroundStyle(.gray)
            artistActions(dark: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
    }

    private var immersiveArtistHeader: some View {
        let width = UIScreen.main.bounds.width
        return VStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                if let artistImage {
                    Image(uiImage: artistImage).resizable().interpolation(.high).scaledToFill()
                        .frame(width: width, height: width * 1.08).clipped()
                }
                LinearGradient(stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .clear, location: 0.42),
                    .init(color: immersiveColor.opacity(0.45), location: 0.72),
                    .init(color: immersiveColor, location: 1)
                ], startPoint: .top, endPoint: .bottom)
                VStack(spacing: 6) {
                    Text(contentTitle).font(.system(size: 34, weight: .bold))
                        .multilineTextAlignment(.center).foregroundStyle(.white)
                    Text("\(tracks.count) 首相关歌曲")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.70))
                }.padding(.horizontal, 20).padding(.bottom, 12)
            }.frame(width: width, height: width * 1.08).clipped()
            artistActions(dark: true)
        }.padding(.bottom, 12)
    }

    private func artistActions(dark: Bool) -> some View {
        HStack(spacing: 22) {
            Button {
                if let first = tracks.first { onPlay(first, tracks) }
            } label: {
                Image(systemName: "play.fill").font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(dark ? immersiveColor : .white)
                    .frame(width: 70, height: 70)
                    .background(dark ? Color.white : Color.blue, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("播放全部")
            Button {
                let shuffled = tracks.shuffled()
                if let first = shuffled.first { onPlay(first, shuffled) }
            } label: {
                Image(systemName: "shuffle").font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(dark ? Color.white : Color.blue)
                    .frame(width: 50, height: 50)
                    .background(dark ? Color.white.opacity(0.14) : Color.blue.opacity(0.09), in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("随机播放")
        }.disabled(tracks.isEmpty).opacity(tracks.isEmpty ? 0.55 : 1)
    }

    private struct ArtistAlbum: Identifiable {
        let title: String
        let artist: String
        let artwork: URL?
        var id: String { title + "|" + artist }
    }

    private var artistAlbums: [ArtistAlbum] {
        var seen = Set<String>()
        return tracks.compactMap { song in
            guard let name = song.album?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { return nil }
            let album = ArtistAlbum(title: name, artist: contentTitle, artwork: song.artworkURL)
            return seen.insert(name.lowercased()).inserted ? album : nil
        }
    }

    @ViewBuilder private func artistCollections(dark: Bool) -> some View {
        let foreground = dark ? Color.white : Color.black
        let secondary = dark ? Color.white.opacity(0.66) : Color.gray
        VStack(alignment: .leading, spacing: 24) {
            if !artistAlbums.isEmpty {
                Text("专辑").font(.system(size: 23, weight: .bold)).foregroundStyle(foreground)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(artistAlbums) { album in
                            MXStudioZoomButton(coverAspect: 1, action: { onOpen(.album(title: album.title, artist: album.artist)) }, sourceID: route.id + "-album-" + album.id) {
                                VStack(alignment: .leading, spacing: 6) {
                                    MXStudioRemoteCover(url: album.artwork, kind: .album)
                                        .frame(width: 146, height: 146).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .studioZoomCover(radius: 8)
                                    Text(album.title).font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(foreground).lineLimit(1)
                                    Text("专辑").font(.system(size: 12)).foregroundStyle(secondary)
                                }.frame(width: 146, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if !relatedArtistPlaylists.isEmpty {
                Text("相关歌单").font(.system(size: 23, weight: .bold)).foregroundStyle(foreground)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(relatedArtistPlaylists) { playlist in
                            MXStudioZoomButton(coverAspect: 1, action: { onOpen(.playlistByID(playlist)) }, sourceID: route.id + "-related-" + playlist.id) {
                                VStack(alignment: .leading, spacing: 6) {
                                    MXStudioRemoteCover(url: playlist.artworkURL, kind: .playlist)
                                        .frame(width: 146, height: 146).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .studioZoomCover(radius: 8)
                                    Text(playlist.name).font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(foreground).lineLimit(2)
                                    MXStudioSourceMark(source: playlist.source, tint: secondary)
                                }.frame(width: 146, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }.padding(.top, 30)
    }

    @MainActor private func loadArtistArtwork() async {
        let started = ContinuousClock.now
        var best: MXArtistPreparedArtwork?
        var tried = Set<URL>()
        func tryImage(_ url: URL) async {
            guard !Task.isCancelled, tried.insert(url).inserted else { return }
            if let candidate = await MXArtistArtworkCache.shared.image(for: url),
               candidate.shortSide > (best?.shortSide ?? 0) {
                best = candidate
            }
        }
        // A card's real portrait takes priority; do not wait on a second
        // platform's artist search before attempting the known source.
        if case .studio(let dest) = route, let url = dest.artwork {
            if url.host?.contains("kugou") == true, url.path.contains("/240/"),
               let large = URL(string: url.absoluteString.replacingOccurrences(of: "/240/", with: "/1000/")) {
                await tryImage(large)
            }
            if (best?.shortSide ?? 0) < 1000 { await tryImage(url) }
        }
        if (best?.shortSide ?? 0) < 1000,
           !Task.isCancelled,
           let url = try? await NetEaseNativeAPIClient().studioArtistArtwork(name: contentTitle) {
            if var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                var query = (parts.queryItems ?? []).filter { $0.name != "param" }
                query.append(URLQueryItem(name: "param", value: "1200y1200"))
                parts.queryItems = query
                if let large = parts.url { await tryImage(large) }
            }
            if (best?.shortSide ?? 0) < 1000 { await tryImage(url) }
        }
        // Never replace the entire artist header during the native push.
        let earliest = started.advanced(by: .milliseconds(500))
        if ContinuousClock.now < earliest { try? await ContinuousClock().sleep(until: earliest) }
        guard !Task.isCancelled, let best else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            artistImage = best.image
            artistShortSide = best.shortSide
            if best.shortSide >= 1000 {
                immersiveColor = Color(red: best.rgb.0, green: best.rgb.1, blue: best.rgb.2)
            }
            onArtistImmersion(best.shortSide >= 1000)
        }
    }

    private var dailyIntro: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 22)
                    .fill(MXLight.ochre)
                Circle()
                    .fill(MXLight.teal)
                    .frame(width: 106, height: 106)
                    .offset(x: 285, y: -72)
                VStack(alignment: .leading, spacing: 7) {
                    Text(Date().formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                        .font(.system(size: 12))
                        .foregroundStyle(MXLight.ink.opacity(0.7))
                    Text("今天，听点好的。")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(MXLight.ink)
                    Text("推荐合集 · \(tracks.count) 首")
                        .font(.system(size: 12))
                        .foregroundStyle(MXLight.ink)
                }
                .padding(20)
            }
            .frame(height: 160)
            .clipped()
            Text("音乐来自在线平台推荐合集；不是基于个人历史训练的算法推荐。")
                .font(.system(size: 12))
                .foregroundStyle(MXLight.muted)
            playActions
        }
    }

    private var chartIntro: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                chartTile("热歌榜", sub: "Top 50", icon: "music.note",
                          color: MXLight.pink)
                chartTile("飙升榜", sub: "热度上升", icon: "arrow.up.right",
                          color: MXLight.cream)
                chartTile("新歌榜", sub: "最新 50 首", icon: "opticaldisc",
                          color: MXLight.ochre)
            }
            HStack(spacing: 12) {
                Button {
                    if let first = tracks.first { onPlay(first, tracks) }
                } label: { Label("播放榜单", systemImage: "play.fill") }
                    .buttonStyle(MXReferencePill(isPrimary: true))
                    .disabled(tracks.isEmpty)
                Text("在线更新")
                    .font(.system(size: 12))
                    .foregroundStyle(MXLight.muted)
            }
        }
    }

    private func chartTile(_ title: String, sub: String, icon: String, color: Color) -> some View {
        Button {
            chart = title
            Task { await loadChart(title) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(sub).font(.system(size: 10))
                    .foregroundStyle(MXLight.muted)
            }
            .foregroundStyle(MXLight.ink)
            .padding(11)
            .frame(maxWidth: .infinity)
            .frame(height: 110)
            .background(color, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .stroke(chart == title ? MXLight.red : .clear, lineWidth: 1.5))
        }.buttonStyle(.plain)
    }

    private var playActions: some View {
        HStack(spacing: 12) {
            Button {
                if let first = tracks.first { onPlay(first, tracks) }
            } label: { Label("播放全部", systemImage: "play.fill") }
                .buttonStyle(MXReferencePill(isPrimary: true))
                .disabled(tracks.isEmpty)
            Button {
                if let random = tracks.randomElement() { onPlay(random, tracks) }
            } label: { Label("随机播放", systemImage: "shuffle") }
                .buttonStyle(MXReferencePill(isPrimary: false))
                .disabled(tracks.isEmpty)
        }
        .padding(.top, 6)
    }

    private var songListSection: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isArtist ? "热门歌曲" : isAlbum ? "曲目" :
                     isDaily ? "今日歌曲" : isCharts ? chart + " TOP 50" : "歌曲列表")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(isArtist ? Color.black : MXLight.headingMuted)
                Spacer()
                Text("共 \(tracks.count) 首")
                    .font(.system(size: 12)).foregroundStyle(MXLight.muted)
            }
            .padding(.bottom, 4)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, song in
                HStack(spacing: 8) {
                    Text("\(index + 1)")
                        .font(.system(size: 13, weight: index < 3 ? .bold : .regular))
                        .foregroundStyle(index < 3 ? (isArtist ? Color.blue : MXLight.red) : MXLight.muted)
                        .frame(width: 18)
                    MXLightTrackRow(
                        track: MXLightTrack(
                            id: stableID(song), title: song.title, artist: song.artist,
                            album: song.album ?? "", artworkURL: song.artworkURL,
                            duration: song.duration, source: song.source
                        ),
                        index: index,
                        onPlay: { onPlay(song, tracks) },
                        onFavorite: { onFavorite(song) },
                        favorite: isFavorite(song),
                        isCurrent: stableID(song) == currentTrackID,
                        isPlaying: isPlaying, studioPalette: isArtist
                    )
                }
            }
        }
        .padding(.top, 27)
    }

    private var playlistGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                            GridItem(.flexible(), spacing: 14)], spacing: 18) {
            ForEach(Array(playlists.enumerated()), id: \.element.id) { index, playlist in
                MXStudioZoomButton(coverAspect: 1, action: { onOpen(.playlistByID(playlist)) }, sourceID: route.id + "-grid-" + playlist.id) {
                    VStack(alignment: .leading, spacing: 7) {
                        GeometryReader { proxy in
                            MXLightArtwork(url: playlist.artworkURL,
                                           size: proxy.size.width, variant: index, kind: .playlist)
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .studioZoomCover(radius: 8)
                        Text(playlist.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MXLight.ink)
                            .lineLimit(2)
                        HStack(spacing: 5) {
                            MXStudioSourceMark(source: playlist.source)
                            if let count = playlist.trackCount {
                                Text("\(count) 首").font(.system(size: 12)).foregroundStyle(MXLight.muted)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
        }
    }

    private func stableID(_ song: MusicSong) -> Int {
        let hash = song.id.utf8.reduce(UInt64(14695981039346656037)) {
            ($0 ^ UInt64($1)) &* 1099511628211
        }
        return Int(hash & 0x7FFFFFFFFFFFFFFF)
    }

    @MainActor private func loadChart(_ name: String) async {
        isLoading = true
        defer { isLoading = false }
        let updated = (try? await MusicCatalogSearchEngine().toplist(name, count: 50)) ?? []
        if !updated.isEmpty { tracks = updated }
    }

    private func dailySelection(_ songs: [MusicSong]) -> [MusicSong] {
        func key(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.lowercased()
                .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        var preferred: [MusicSong] = []
        var overflow: [MusicSong] = []
        for song in songs {
            let artist = key(song.artist)
            let identity = key(song.title) + "|" + artist
            guard seen.insert(identity).inserted else { continue }
            if counts[artist, default: 0] < 3 {
                preferred.append(song)
                counts[artist, default: 0] += 1
            } else {
                overflow.append(song)
            }
        }
        return Array((preferred + overflow).prefix(30))
    }

    private func cachedCloudTracks() async -> [MusicSong]? {
        let api = StudioContentAPI()
        switch route {
        case .playlistByID(let playlist):
            return await api.cached([MusicSong].self, operation: "playlist", platform: playlist.source.rawValue,
                                    identity: playlist.sourceID, limit: 100)
        case .musicCategory(_, let subtitle, _, let keyword):
            guard subtitle != "歌手" else { return nil }
            return await api.cached([MusicSong].self, operation: subtitle == "场景歌单" ? "scene" : "genre",
                                    keyword: keyword, limit: 50)
        case .playlist(let keyword):
            return await api.cached([MusicSong].self, operation: "scene", keyword: keyword, limit: 50)
        case .chart(let name):
            return await api.cached([MusicSong].self, operation: "chart", keyword: name, limit: 50)
        case .charts:
            return await api.cached([MusicSong].self, operation: "chart", keyword: chart, limit: 50)
        case .newReleases:
            return await api.cached([MusicSong].self, operation: "chart", keyword: "新歌榜", limit: 50)
        case .daily:
            return await api.cached([MusicSong].self, operation: "daily", limit: 50)
        default: return nil
        }
    }

    @MainActor private func load(forceRefresh: Bool = false) async {
        isLoading = true
        errorText = nil
        let cacheKey = "detail|" + (UserDefaults.standard.string(forKey: "studioServer") ?? StudioServer.defaultAddress) + "|" + route.id
        let isLocal: Bool
        switch route {
        case .featuredPick: isLocal = true
        case .studio(let dest): isLocal = dest.item == nil && dest.tracks != nil
        default: isLocal = false
        }
        if !isLocal {
            if case .studio(let dest) = route, let saved = dest.cachedSongs(), !saved.isEmpty { tracks = saved }
            else if let saved = await cachedCloudTracks(), !saved.isEmpty { tracks = saved }
            else if let saved = await StudioPersistentStore.shared.read([MusicSong].self,key: cacheKey), !saved.isEmpty { tracks = saved }
        }
        if isDaily { tracks = dailySelection(tracks) }
        let lastGood = tracks
        if !tracks.isEmpty { isLoading = false }
        defer { isLoading = false }
        let catalog = MusicCatalogSearchEngine()
        do {
            switch route {
            case .studio(let dest): tracks = try await dest.load()
            case .daily:
                tracks = try await catalog.dailyRecommendedSongs(count: 50)
            case .featuredPick:
                tracks = favorites
            case .charts:
                tracks = try await catalog.toplist(chart, count: 50, forceRefresh: forceRefresh)
            case .chart(let name):
                chart = name
                tracks = try await catalog.toplist(name, count: 50, forceRefresh: forceRefresh)
            case .newReleases:
                tracks = try await catalog.toplist("新歌榜", count: 50, forceRefresh: forceRefresh)
                MusicSourceDiagnostics.shared.record(event: "chart-display", source: "light", provider: "新歌榜", duration: 0, result: "loaded", detail: "qq=\(tracks.filter { $0.source == .qq }.count) netease=\(tracks.filter { $0.source == .netease }.count)")
                for (index, song) in tracks.prefix(10).enumerated() {
                    MusicSourceDiagnostics.shared.record(event: "chart-display-track", source: song.source.rawValue, provider: "新歌榜", duration: 0, result: "loaded", detail: "rank=\(index + 1) title=\(song.title) artist=\(song.artist)")
                }
            case .featuredPlaylists, .playlists:
                playlists = try await catalog.featuredPlaylists(count: 30, forceRefresh: forceRefresh)
            case .playlistByID(let playlist):
                tracks = try await catalog.playlistTracks(
                    playlistID: playlist.sourceID, source: playlist.source, count: 100, forceRefresh: true)
            case .playlist(let name):
                tracks = try await catalog.playlistTracks(keyword: name, count: 50, forceRefresh: forceRefresh)
            case .album(let title, let artist):
                let netease = (try? await catalog.search(
                    keyword: title, source: .netease, count: 50, albumOnly: true)) ?? []
                let qq = (try? await catalog.search(
                    keyword: title, source: .qq, count: 50, albumOnly: true)) ?? []
                var ids = Set<String>()
                tracks = (netease + qq).filter {
                    ($0.album ?? "").localizedCaseInsensitiveContains(title)
                    && $0.artist.localizedCaseInsensitiveContains(artist)
                    && ids.insert($0.id).inserted
                }
            case .albums:
                errorText = "请从首页的精选专辑进入具体专辑"
            case .musicCategory(_, let subtitle, _, let keyword):
                if subtitle == "歌手" {
                    let netease = (try? await catalog.search(
                        keyword: keyword, source: .netease, count: 50)) ?? []
                    let qq = (try? await catalog.search(
                        keyword: keyword, source: .qq, count: 50)) ?? []
                    var ids = Set<String>()
                    tracks = (netease + qq).filter {
                        $0.artist.localizedCaseInsensitiveContains(keyword)
                        && ids.insert($0.id).inserted
                    }
                } else if subtitle == "场景歌单" {
                    tracks = try await StudioContentAPI().request([MusicSong].self, operation: "scene", keyword: keyword, limit: 50, refresh: true)
                } else {
                    tracks = try await catalog.categoryTracks(keyword: keyword, count: 50)
                }
            }
            if isDaily { tracks = dailySelection(tracks) }
            if isArtist {
                var seen = Set<String>()
                tracks = Array(tracks.filter { seen.insert($0.id).inserted }.prefix(30))
            }
            if !isLocal {
                if tracks.isEmpty && !lastGood.isEmpty { tracks = lastGood }
                if !tracks.isEmpty {
                    await StudioPersistentStore.shared.write(tracks,key: cacheKey)
                    let snapshot = tracks
                    Task(priority: .utility) { await StudioHomePrewarmer.shared.cache(snapshot) }
                }
            }
            if tracks.isEmpty && playlists.isEmpty && errorText == nil && !isLocal {
                errorText = "暂无可展示内容，请稍后重试"
            }
        } catch {
            if tracks.isEmpty && !lastGood.isEmpty { tracks = lastGood }
            if tracks.isEmpty && playlists.isEmpty && !Task.isCancelled { errorText = "加载失败，请稍后重试" }
        }
    }
}
