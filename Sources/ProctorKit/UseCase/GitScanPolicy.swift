import Foundation

/// 差分を数えるために working tree を歩いてよいか、を決める。
///
/// 大きなリポジトリでは `git diff --shortstat` と `git ls-files --others` が
/// 木をまるごと歩く。一覧は10秒ごとに数え直され、worktree の数だけ繰り返されるので、
/// ここが重いリポジトリでは「居るだけで git が鳴り続ける」ことになる。
///
/// 決め方は3つあり、重ね合わせられる (設定は `GitScanSettings`)。
///
///   - 数えない            … mode = never
///   - 動いている間は数えない … mode = notWhileRunning
///   - 重いリポジトリは数えない … skipHugeRepos
///
/// **「重い」は測ってから決める。** ファイル数やディスク使用量から当てようとすると、
/// 数えるためにもう一度木を歩くことになり、避けたかった仕事をそのまま払う。
/// 実際にかかった時間なら、数えたついでに分かる。
///
/// 一覧を数え上げる1回につき1つ作り、終わったら `flush()` で測った値を台帳へ返す。
public final class GitScanPolicy {
    public let settings: GitScanSettings
    /// 前回までに測った値。**この回の判断はここだけを見る** (理由は `isHuge`)
    private let costs: [String: RepoScanCost]
    /// この回に測った値。flush() で台帳へ書き戻す
    private var measured: [String: RepoScanCost] = [:]
    private let now: Int

    /// 測った値を信じる時間。
    ///
    /// これを過ぎたら、重いと分かっているリポジトリでも1回だけ数えに行って
    /// 測り直す。**永久に信じてはいけない** — リポジトリは軽くなることがあるし
    /// (大きなブランチを畳んだ、機械を替えた)、たまたま他の仕事と重なって
    /// 遅かっただけの1回を根拠に、二度と数えなくなってしまう
    public static let costTTL = 1800

    public init(settings: GitScanSettings, costs: [String: RepoScanCost],
                now: Int = Int(Date().timeIntervalSince1970)) {
        self.settings = settings
        self.costs = costs
        self.now = now
    }

    /// 設定と前回の測定を読んで組み立てる
    public static func load(now: Int = Int(Date().timeIntervalSince1970)) -> GitScanPolicy {
        GitScanPolicy(settings: SettingsStore.gitScan(),
                      costs: LedgerStore.repoScanCost(), now: now)
    }

    /// 数えてよいか。
    ///
    /// - Parameters:
    ///   - repo: リポジトリ本体 (メイン worktree) のパス。重さはリポジトリ単位で覚える
    ///   - agentRunning: そこでエージェントが動いているか
    public func allows(repo: String, agentRunning: Bool) -> Bool {
        switch settings.mode {
        case .never: return false
        case .notWhileRunning where agentRunning: return false
        case .notWhileRunning, .always: break
        }
        return !(settings.skipHugeRepos && isHuge(repo))
    }

    /// 数えて、かかった時間を測る。数えなかったときは理由を添えて返す。
    ///
    /// - Parameter body: 実際に git を呼ぶところ。答えが得られなければ nil
    public func count(repo: String, agentRunning: Bool,
                      _ body: () -> DiffCounts?) -> (diff: DiffCounts, tracking: DiffTracking) {
        guard allows(repo: repo, agentRunning: agentRunning) else {
            return (DiffCounts(), .optedOut)
        }
        let started = DispatchTime.now().uptimeNanoseconds
        let counted = body()
        // 測るのは数え切れた回だけ。**途中で諦めた回は速い。** それを重さとして
        // 覚えると、git が答えない場所ほど「軽い」ことになる
        if counted != nil {
            let elapsed = DispatchTime.now().uptimeNanoseconds &- started
            record(repo: repo, millis: Int(elapsed / 1_000_000))
        }
        guard let counted else { return (DiffCounts(), .unavailable) }
        return (counted, .counted)
    }

    /// この回に測った値を台帳へ返す。数え上げが終わったところで1回だけ呼ぶ。
    ///
    /// **書くのは、覚えている値が無いか古びたときだけ。** 軽いリポジトリは
    /// 数え直すたびに測れてしまうので、素直に書くと10秒ごとに台帳が動き、
    /// その更新時刻を合図にしているサイドバーが、そのたびに数え直しに入る
    public func flush() {
        let due = measured.filter { repo, _ in
            guard let known = costs[repo] else { return true }
            return now - known.measuredAt >= GitScanPolicy.costTTL
        }
        guard !due.isEmpty else { return }
        try? LedgerStore.withLock { ledger in
            for (repo, cost) in due { ledger.repoScanCost[repo] = cost }
            // 消えたリポジトリの測定は連れて行かない。覚えておく相手が
            // 増える一方になるのを、書くついでにここで止める
            ledger.repoScanCost = ledger.repoScanCost.filter { repo, _ in
                FileManager.default.fileExists(atPath: repo)
            }
        }
    }

    /// 重いか。**この回に測った値は見ない。**
    ///
    /// 同じリポジトリの worktree は同じ扱いにしたい。1件目を数えたところで
    /// 重いと分かって2件目から数えるのをやめると、隣り合う行の片方だけに
    /// 数字が出て、もう片方には「無効」と出る。測った値が効くのは次の回から。
    ///
    /// 測ったことが無い場所は重くない扱いにする。**知らないものを重いと
    /// 決めつけない** — そうすると、一度も数えないまま永久に数えなくなる
    private func isHuge(_ repo: String) -> Bool {
        guard let cost = costs[repo],
              now - cost.measuredAt < GitScanPolicy.costTTL else { return false }
        return Double(cost.millis) / 1000 > settings.hugeThresholdSeconds
    }

    /// 測った値を控える。同じリポジトリで何度も数えるときは、いちばん重い回を残す。
    ///
    /// worktree ごとに中身の量は違うので、軽いほうを残すと
    /// 「本体は重いが、作りたてのブランチは軽い」リポジトリが軽い側に落ちる
    private func record(repo: String, millis: Int) {
        if let already = measured[repo], already.millis >= millis { return }
        measured[repo] = RepoScanCost(millis: millis, measuredAt: now)
    }
}
