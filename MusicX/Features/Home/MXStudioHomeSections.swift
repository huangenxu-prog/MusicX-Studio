import SwiftUI
import UIKit

struct MXStudioCover: Identifiable {
    let title: String
    let asset: String
    let keyword: String
    let isScene: Bool
    var id: String { asset }

    static let scenes: [Self] = [
        .init(title: "清晨醒脑", asset: "studio_scene_morning", keyword: "清晨醒脑", isScene: true),
        .init(title: "午后咖啡", asset: "studio_scene_coffee", keyword: "午后咖啡", isScene: true),
        .init(title: "夜读时光", asset: "studio_scene_reading", keyword: "夜读时光", isScene: true),
        .init(title: "海边漫听", asset: "studio_scene_seaside", keyword: "海边漫听", isScene: true),
        .init(title: "山野远行", asset: "studio_scene_mountain", keyword: "山野远行", isScene: true),
        .init(title: "雨天听歌", asset: "studio_scene_rain", keyword: "雨天听歌", isScene: true),
        .init(title: "深夜助眠", asset: "studio_scene_sleep", keyword: "深夜助眠", isScene: true),
        .init(title: "运动健身", asset: "studio_scene_fitness", keyword: "运动健身", isScene: true),
        .init(title: "工作专注", asset: "studio_scene_focus", keyword: "工作专注", isScene: true),
        .init(title: "驾车随听", asset: "studio_scene_drive", keyword: "驾车随听", isScene: true)
    ]
    static let categories: [Self] = [
        .init(title: "华语流行", asset: "studio_category_pop", keyword: "华语流行", isScene: false),
        .init(title: "经典老歌", asset: "studio_category_classic", keyword: "经典老歌", isScene: false),
        .init(title: "轻音乐", asset: "studio_category_light", keyword: "轻音乐", isScene: false),
        .init(title: "纯音乐", asset: "studio_category_instrumental", keyword: "纯音乐", isScene: false),
        .init(title: "摇滚", asset: "studio_category_rock", keyword: "摇滚", isScene: false),
        .init(title: "欧美", asset: "studio_category_western", keyword: "欧美音乐", isScene: false)
    ]
}

struct MXStudioCoverGrid: View {
    let title: String
    let covers: [MXStudioCover]
    let onOpen: (MXStudioCover) -> Void
    var onMore: (() -> Void)? = nil
    var horizontal = false
    var body: some View {
        if horizontal {
            MXStudioEditorialShelf(title: title, onMore: onMore) { width in
                ForEach(covers) { cover in
                    MXStudioZoomButton(coverAspect: 1, action: { onOpen(cover) }, sourceID: "home-cover-" + cover.id) {
                        MXStudioEditorialTile(title: cover.title, subtitle: "MusicX Studio", width: width) {
                            HomeArtwork(name: cover.asset)
                                .overlay(alignment: .topTrailing) {
                                    Text("MusicX Studio").font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(cover.asset == "studio_scene_morning" || cover.asset == "studio_category_light" ? Color.black.opacity(0.75) : .white)
                                        .shadow(color: .black.opacity(0.25), radius: 2)
                                        .padding(8)
                                }
                        }
                    }.buttonStyle(.plain)
                }
            }
        } else {
        VStack(alignment: .leading, spacing: 10) {
            MXStudioHomeTitle(title: title, onMore: onMore)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                ForEach(covers) { cover in
                    MXStudioZoomButton(coverAspect: 1.55, action: { onOpen(cover) }, sourceID: "grid-cover-" + cover.id) {
                        GeometryReader { proxy in
                            ZStack(alignment: .bottomLeading) {
                                Image(cover.asset).resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                                Text(cover.title).font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white).padding(12)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }.aspectRatio(1.55, contentMode: .fit)
                            .studioZoomCover(radius: 12)
                    }.buttonStyle(.plain).accessibilityLabel(cover.title)
                }
            }
        }.padding(.horizontal, 18)
        }
    }
}

