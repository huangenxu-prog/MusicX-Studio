import Foundation

let favorites = Array(1...27)
precondition(LibraryQueue.successor(in: favorites, after: 7, loops: false) == 9)
precondition(LibraryQueue.successor(in: favorites, after: 26, loops: true) == 1)
precondition(LibraryQueue.successor(in: favorites, after: 26, loops: false) == nil)
precondition(LibraryQueue.successor(in: [Int](), after: 0, loops: true) == nil)
print("Queue successor checks passed")

precondition(MusicQuality.standard.lxQuality(supported: ["128k", "320k"]) == "128k")
precondition(MusicQuality.high.lxQuality(supported: ["128k", "320k"]) == "320k")
precondition(MusicQuality.lossless.lxQuality(supported: ["128k", "320k", "flac"]) == "flac")
precondition(MusicQuality.hires.lxQuality(supported: ["128k", "flac", "flac24bit"]) == "flac24bit")
precondition(MusicQuality.hires.lxQuality(supported: ["128k", "320k"]) == "320k")
precondition(MusicQuality.standard.lxQuality(supported: []) == "320k")
print("LX quality preference checks passed")

func fixture(_ source: MusicSource, _ index: Int, _ title: String, _ artist: String) -> MusicSong {
    MusicSong(source: source, sourceID: String(index), title: title, artist: artist,
              album: nil, artworkURL: nil, duration: nil, hash: nil, albumID: nil,
              pictureID: nil, lyricID: nil)
}
let wyChart = [
    fixture(.netease, 1, "冬天又来临", "罗言"),
    fixture(.netease, 2, "Hong Kong (feat. 王菲季候风)", "The Weeknd"),
    fixture(.netease, 3, "慌啥子嘛", "赵本山"),
    fixture(.netease, 4, "污点证人 (Live)", "薛之谦"),
    fixture(.netease, 5, "无 意", "加木/Demxntia")
]
let qqChart = [
    fixture(.qq, 1, "慌啥子嘛", "赵本山"),
    fixture(.qq, 2, "Hong Kong (feat. 王菲季候风)", "The Weeknd"),
    fixture(.qq, 3, "Hot Shot", "喻言"),
    fixture(.qq, 4, "宿命之外", "时代少年团"),
    fixture(.qq, 5, "你的名字", "鹭卓")
]
let fused = MusicChartFusion.merge(netease: wyChart, qq: qqChart, limit: 6)
precondition(fused.map(\.title) == ["冬天又来临", "慌啥子嘛", "Hong Kong (feat. 王菲季候风)", "Hot Shot", "污点证人 (Live)", "宿命之外"])
precondition(fused.map(\.source) == [.netease, .qq, .netease, .qq, .netease, .qq])
precondition(MusicChartFusion.merge(netease: wyChart, qq: [], limit: 50) == wyChart)
precondition(MusicChartFusion.merge(netease: [], qq: qqChart, limit: 50) == qqChart)
precondition(MusicChartFusion.merge(netease: wyChart, qq: qqChart, limit: 0).isEmpty)
let largeWY = (1...50).map { fixture(.netease, $0, "WY \($0)", "WY") }
let largeQQ = (1...50).map { fixture(.qq, $0, "QQ \($0)", "QQ") }
let large = MusicChartFusion.merge(netease: largeWY, qq: largeQQ, limit: 50)
precondition(large.count == 50 && large.filter { $0.source == .qq }.count == 25)
precondition(MusicChartFusion.merge(netease: largeWY, qq: largeWY, limit: 50) == largeWY)
print("Chart fusion regression checks passed")


// Four exclusive playback modes, natural end versus manual navigation.
precondition(PlaybackOrder(stored: 99) == .sequential)
precondition(PlaybackOrder.sequential.next == .listLoop)
precondition(PlaybackOrder.listLoop.next == .singleLoop)
precondition(PlaybackOrder.singleLoop.next == .shuffle)
precondition(PlaybackOrder.shuffle.next == .sequential)
precondition(PlaybackOrder.sequential.finishIndex(count: 3, index: 0) == 1)
precondition(PlaybackOrder.sequential.finishIndex(count: 3, index: 2) == nil)
precondition(PlaybackOrder.listLoop.finishIndex(count: 3, index: 2) == 0)
precondition(PlaybackOrder.listLoop.finishIndex(count: 1, index: 0) == 0)
precondition(PlaybackOrder.singleLoop.finishIndex(count: 3, index: 1) == 1)
precondition(PlaybackOrder.singleLoop.adjacentIndex(count: 3, index: 1, offset: 1) == 2)
precondition(PlaybackOrder.listLoop.adjacentIndex(count: 3, index: 0, offset: -1) == 2)
precondition(PlaybackOrder.sequential.failureIndices(count: 3, index: 2).isEmpty)
precondition(PlaybackOrder.listLoop.failureIndices(count: 3, index: 2) == [0,1])
precondition(PlaybackOrder.singleLoop.failureIndices(count: 3, index: 1).isEmpty)
precondition(PlaybackOrder.sequential.finishIndex(count: 0, index: 0) == nil)
var visited = Set<Int>()
var current = 1
var heard = Set([current])
for _ in 0..<3 {
    let options = ShuffleCycle.candidates(in: [1,2,3,4], current: current, visited: &visited)
    precondition(!options.isEmpty && options.allSatisfy { !heard.contains($0) })
    current = options[0]
    visited.insert(current)
    heard.insert(current)
}
precondition(heard.count == 4)
let secondCycle = ShuffleCycle.candidates(in: [1,2,3,4], current: current, visited: &visited)
precondition(secondCycle.count == 3 && !secondCycle.contains(current))
let one = ShuffleCycle.candidates(in: [current], current: current, visited: &visited)
precondition(one.isEmpty)
print("Four playback modes, EOF boundaries, failure order and shuffle cycle passed")


