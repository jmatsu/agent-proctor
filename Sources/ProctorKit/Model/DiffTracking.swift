import Foundation

/// その差分をどう扱ったか。
///
/// **「数えたら 0 だった」と「数えていない」を混ぜない。** 混ぜると、
/// まだ手を付けていない worktree と、数えるのをやめたリポジトリの worktree が
/// 同じ「変更なし」に見え、片付けてよい場所として並んでしまう。
///
/// 数えていない理由まで分けているのは、**出す印が変わるから**。
/// 待っていれば数字になるのか、設定を戻すまで出ないのかで、読む人のすることが違う。
/// 同じ見た目にすると、自分で切ったことを不具合として読むことになる。
public enum DiffTracking: String, Encodable {
    /// 数えた。`diff` の値はそのまま信じてよい
    case counted
    /// git が答えなかった。読めない worktree や壊れた index、作業ツリーの無い場所
    case unavailable
    /// 数える設定だが、この回は歩かなかった。作業中か、走査の重いリポジトリ
    /// (`GitScanPolicy`)。次の回には数字が出る
    case deferred
    /// 数えない設定 (`GitScanSettings` の mode = never)
    case optedOut = "opted-out"

    /// `diff` の値に意味があるか
    public var isKnown: Bool { self == .counted }

    /// 数字の代わりに出す印と、その説明の鍵。数え切れた回は nil。
    ///
    /// **「何を出すか」を表示側それぞれに判断させない。** CLI の表とサイドバーの
    /// 2か所で場合分けを書くと、状態が1つ増えたときに両方を直すことになり、
    /// 直し忘れたほうは黙って空欄を出す (何も無いのか、数えていないのか、
    /// 読む人には見分けが付かない)。
    ///
    /// 印そのものをここに書いているのは、訳す相手がいないから
    /// (`-` は日本語でも英語でも `-`)。記号は `TaskStatus.marks` と同じ扱いで、
    /// 言葉のほうは鍵だけ持って Localizable.strings から引く
    public var placeholder: (mark: String, helpKey: String)? {
        switch self {
        case .counted:
            return nil
        // 待てば数字になるものは同じ印にする。**「今は出せない」と「もう出さない」
        // だけを分ける** — なぜ出せないのかは説明のほうで言えばよく、
        // 行に並ぶ印としては、待って直るのかどうかが分かれば足りる
        case .unavailable:
            return ("...", "app.diff.unavailable.help")
        case .deferred:
            return ("...", "app.diff.deferred.help")
        case .optedOut:
            return ("-", "app.diff.opted_out.help")
        }
    }
}

/// リポジトリ1つで working tree を歩くのにかかった時間。
///
/// 「重いリポジトリでは数えない」を決めるための実測値。**真偽ではなく実測を持つ。**
/// 境目は人が動かせるつまみなので、真偽で覚えると、つまみを動かした瞬間に
/// もう一度測り直すまで新しい境目が効かない。
///
/// ファイルに残すのは、CLI が一回きりで終わるため。プロセスの中に覚えても
/// `proctor ls` では毎回が「最初の1回」になり、いつまでも測り続けることになる
/// (置き場は ScanCostStore)。
public struct RepoScanCost: Codable, Equatable {
    /// かかった時間 (ミリ秒)。
    ///
    /// **秒 (Double) では持たない。** 丸め方の違う値が同じ字面になったり、
    /// その逆が起きたりする桁で「変わったか」を見たくない
    public let millis: Int
    /// 測った時刻 (epoch 秒)。古い測定は当てにしないための目印
    public let measuredAt: Int

    public init(millis: Int, measuredAt: Int) {
        self.millis = millis
        self.measuredAt = measuredAt
    }
}