enum MXStudioChart: String, CaseIterable, Identifiable {
    case hot, new, rising
    var id: String { rawValue }
    var title: String { switch self { case .hot: "热榜"; case .new: "新歌"; case .rising: "飙升" } }
    var subtitle: String { switch self { case .hot: "最受欢迎的歌曲"; case .new: "最新发布的音乐"; case .rising: "热度快速上升" } }
    var route: String { switch self { case .hot: "热歌榜"; case .new: "新歌榜"; case .rising: "飙升榜" } }
    var match: String { switch self { case .hot: "热"; case .new: "新歌"; case .rising: "飙升" } }
    var colors: [Color] { switch self {
        case .hot: [Color(red: 1, green: 0.29, blue: 0.32), Color(red: 0.75, green: 0.02, blue: 0.23)]
        case .new: [Color(red: 0.28, green: 0.61, blue: 0.98), Color(red: 0.04, green: 0.24, blue: 0.72)]
        case .rising: [Color(red: 0.57, green: 0.36, blue: 0.84), Color(red: 0.31, green: 0.11, blue: 0.58)]
    } }
}

struct MXStudioChartStrip: View {
    let onMore: () -> Void
    let onChart: (MXStudioChart, Bool) -> Void
    var body: some View {
        MXStudioEditorialShelf(title: "排行榜", onMore: onMore) { width in
            ForEach(MXStudioChart.allCases) { chart in
                MXStudioZoomButton(coverAspect: 1, action: { onChart(chart, false) }, sourceID: "home-chart-" + chart.id) {
                    MXStudioEditorialTile(title: chart.route, subtitle: chart.subtitle, width: width) {
                        HomeArtwork(name: "studio_chart_" + chart.rawValue)
                            .overlay(alignment: .topLeading) {
                                Text(chart == .hot ? "HOT" : chart == .new ? "NEW" : "RISE")
                                    .font(.system(size: width * 0.20, weight: .heavy))
                                    .foregroundStyle(.white).padding(.leading, 9).padding(.top, 24)
                            }
                            .overlay(alignment: .topTrailing) {
                                Text("MusicX Studio").font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.white).padding(8)
                            }
                    }
                }.buttonStyle(.plain)
            }
        }
    }
}

struct MXStudioArtistStrip: View {
    let items: [StudioItem]
    var title = "艺人代表作"
    let onOpen: (StudioItem) -> Void
    private var uniqueArtists: [StudioItem] {
        var seen = Set<String>()
        return items.filter { item in
            let key = item.title.precomposedStringWithCompatibilityMapping
                .lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            return key.isEmpty || seen.insert(key).inserted
        }
    }
    var body: some View {
        MXStudioEditorialShelf(title: title) { width in
            ForEach(uniqueArtists) { artist in
                MXStudioZoomButton(coverAspect: 1, action: { onOpen(artist) }, sourceID: "home-artist-" + artist.id) {
                    MXStudioEditorialTile(title: artist.title, subtitle: "代表作品", width: width) {
                        MXStudioRemoteCover(url: artist.artworkURL, symbol: "person.fill")
                    }
                }.buttonStyle(.plain)
            }
        }
    }
}

enum MXStudioEditorialMetrics {
    static var heroWidth: CGFloat { UIScreen.main.bounds.width * (434.0 / 709.0) }
    static var squareWidth: CGFloat { UIScreen.main.bounds.width * (283.0 / 709.0) }
    static let inset: CGFloat = 20
    static let spacing: CGFloat = 12
}

struct MXStudioEditorialShelf<Content: View>: View {
    let title: String
    var onMore: (() -> Void)? = nil
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            MXStudioHomeTitle(title: title, onMore: onMore)
                .padding(.horizontal, MXStudioEditorialMetrics.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: MXStudioEditorialMetrics.spacing) {
                    content(MXStudioEditorialMetrics.squareWidth)
                }
                .padding(.horizontal, MXStudioEditorialMetrics.inset)
            }
        }
    }
}

struct MXStudioEditorialTile<Cover: View>: View {
    let title: String
    let subtitle: String
    let width: CGFloat
    @ViewBuilder let cover: () -> Cover

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            cover()
                .frame(width: width, height: width)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .studioZoomCover(radius: 7)
                .padding(.bottom, 3)
            Text(title).font(.system(size: 14, weight: .medium))
                .foregroundStyle(.black).lineLimit(1)
            Text(subtitle).font(.system(size: 13))
                .foregroundStyle(.gray).lineLimit(1)
        }.frame(width: width, alignment: .leading)
    }
}

