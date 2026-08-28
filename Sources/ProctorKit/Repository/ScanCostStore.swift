import Foundation

/// リポジトリごとに測った、差分を数える仕事の重さの置き場。
///
/// **台帳には入れない。** 台帳の更新時刻はサイドバーの「数え直せ」の合図に
/// なっているので、測るたびにそこへ書くと、測ったこと自体が数え直しを呼ぶ。
/// それを避けるために書き込みを間引くと、今度は間引きの期間だけ新しい測定が
/// 捨てられ、軽くなったリポジトリが重いまま据え置かれる。
/// **合図を持たないファイルに移せば、どちらも要らなくなる。**
///
/// 書くのはサイドバーだけ (CLI は重さを測らない)。台帳のような排他も要らず、
/// ここにあるのは測り直せば分かることだけなので、同時に書かれて負けても、
/// 次に数えたときにまた測る。
public enum ScanCostStore {
    /// リポジトリ本体のパス → 測った重さ。読めなければ空
    public static func read() -> [String: RepoScanCost] {
        JSONFile.read([String: RepoScanCost].self, from: Paths.scanCostFile) ?? [:]
    }

    /// 書けなくても黙って諦める。**ここは覚え書きであって台帳ではない。**
    /// 書けなければ次に数えるときにもう一度測るだけなので、
    /// 呼ぶ側に失敗を持ち帰らせても、できることがない
    public static func write(_ costs: [String: RepoScanCost]) {
        try? JSONFile.write(costs, to: Paths.scanCostFile,
                            errorKey: "error.scan_cost.write_failed")
    }
}
