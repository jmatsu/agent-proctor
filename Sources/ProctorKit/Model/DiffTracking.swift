import Foundation

/// その差分をどう扱ったか。
///
/// **「数えたら 0 だった」と「数えていない」を混ぜない。** 混ぜると、
/// まだ手を付けていない worktree と、数えるのをやめたリポジトリの worktree が
/// 同じ「変更なし」に見え、片付けてよい場所として並んでしまう。
///
/// 数えていない理由まで分けているのは、**出す言葉が変わるから**。
/// git が答えなかったのは事故で、設定で数えなかったのは本人が決めたこと。
/// 同じ見た目にすると、自分で切ったことを不具合として読むことになる。
public enum DiffTracking: String, Codable {
    /// 数えた。`diff` の値はそのまま信じてよい
    case counted
    /// git が答えなかった。読めない worktree や壊れた index
    case unavailable
    /// 設定で数えなかった (`GitScanSettings`)
    case optedOut = "opted-out"

    /// `diff` の値に意味があるか
    public var isKnown: Bool { self == .counted }
}

/// リポジトリ1つで working tree を歩くのにかかった時間。
///
/// 「重いリポジトリでは数えない」を決めるための実測値。**真偽ではなく実測を持つ。**
/// 境目は人が動かせるつまみなので、真偽で覚えると、つまみを動かした瞬間に
/// もう一度測り直すまで新しい境目が効かない。
///
/// 台帳に置くのは、CLI が一回きりで終わるため。プロセスの中に覚えても
/// `proctor ls` では毎回が「最初の1回」になり、いつまでも測り続けることになる。
public struct RepoScanCost: Codable, Equatable {
    /// かかった時間 (ミリ秒)。
    ///
    /// **秒 (Double) では持たない。** 台帳は値の比較で「変わったか」を見ており
    /// (LedgerStore.withLock)、そこに Double を入れると前提が崩れる
    public var millis: Int
    /// 測った時刻 (epoch 秒)。古い測定は当てにしないための目印
    public var measuredAt: Int

    public init(millis: Int, measuredAt: Int) {
        self.millis = millis
        self.measuredAt = measuredAt
    }
}
