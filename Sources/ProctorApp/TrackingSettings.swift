import Combine
import Foundation
import ProctorKit

/// 差分を数えるかどうかの設定。
///
/// 見た目 (`Appearance`) や通知 (`NoticeSettings`) と違って、**UserDefaults には
/// 置かない**。同じ判断を `proctor ls` もするので、アプリの中だけで持つと
/// CLI から見えず、片方だけ重いままになる。正本は `settings.json` (SettingsStore)。
///
/// 書き込みに失敗したら黙らない。設定は「切ったつもり」で使われるものなので、
/// 切れていないことに気づけないのがいちばん困る。
@MainActor
final class TrackingSettings: ObservableObject {
    @Published var mode: GitScanMode { didSet { save() } }
    @Published var skipHugeRepos: Bool { didSet { save() } }
    @Published var hugeThresholdSeconds: Double {
        didSet {
            let clamped = min(max(hugeThresholdSeconds,
                                  GitScanSettings.thresholdRange.lowerBound),
                              GitScanSettings.thresholdRange.upperBound)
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

    /// 保存中に didSet が跳ね返って書き戻すのを止める札。
    /// `read()` で3つを入れ直すと、その1つ1つが save() を呼ぶ
    private var loading = false

    init() {
        let settings = SettingsStore.gitScan()
        mode = settings.mode
        skipHugeRepos = settings.skipHugeRepos
        hugeThresholdSeconds = settings.hugeThresholdSeconds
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
    }

    private var current: GitScanSettings {
        GitScanSettings(mode: mode, skipHugeRepos: skipHugeRepos,
                        hugeThresholdSeconds: hugeThresholdSeconds)
    }

    private func save() {
        guard !loading else { return }
        // 他の設定を巻き込まないよう、読んでから自分の区画だけ差し替える
        var settings = SettingsStore.read()
        settings.gitScan = current
        do {
            try SettingsStore.write(settings)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        onChange?()
    }
}
