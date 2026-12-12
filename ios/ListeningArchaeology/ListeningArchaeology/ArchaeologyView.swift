import SwiftUI
import UniformTypeIdentifiers

// MARK: - 集計モデル（生データは保持しない）

struct TrackStat: Codable, Sendable {
    var artist: String
    var title: String
    var plays: Int = 0
    var msPlayed: Int = 0
    var skips: Int = 0
    var firstPlayed: String = ""   // yyyy-MM-dd
    var lastPlayed: String = ""

    var key: String { artist + "\u{1}" + title }
}

struct DayStat: Codable, Sendable {
    var plays: Int = 0
    var msPlayed: Int = 0
    /// その日の曲別再生数（key -> 回数）。上位表示に使う。
    var tracks: [String: Int] = [:]
}

struct ListeningAggregate: Codable, Sendable {
    var totalPlays: Int = 0
    var totalMs: Int = 0
    var firstDay: String = ""
    var lastDay: String = ""
    var tracks: [String: TrackStat] = [:]
    var days: [String: DayStat] = [:]
    var importedAt: Date = Date()
}

// MARK: - 履歴パーサ

enum HistoryParser {
    /// ZIP（Spotify Extended Streaming History）または JSON を集計する。
    static func parse(fileName: String, data: Data) throws -> ListeningAggregate {
        var jsonDatas: [Data] = []
        if fileName.lowercased().hasSuffix(".zip") {
            let zip = try ZipArchive(data: data)
            let candidates = zip.entries.filter { entry in
                !entry.isDirectory && entry.pathExtension == "json"
                    && (entry.fileName.hasPrefix("Streaming_History")
                        || entry.fileName.hasPrefix("endsong")
                        || entry.fileName.hasPrefix("StreamingHistory"))
            }
            let targets = candidates.isEmpty
                ? zip.entries.filter { !$0.isDirectory && $0.pathExtension == "json" }
                : candidates
            for entry in targets {
                if let extracted = try? zip.extract(entry, from: data) {
                    jsonDatas.append(extracted)
                }
            }
            if jsonDatas.isEmpty {
                throw ZipError.corrupt("ZIPの中に再生履歴JSONが見つかりませんでした")
            }
        } else {
            jsonDatas = [data]
        }

        var aggregate = ListeningAggregate()
        for jsonData in jsonDatas {
            try accumulate(jsonData: jsonData, into: &aggregate)
        }
        if aggregate.totalPlays == 0 {
            throw ZipError.corrupt("再生履歴として読める記録がありませんでした")
        }
        aggregate.importedAt = Date()
        return aggregate
    }

    private static func accumulate(jsonData: Data, into aggregate: inout ListeningAggregate) throws {
        guard let array = try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
            throw ZipError.corrupt("JSONの形式が想定と違います（配列ではありません）")
        }
        for item in array {
            // Extended形式と簡易形式の両対応
            let title = (item["master_metadata_track_name"] as? String)
                ?? (item["trackName"] as? String)
            let artist = (item["master_metadata_album_artist_name"] as? String)
                ?? (item["artistName"] as? String)
            guard let title, let artist, !title.isEmpty else { continue }
            let ms = (item["ms_played"] as? Int) ?? (item["msPlayed"] as? Int) ?? 0
            let ts = (item["ts"] as? String) ?? (item["endTime"] as? String) ?? ""
            let day = dayString(from: ts)
            let skipped = (item["skipped"] as? Bool)
                ?? ((item["reason_end"] as? String) == "fwdbtn")

            aggregate.totalPlays += 1
            aggregate.totalMs += ms
            if !day.isEmpty {
                if aggregate.firstDay.isEmpty || day < aggregate.firstDay {
                    aggregate.firstDay = day
                }
                if day > aggregate.lastDay { aggregate.lastDay = day }
            }

            let key = artist + "\u{1}" + title
            var stat = aggregate.tracks[key] ?? TrackStat(artist: artist, title: title)
            stat.plays += 1
            stat.msPlayed += ms
            if skipped { stat.skips += 1 }
            if !day.isEmpty {
                if stat.firstPlayed.isEmpty || day < stat.firstPlayed { stat.firstPlayed = day }
                if day > stat.lastPlayed { stat.lastPlayed = day }
            }
            aggregate.tracks[key] = stat

            if !day.isEmpty {
                var dayStat = aggregate.days[day] ?? DayStat()
                dayStat.plays += 1
                dayStat.msPlayed += ms
                dayStat.tracks[key, default: 0] += 1
                aggregate.days[day] = dayStat
            }
        }
    }

    /// ISO8601（UTC）または "yyyy-MM-dd HH:mm" を日本時間の日付に変換する。
    static func dayString(from ts: String) -> String {
        if ts.count >= 10, ts.contains("T") {
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: ts) {
                return Format.dayKey.string(from: date)
            }
            return String(ts.prefix(10))
        }
        if ts.count >= 10 {
            return String(ts.prefix(10))
        }
        return ""
    }
}

