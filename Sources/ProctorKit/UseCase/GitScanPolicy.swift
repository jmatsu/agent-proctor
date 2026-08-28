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
/// **この設定に従うのはサイドバーだけ。** CLI は `countsEverything()` を使って
/// 必ず数える。`proctor ls` は人が打った1回きりの呼び出しで、重ければ待つのも
/// やめるのも打った人が決められる。サイドバーのほうは誰も頼んでいないのに
/// 10秒ごとに数え続けるので、そこだけ断れるようにしてある。
///
/// 設定に従う側が作るのは `scoped(_:)` から。一覧を数え上げる1回につき1つ持ち回り、
/// 終わりに測った値を書き戻すところまでが1組になっている。
public final class GitScanPolicy {
    private let settings: GitScanSettings
    /// 前回までに測った値。**この回の判断はここだけを見る** (理由は `isHuge`)
    private let costs: [String: RepoScanCost]
    /// この回に測った値。`flush()` で書き戻す
    private var measured: [String: RepoScanCost] = [:]
    private let now: Int

    /// 測った値を信じる時間。
    ///
    /// これを過ぎたら、重いと分かっているリポジトリでも1回だけ数えに行って
    /// 測り直す。**永久に信じてはいけない** — リポジトリは軽くなることがあるし
    /// (大きなブランチを畳んだ、機械を替えた)、たまたま他の仕事と重なって
    /// 遅かっただけの1回を根拠に、二度と数えなくなってしまう
    public static let costTTL = 1800

    init(settings: GitScanSettings, costs: [String: RepoScanCost],
         now: Int = Int(Date().timeIntervalSince1970)) {
        self.settings = settings
        self.costs = costs
        self.now = now
    }

    /// 設定を見ずに必ず数える。**CLI と、設定を持たない呼び出しはこれを使う。**
    ///
    /// 重さを測らないので書き戻す先も要らない (`flush()` する相手が無い)。
    /// 一度きりのプロセスで測っても、次に活きる前に終わってしまう
    public static func countsEverything() -> GitScanPolicy {
        GitScanPolicy(settings: GitScanSettings(mode: .always, skipHugeRepos: false),
                      costs: [:])
    }

    /// 数え上げ1回ぶんの間だけ使う。終わりに測った値を書き戻す。
    ///
    /// **これを唯一の入口にする。** 作るだけ作って書き戻さない経路があると、
    /// 測ったのに誰も覚えていない — 重いリポジトリがいつまでも重いと分からない。
    /// 途中で投げても書き戻るよう `defer` で囲ってある
    public static func scoped<T>(now: Int = Int(Date().timeIntervalSince1970),
                                 _ body: (GitScanPolicy) throws -> T) rethrows -> T {
        let policy = GitScanPolicy(settings: SettingsStore.gitScan(),
                                   costs: ScanCostStore.read(), now: now)
        defer { policy.flush() }
        return try body(policy)
    }

    /// 数えて、かかった時間を測る。数えなかったときは理由を添えて返す。
    ///
    /// - Parameters:
    ///   - repo: リポジトリ本体 (メイン worktree) のパス。重さはリポジトリ単位で覚える
    ///   - agentRunning: そこでエージェントが動いているか
    ///   - body: 実際に git を呼ぶところ。答えが得られなければ nil
    public func count(repo: String, agentRunning: Bool,
                      _ body: () -> DiffCounts?) -> (diff: DiffCounts, tracking: DiffTracking) {
        // **「もう数えない」と「今は数えない」を分ける。** 出す印が違うので、
        // 判断のここでしか分けられない (行に出す側からは設定が見えない)
        guard settings.mode != .never else { return (DiffCounts(), .optedOut) }
        guard allows(repo: repo, agentRunning: agentRunning) else {
            return (DiffCounts(), .deferred)
        }
        guard needsMeasurement(repo) else {
            guard let counted = body() else { return (DiffCounts(), .unavailable) }
            return (counted, .counted)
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

    /// この回に数えてよいか。**`mode = never` はここで見ない** — 呼ぶ側が先に
    /// 落としている。ここに残るのは「数える設定だが、今は歩かない」だけ
    private func allows(repo: String, agentRunning: Bool) -> Bool {
        switch settings.mode {
        case .notWhileRunning where agentRunning: return false
        case .notWhileRunning, .always, .never: break
        }
        return !(settings.skipHugeRepos && isHuge(repo))
    }

    /// 時間を測る必要があるか。
    ///
    /// **覚えている値がまだ新しければ測らない。** 測ること自体は安いが、
    /// 測れば書き戻す先が要る。軽いリポジトリを10秒ごとに測り直しても
    /// 答えは変わらないので、書き戻しだけが積み上がる。
    /// 重さを使わない設定 (skipHugeRepos が切ってある) なら、そもそも要らない
    private func needsMeasurement(_ repo: String) -> Bool {
        guard settings.skipHugeRepos else { return false }
        // この回に測ると決めた相手は最後まで測る。worktree ごとに中身の量が違うので、
        // 1件目だけを見て決めると、たまたま軽い作業場に当たった回で重さを見誤る
        if measured[repo] != nil { return true }
        guard let known = costs[repo] else { return true }
        return now - known.measuredAt >= GitScanPolicy.costTTL
    }

    /// 測った値を書き戻す。`scoped` が終わりに呼ぶ。
    ///
    /// 消えたリポジトリの測定は連れて行かない。覚えておく相手が増える一方に
    /// なるのを、書くついでにここで止める
    private func flush() {
        guard !measured.isEmpty else { return }
        var costs = self.costs
        for (repo, cost) in measured { costs[repo] = cost }
        ScanCostStore.write(costs.filter { repo, _ in
            FileManager.default.fileExists(atPath: repo)
        })
    }

    /// 重いか。**この回に測った値は見ない。**
    ///
    /// 同じリポジトリの worktree は同じ扱いにしたい。1件目を数えたところで
    /// 重いと分かって2件目から数えるのをやめると、隣り合う行の片方だけに
    /// 数字が出て、もう片方には「...」と出る。測った値が効くのは次の回から。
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
