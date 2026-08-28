import Foundation

/// 設定ファイルの出入り口。台帳の隣に `settings.json` として置く。
///
/// **台帳とは別のファイルにする。** 台帳は hooks がツール1回ごとに書き換える
/// もので、更新時刻がサイドバーの「数え直せ」の合図になっている。設定を
/// 同じファイルに入れると、つまみを1つ動かすたびにその合図が飛ぶ。
///
/// 排他も要らない。書くのは設定画面だけ (人が触る速さ) で、読むのは
/// 一覧を出すとき。半端な JSON を読ませないための入れ替えだけ台帳と揃える。
public enum SettingsStore {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return encoder
    }()

    /// 読めなければ既定。**無い・壊れているを区別しない。**
    /// どちらも「まだ何も決めていない」と同じに扱ってよく、
    /// 設定が読めないからといって一覧を出せなくする理由がない
    public static func read() -> ProctorSettings {
        guard let data = try? Data(contentsOf: Paths.settingsFile),
              let settings = try? JSONDecoder().decode(ProctorSettings.self, from: data)
        else { return ProctorSettings() }
        return settings
    }

    public static func write(_ settings: ProctorSettings) throws {
        try FileManager.default.createDirectory(
            at: Paths.stateDir, withIntermediateDirectories: true)
        let data = try encoder.encode(settings)
        let tmp = Paths.stateDir.appendingPathComponent("settings.json.tmp")
        try (data + Data("\n".utf8)).write(to: tmp)
        // 置き換えは rename(2) で原子的に行う (台帳と同じ理由)。
        // 読み手が半端な JSON を見て既定に落ちることはない
        guard rename(tmp.path, Paths.settingsFile.path) == 0 else {
            try? FileManager.default.removeItem(at: tmp)
            throw ProctorError(
                Localized.text("error.settings.write_failed", Paths.settingsFile.path))
        }
    }

    /// 差分を数える設定だけを読む。呼ぶ側の大半はこれしか要らない
    public static func gitScan() -> GitScanSettings { read().gitScan }
}