// MARK: - ストア

@MainActor
final class ListeningStore: ObservableObject {
    @Published var aggregate: ListeningAggregate? = nil
    @Published var isImporting = false
    @Published var statusMessage: String? = nil

    init() {
        aggregate = DocStore.load(ListeningAggregate.self, from: "listening-aggregate.json")
    }

    func importFile(url: URL) {
        isImporting = true
        statusMessage = "読み込み中…"
        let name = url.lastPathComponent
        Task {
            do {
                let data = try readScopedData(url)
                statusMessage = "集計中…（記録が多いと少し時間がかかります）"
                let result = try await Task.detached(priority: .userInitiated) {
                    try HistoryParser.parse(fileName: name, data: data)
                }.value
                aggregate = result
                DocStore.save(result, to: "listening-aggregate.json")
                statusMessage = nil
            } catch {
                statusMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
            isImporting = false
        }
    }

    func clear() {
        aggregate = nil
        DocStore.remove("listening-aggregate.json")
    }
}

// MARK: - 画面

struct ArchaeologyView: View {
    @EnvironmentObject private var store: ListeningStore
    @State private var showingImporter = false
    @State private var selectedDate = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceL) {
                    if let aggregate = store.aggregate {
                        summarySection(aggregate)
                        archaeologySection(aggregate)
                        buriedSection(aggregate)
                        skipSection(aggregate)
                    } else {
                        emptySection
                    }
                    if let message = store.statusMessage {
                        HStack(spacing: Theme.spaceS) {
                            if store.isImporting { ProgressView() }
                            Text(message).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(Theme.spaceM)
            }
            .background(Theme.pageBackground)
            .navigationTitle("聴取考古学")
            .toolbar {
                if store.aggregate != nil {
                    ToolbarItem(placement: .secondaryAction) {
                        Button(role: .destructive) {
                            store.clear()
                        } label: {
                            Label("集計を削除", systemImage: "trash")
                        }
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingImporter = true
                    } label: {
                        Label("履歴を読み込む", systemImage: "square.and.arrow.down")
                    }
                    .disabled(store.isImporting)
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.zip, .json]
            ) { result in
                if case .success(let url) = result {
                    store.importFile(url: url)
                }
            }
        }
    }

    private var emptySection: some View {
        VStack(alignment: .leading, spacing: Theme.spaceM) {
            Text("Spotifyの再生履歴から、\nあの日何を聴いていたかを掘り起こします")
                .font(.headline)
            Text("Extended Streaming History のZIP（またはJSON）を読み込むと、"
                 + "集計だけを端末内に保存します。生データは保持しません。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                showingImporter = true
            } label: {
                Label("履歴ZIP / JSONを選ぶ", systemImage: "folder")
                    .padding(.horizontal, Theme.spaceM)
            }
            .primaryButton()
        }
    }