struct MXStudioRemoteCover: View {
    let url: URL?
    var symbol = "music.note"
    var kind: MXArtworkKind = .song
    var variant: Int = 0
    var song: MusicSong? = nil
    var body: some View {
        StudioCachedImage(url: url, song: song) { phase in
            if let image = phase.image { image.resizable().scaledToFill() }
            else {
                MXStudioPlaceholder(kind: symbol == "person.fill" ? .artist : symbol == "music.note.list" ? .playlist : kind,
                                    variant: variant)
            }
        }
    }
}

/// Additive shelves use the same dimensions, artwork, colors and native zoom
/// sources as the frozen editorial shelves; offscreen cards are lazy.
private struct MXStudioLazyEditorialShelf<Content: View>: View {
    let title: String
    var onMore: (() -> Void)? = nil
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            MXStudioHomeTitle(title: title, onMore: onMore)
                .padding(.horizontal, MXStudioEditorialMetrics.inset)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: MXStudioEditorialMetrics.spacing) {
                    content(MXStudioEditorialMetrics.squareWidth)
                }.padding(.horizontal, MXStudioEditorialMetrics.inset)
            }
        }
    }
}

struct MXStudioRecentShelf: View {
    let songs: [MXLightTrack]
    let onMore: () -> Void
    let onSong: (Int) -> Void

    var body: some View {
        if !songs.isEmpty {
            MXStudioLazyEditorialShelf(title: "最近播放", onMore: onMore) { width in
                ForEach(songs.prefix(24)) { track in
                    Button { onSong(track.id) } label: {
                        MXStudioEditorialTile(title: track.title, subtitle: track.artist, width: width) {
                            MXStudioRemoteCover(url: track.artworkURL, song: track.song)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct MXStudioSupplementalShelf: View {
    let section: StudioSection
    let onMore: (() -> Void)?
    let onOpen: (StudioItem) -> Void

    private var visible: [StudioItem] {
        section.items.filter { ["song", "album", "playlist", "artist", "category", "chart"].contains($0.kind) }
    }

    var body: some View {
        if !visible.isEmpty {
            MXStudioLazyEditorialShelf(title: section.name, onMore: onMore) { width in
                ForEach(visible) { item in
                    if item.kind == "song" {
                        Button { onOpen(item) } label: { tile(item, width: width) }
                            .buttonStyle(.plain)
                    } else {
                        MXStudioZoomButton(coverAspect: 1, action: { onOpen(item) },
                                           sourceID: "supplemental-" + section.id + "-" + item.id) {
                            tile(item, width: width)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func tile(_ item: StudioItem, width: CGFloat) -> some View {
        let kind: MXArtworkKind = item.kind == "album" ? .album :
            item.kind == "artist" ? .artist : item.kind == "song" ? .song : .playlist
        let subtitle = item.artist.isEmpty ? (item.kind == "album" ? "专辑" :
            item.kind == "artist" ? "代表作品" : "精选歌单") : item.artist
        return MXStudioEditorialTile(title: item.title, subtitle: subtitle, width: width) {
            MXStudioRemoteCover(url: item.artworkURL, kind: kind, song: item.song)
        }
    }
}

enum MXStudioFeatured: String, CaseIterable, Identifiable {
    case daily, favorites, shuffle, memories, chinese_hits, radio, instrumental, discover
    var id: String { rawValue }
    var asset: String { "studio_featured_" + rawValue }
    var title: String { switch self {
        case .daily: "每日推荐"
        case .favorites: "我喜欢"
        case .shuffle: "随心听"
        case .memories: "时光回响"
        case .chinese_hits: "华语金曲"
        case .radio: "私人电台"
        case .instrumental: "纯音乐时光"
        case .discover: "发现好音乐"
    } }
    var subtitle: String { switch self {
        case .daily: "每日更新，发现好音乐。"
        case .favorites: "好音乐，总在心里。"
        case .shuffle: "不必选择，让音乐自然流淌。"
        case .memories: "重温那些曾经打动你的旋律。"
        case .chinese_hits: "重温经典华语旋律。"
        case .radio: "从熟悉的歌手出发，连续聆听。"
        case .instrumental: "享受纯净的器乐旋律。"
        case .discover: "遇见尚未听过的音乐。"
    } }
}
