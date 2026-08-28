import Combine
import Foundation
import ProctorKit

/// 差分を数えるかどうかの設定。
///
/// 見た目 (`Appearance`) や通知 (`NoticeSettings`) と違って、**UserDefaults には
/// 置かない**。正本は台帳の隣の `settings.json` (SettingsStore) で、.app を
/// 入れ直しても残り、手で開いて直せる。効くのはサイドバーだけで、
/// `proctor ls` は設定を見ずに必ず数える (理由は GitScanPolicy)。
///
/// 書き込みに失敗したら黙らない。設定は「切ったつもり」で使われるものなので、
/// 切れていないことに気づけないのがいちばん困る。
@MainActor
final class TrackingSettings: ObservableObject {
    @Published var mode: GitScanMode { didSet { save() } }
    @Published var skipHugeRepos: Bool { didSet { save() } }
    @Published var hugeThresholdSeconds: Double {
        didSet {
            let clamped = GitScanSettings.clamped(threshold: hugeThresholdSeconds)
            if clamped != hugeThresholdSeconds {
                // ここでもう一度 didSet に入るが、次はもう収まっているので止まる
                // (Appearance のつまみと同じ形)
                hugeThresholdSeconds = clamped
                return
            }
            save()
        }
    }

    /// 書き込めなかったときの訳。設定画面がそのまま出す
    @Published private(set) var error: String?

    /// 設定が変わったときに呼ばれる。数え直しの合図に使う。
    ///
    /// **切った瞬間に効いてほしい。** 次の周期 (worktree なら60秒) まで
    /// 数字が残っていると、切ったのに効いていないように見える
    var onChange: (() -> Void)?

    /// 最後に書いた内容。**同じ値で書き直さないために持つ。**
    /// SwiftUI のつまみは指を動かすたびに書き込んでくるので、素直に受けると
    /// 1回の操作でファイルの入れ替えが何十回も走る
    private var saved: GitScanSettings

    /// 数え直しを知らせるのを待たせる時間。
    ///
    /// つまみは動かしている最中もずっと値を送ってくる。その1つ1つで数え直すと、
    /// **git を歩かせないための設定を触っている間じゅう git が歩く**ことになる。
    /// 手が止まってから知らせる
    private let noticeDelay: TimeInterval = 0.4
    private var pendingNotice: DispatchWorkItem?

    /// 読み込み中。`reload()` の3回の代入がそのまま書き戻しにならないようにする
    private var loading = false

    init() {
        let settings = SettingsStore.gitScan()
        mode = settings.mode
        skipHugeRepos = settings.skipHugeRepos
        hugeThresholdSeconds = settings.hugeThresholdSeconds
        saved = settings
    }

    /// 画面を開き直したときに、外で変えられた設定を拾い直す
    func reload() {
        let settings = SettingsStore.gitScan()
        guard settings != current else { return }
        loading = true
        mode = settings.mode
        skipHugeRepos = settings.skipHugeRepos
        hugeThresholdSeconds = settings.hugeThresholdSeconds
        loading = false
        saved = settings
    }

    private var current: GitScanSettings {
        GitScanSettings(mode: mode, skipHugeRepos: skipHugeRepos,
                        hugeThresholdSeconds: hugeThresholdSeconds)
    }

    private func save() {
        guard !loading else { return }
        let wanted = current
        // つまみは同じ値を何度も送ってくる。**書くことも、知らせることもしない** —
        // 知らせたほうは git の数え直しを呼ぶので、こちらのほうが高くつく
        guard wanted != saved else { return }
        // 他の設定を巻き込まないよう、読んでから自分の区画だけ差し替える
        var settings = SettingsStore.read()
        settings.gitScan = wanted
        do {
            try SettingsStore.write(settings)
            saved = wanted
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        scheduleNotice()
    }

    /// 手が止まってから1回だけ知らせる。動かしている間の分は捨てる
    private func scheduleNotice() {
        pendingNotice?.cancel()
        let notice = DispatchWorkItem { [weak self] in self?.onChange?() }
        pendingNotice = notice
        DispatchQueue.main.asyncAfter(deadline: .now() + noticeDelay, execute: notice)
    }
}
