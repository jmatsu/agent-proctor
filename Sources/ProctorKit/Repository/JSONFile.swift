import Foundation

/// JSON のファイルを1つ、壊さずに置き換えるための道具。
///
/// 台帳・設定・測定の3つが同じ置き換え方をする。読み手はいつでも割り込むので、
/// **書きかけを見せない**ことだけは全員が守る必要がある。写しを3つ持つと、
/// 直すときに1つ取り残される (置き換えの作法は、間違えても静かに壊れる類の話)。
///
/// 何を書くか・書けなかったときどうするかは持たない。それは持ち主ごとに違う
/// (台帳は投げる、測定は諦めてよい)。
enum JSONFile {
    /// 人が開いて直せるように整形して書く。鍵の並びは型が決めた順のまま
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return encoder
    }()

    /// 読めなければ nil。無いのと壊れているのを区別しない
    /// (見分けたい持ち主は、自分で `Data` から読んで分ければよい)
    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// 書いてから置き換える。
    ///
    /// 置き換えは rename(2) で原子的に行う。読み手が半端な JSON を見ることはない。
    /// FileManager.replaceItemAt は置換先が無いと失敗するのでこちらを使う
    /// (どのファイルも初回の書き込み時にはまだ存在しない)。
    ///
    /// - Parameter errorKey: 置き換えに失敗したときに投げる訳文の鍵。%@ に場所が入る
    static func write<T: Encodable>(_ value: T, to url: URL, errorKey: String) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try encoder.encode(value)
        let tmp = url.appendingPathExtension("tmp")
        try (data + Data("\n".utf8)).write(to: tmp)
        guard rename(tmp.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: tmp)
            throw ProctorError(Localized.text(errorKey, url.path))
        }
    }
}
