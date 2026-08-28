import Foundation

/// 差分を数えるために working tree を歩いてよいか、の決め方。
///
/// 大きなリポジトリでは `git ls-files --others` が木をまるごと歩くので、
/// 一覧を出すたびに数えるのが目に見えて重くなる。**やめられるようにしておく。**
public enum GitScanMode: String, Codable, CaseIterable {
    /// いつも数える。これまでの振る舞い
    case always
    /// エージェントが動いている間だけ数えない。
    ///
    /// いちばん重いのは、いちばんファイルが動いている最中に数えるとき。
    /// 手が止まっている (確認待ち・完了) ときは、まさに人が差分を見たい
    /// ところなので数えにいく
    case notWhileRunning = "not-while-running"
    /// 数えない
    case never
}

/// 差分を数える仕事の設定。台帳とは別に `settings.json` へ置く。
///
/// **読むのはサイドバーだけ。** CLI は設定を見ずに必ず数える (理由は `GitScanPolicy`)。
/// それでも UserDefaults ではなくファイルに置くのは、.app を入れ直しても残り、
/// 手で開いて直せるようにしておくため。
public struct GitScanSettings: Codable, Equatable {
    public var mode: GitScanMode
    /// 重いリポジトリでは数えない。**測ってから決める** (`GitScanPolicy`)
    public var skipHugeRepos: Bool
    /// 「重い」と呼ぶ境目。1回ぶんの working tree 歩きにかかった秒数と比べる
    public var hugeThresholdSeconds: Double

    /// 既定は「いつも数える、ただし重いリポジトリは除く」。
    ///
    /// 重いリポジトリを既定で外すのは、**設定を見つけられなかった人のほうが
    /// 困っているから**。小さなリポジトリでは境目に届かないので何も変わらない
    public static let defaultMode: GitScanMode = .always
    public static let defaultSkipHugeRepos = true
    public static let defaultThresholdSeconds = 1.0
    /// つまみの範囲。下は「速い機械でも一瞬はかかる」、
    /// 上は「これを超えたら誰でも重いと言う」あたり
    public static let thresholdRange: ClosedRange<Double> = 0.2...5.0
    public static let thresholdStep = 0.1

    /// 範囲に収める。**規則はここに1つだけ置く。**
    /// つまみを持つ側 (設定画面) も同じ答えを要るので、写しを作らせない
    public static func clamped(threshold: Double) -> Double {
        min(max(threshold, thresholdRange.lowerBound), thresholdRange.upperBound)
    }

    public init(mode: GitScanMode = GitScanSettings.defaultMode,
                skipHugeRepos: Bool = GitScanSettings.defaultSkipHugeRepos,
                hugeThresholdSeconds: Double = GitScanSettings.defaultThresholdSeconds) {
        self.mode = mode
        self.skipHugeRepos = skipHugeRepos
        // 範囲の外の値は読んだ時点で丸める。設定は手で書き換えられるところにあり、
        // 0 や負の秒数を通すと、どんなリポジトリも「重い」側に落ちる
        self.hugeThresholdSeconds = GitScanSettings.clamped(threshold: hugeThresholdSeconds)
    }

    /// 読めない鍵は既定に落とす。**設定が1つ壊れただけで残り全部を諦めない。**
    /// 先の版で増えた mode の名前が来ることもあるので、そこも黙って既定に寄せる
    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            mode: (try? box.decode(GitScanMode.self, forKey: .mode))
                ?? GitScanSettings.defaultMode,
            skipHugeRepos: (try? box.decode(Bool.self, forKey: .skipHugeRepos))
                ?? GitScanSettings.defaultSkipHugeRepos,
            hugeThresholdSeconds: (try? box.decode(Double.self, forKey: .hugeThresholdSeconds))
                ?? GitScanSettings.defaultThresholdSeconds)
    }
}

/// 人が決めた設定。台帳 (`state.json`) が「今どうなっているか」なのに対して、
/// こちらは「どう振る舞ってほしいか」。**消したら既定に戻るだけ**にしておく。
public struct ProctorSettings: Codable, Equatable {
    public var version: Int
    public var gitScan: GitScanSettings

    public init(version: Int = 1, gitScan: GitScanSettings = GitScanSettings()) {
        self.version = version
        self.gitScan = gitScan
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        version = try box.decodeIfPresent(Int.self, forKey: .version) ?? 1
        gitScan = try box.decodeIfPresent(GitScanSettings.self, forKey: .gitScan)
            ?? GitScanSettings()
    }
}