    private func summarySection(_ aggregate: ListeningAggregate) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "履歴の概要")
            Card {
                VStack(spacing: Theme.spaceS) {
                    InfoRow(label: "総再生回数", value: "\(aggregate.totalPlays)回")
                    InfoRow(label: "総再生時間",
                            value: "\(aggregate.totalMs / 3_600_000)時間\((aggregate.totalMs / 60_000) % 60)分")
                    InfoRow(label: "曲の種類", value: "\(aggregate.tracks.count)曲")
                    InfoRow(label: "期間", value: "\(aggregate.firstDay) 〜 \(aggregate.lastDay)")
                }
            }
        }
    }

    private func archaeologySection(_ aggregate: ListeningAggregate) -> some View {
        let dayKey = Format.dayKey.string(from: selectedDate)
        let dayStat = aggregate.days[dayKey]
        let topTracks: [(stat: TrackStat, count: Int)] = (dayStat?.tracks ?? [:])
            .compactMap { key, count in
                aggregate.tracks[key].map { (stat: $0, count: count) }
            }
            .sorted { $0.count > $1.count }
            .prefix(10)
            .map { $0 }
        return VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "あの日、何を聴いていたか")
            HStack(spacing: Theme.spaceM) {
                DatePicker("日付", selection: $selectedDate, displayedComponents: .date)
                    .labelsHidden()
                Button("1年前の今日") {
                    if let date = Calendar.current.date(byAdding: .year, value: -1, to: Date()) {
                        selectedDate = date
                    }
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
            Card {
                if let dayStat {
                    VStack(alignment: .leading, spacing: Theme.spaceS) {
                        Text("\(dayKey) は \(dayStat.plays)回・\(dayStat.msPlayed / 60_000)分")
                            .font(.subheadline.weight(.medium))
                        ForEach(topTracks, id: \.stat.key) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.stat.title).font(.subheadline).lineLimit(1)
                                    Text(item.stat.artist)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("\(item.count)回")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                } else {
                    Text("この日の再生記録はありません。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func buriedSection(_ aggregate: ListeningAggregate) -> some View {
        // 2年以上聴いていないのに、かつて10回以上聴いた曲
        let cutoff = Format.dayKey.string(
            from: Calendar.current.date(byAdding: .year, value: -2, to: Date()) ?? Date())
        let buried = aggregate.tracks.values
            .filter { $0.plays >= 10 && !$0.lastPlayed.isEmpty && $0.lastPlayed < cutoff }
            .sorted { $0.plays > $1.plays }
            .prefix(10)
        return VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "埋もれた名曲", detail: "2年以上ご無沙汰")
            Card {
                if buried.isEmpty {
                    Text("該当する曲はありません。")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: Theme.spaceS) {
                        ForEach(Array(buried), id: \.key) { stat in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(stat.title).font(.subheadline).lineLimit(1)
                                    Text("\(stat.artist) ・ 最後に聴いたのは \(stat.lastPlayed)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("\(stat.plays)回")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            }
        }
    }

    private func skipSection(_ aggregate: ListeningAggregate) -> some View {
        let skippers = aggregate.tracks.values
            .filter { $0.plays >= 10 }
            .sorted {
                Double($0.skips) / Double($0.plays) > Double($1.skips) / Double($1.plays)
            }
            .prefix(10)
        return VStack(alignment: .leading, spacing: Theme.spaceS) {
            SectionLabel(title: "スキップ率の高い曲", detail: "10回以上再生")
            Card {
                VStack(spacing: Theme.spaceS) {
                    ForEach(Array(skippers), id: \.key) { stat in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(stat.title).font(.subheadline).lineLimit(1)
                                Text(stat.artist)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(Format.percent(Double(stat.skips) / Double(stat.plays)))
                                .font(.subheadline).foregroundStyle(Theme.accent)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
    }

}