// Automatic quality: preserve real search metadata and keep older backups valid.
let qualityFixture = Data(#"{"source":"wy","sourceID":"123","title":"fixture","artist":"artist","qualitys":{"128k":{"sizeStr":"3 MB"},"320k":{"sizeStr":null},"flac":{"hash":"format-specific"},"flac24bit":{}}}"#.utf8)
let qualitySong = try JSONDecoder().decode(MusicSong.self, from: qualityFixture)
precondition(MusicQuality.lossless.automaticCandidates(advertised: qualitySong.advertisedQualities) == [.lossless,.high,.standard])
precondition(MusicQuality.high.automaticCandidates(advertised: qualitySong.advertisedQualities) == [.high,.standard])
precondition(MusicQuality.lossless.automaticCandidates(advertised: ["320k"]) == [.high,.standard])
precondition(MusicQuality.lossless.automaticCandidates(advertised: []) == [.standard])
precondition(MusicQuality.standard.automaticCandidates(advertised: qualitySong.advertisedQualities) == [.standard])
let legacyQualitySong = try JSONDecoder().decode(MusicSong.self, from: Data(#"{"source":"wy","sourceID":"123","title":"old","artist":"artist"}"#.utf8))
precondition(legacyQualitySong.advertisedQualities.isEmpty)
let roundTripQualitySong = try JSONDecoder().decode(MusicSong.self, from: JSONEncoder().encode(qualitySong))
precondition(roundTripQualitySong.advertisedQualities == qualitySong.advertisedQualities)
print("Automatic quality priority, legacy compatibility and metadata round trip passed")

precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: 0, duration: 240) == nil)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: 229.9, duration: 240) == nil)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: 230, duration: 240) == 1)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 2, position: 239, duration: 240) == nil)
precondition(PlaybackOrder.listLoop.prefetchIndex(count: 3, index: 2, position: 239, duration: 240) == 0)
precondition(PlaybackOrder.listLoop.prefetchIndex(count: 1, index: 0, position: 239, duration: 240) == nil)
precondition(PlaybackOrder.singleLoop.prefetchIndex(count: 3, index: 0, position: 239, duration: 240) == nil)
precondition(PlaybackOrder.shuffle.prefetchIndex(count: 3, index: 0, position: 239, duration: 240) == nil)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: 240, duration: 240) == nil)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: .nan, duration: 240) == nil)
precondition(PlaybackOrder.sequential.prefetchIndex(count: 3, index: 0, position: 0, duration: 0) == nil)
print("PREFETCH_POLICY_11_OK")

let parsed = TimedLyrics.parse("[ar:歌手]\n[00:12.5]后面\n[00:01.00][00:03.20]前面\n[OFFSET:500]")
precondition(parsed.map(\.text) == ["前面", "前面", "后面"])
precondition(zip(parsed.map(\.time), [0.5,2.7,12.0]).allSatisfy { abs($0.0 - $0.1) < 0.000001 })
precondition(TimedLyrics.parse("] malformed [00:01.00]bad\n[NaN:1]bad\n[00:inf]bad\n[00:60]bad\n[00:01.00]").isEmpty)
precondition(TimedLyrics.parse("[offset:5000]\n[00:01.00]a").first?.time == 0)
precondition(TimedLyrics.parse("[00:02]a\n[00:02]b").map(\.text) == ["a", "b"])
print("TIMED_LYRICS_5_OK")

let repeatedChorus = TimedLyrics.parse("[00:36.20][01:45.10]同一句副歌")
precondition(repeatedChorus.map { TimedLyrics.seekTarget($0.time, duration: 180) } == [36.2, 105.1])
precondition(TimedLyrics.seekTarget(0, duration: 180) == 0)
precondition(TimedLyrics.seekTarget(180, duration: 180) == nil)
precondition(TimedLyrics.seekTarget(-1, duration: 180) == nil)
precondition(TimedLyrics.seekTarget(1, duration: 0) == nil)
precondition(TimedLyrics.seekTarget(.nan, duration: 180) == nil)
precondition(TimedLyrics.seekTarget(1, duration: .infinity) == nil)
