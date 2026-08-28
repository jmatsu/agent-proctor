import Foundation

/// 設定ファイルの出入り口。台帳の隣に `settings.json` として置く。
///
/// **台帳とは別のファイルにする。** 台帳は hooks がツール1回ごとに書き換える
/// もので、更新時刻がサイドバーの「数え直せ」の合図になっている。設定を
/// 同じファイルに入れると、つまみを1つ動かすたびにその合図が飛ぶ。
///
/// 排他も要らない。書くのは設定画面だけ (人が触る速さ) で、読むのはサイドバーが
/// 数え直すとき。半端な JSON を読ませないための入れ替えだけ台帳と揃える
/// (その作法は JSONFile が持っている)。
public enum SettingsStore {
    /// 読めなければ既定。**無い・壊れているを区別しない。**
    /// どちらも「まだ何も決めていない」と同じに扱ってよく、
    /// 設定が読めないからといって一覧を出せなくする理由がない
    public static func read() -> ProctorSettings {
        JSONFile.read(ProctorSettings.self, from: Paths.settingsFile) ?? ProctorSettings()
    }

    public static func write(_ settings: ProctorSettings) throws {
        try JSONFile.write(settings, to: Paths.settingsFile,
                           errorKey: "error.settings.write_failed")
    }

    /// 差分を数える設定だけを読む。呼ぶ側の大半はこれしか要らない
    public static func gitScan() -> GitScanSettings { read().gitScan }
}
