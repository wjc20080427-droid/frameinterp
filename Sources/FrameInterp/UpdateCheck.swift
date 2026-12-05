import AppKit
import SwiftUI

// MARK: - 检查新版本（2026-12-04）
// 仓库根目录的 latest.json 写着最新版本号、简短说明和下载地址（GitHub + 国内的夸克网盘文件夹）。
// 启动时依次试几个地址读它：GitHub raw → jsDelivr（国内大多能打开）→ fastly.jsdelivr，每个最多等 5 秒，都失败就安静跳过。
// 不自动下载、不自动安装；有新版本时顶栏出一个小标签，点开看说明、选下载地址，也可以跳过这个版本（skipVersion.v1）。
// 请求里不带任何个人信息（只有通用的 User-Agent）。make-release.sh 打包时会把 latest.json 的版本号改成新版本，提交推送后就生效。
// 测试钩子：FI_FAKEVER=2.5.0（假装自己是旧版本）、FI_UPDATEURL=网址（只从这个地址读，测失败 / 换源）。

struct UpdateInfo: Equatable {
    let version: String
    let notes: String
    let github: URL
    let domestic: URL?
}

@MainActor
final class UpdateCheck: ObservableObject {
    static let shared = UpdateCheck()
    @Published private(set) var available: UpdateInfo?

    static let sources = [
        "https://raw.githubusercontent.com/wjc20080427-droid/frameinterp/main/latest.json",
        "https://cdn.jsdelivr.net/gh/wjc20080427-droid/frameinterp@main/latest.json",
        "https://fastly.jsdelivr.net/gh/wjc20080427-droid/frameinterp@main/latest.json",
    ]
    static let releasesPage = URL(string: "https://github.com/wjc20080427-droid/frameinterp/releases/latest")!
    private static let skipKey = "skipVersion.v1"

    static var current: String {
        ProcessInfo.processInfo.environment["FI_FAKEVER"]
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// 版本号比大小：按点分段的数字比（2.6.10 > 2.6.9）
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// 启动后几秒检查一次，之后每 24 小时一次
    func start() {
        Task { try? await Task.sleep(nanoseconds: 4_000_000_000); await check() }
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            Task { @MainActor in await UpdateCheck.shared.check() }
        }
    }

    func check() async {
        let urls = ProcessInfo.processInfo.environment["FI_UPDATEURL"].map { [$0] } ?? Self.sources
        for s in urls {
            guard let u = URL(string: s) else { continue }
            var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.setValue("FrameInterp", forHTTPHeaderField: "User-Agent")
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if !u.isFileURL && code != 200 { Log.write("检查更新：\(u.host ?? s) 返回 \(code)，换下一个"); continue }
                guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let v = j["version"] as? String else { continue }
                let notes = (Lang.english ? j["notes_en"] : j["notes_zh"]) as? String ?? ""
                let gh = (j["github"] as? String).flatMap(URL.init(string:)) ?? Self.releasesPage
                let cn = (j["domestic"] as? String).flatMap(URL.init(string:))
                let skipped = UserDefaults.standard.string(forKey: Self.skipKey) == v
                if Self.isNewer(v, than: Self.current) && !skipped {
                    available = UpdateInfo(version: v, notes: notes, github: gh, domestic: cn)
                    Log.write("检查更新：有新版本 \(v)（现在 \(Self.current)，来源 \(u.host ?? "?")）")
                } else {
                    available = nil
                    Log.write("检查更新：已是最新（最新 \(v)\(skipped ? "，用户跳过了这个版本" : "")，来源 \(u.host ?? "?")）")
                }
                return
            } catch {
                Log.write("检查更新：\(u.host ?? s) 读不到（\(error.localizedDescription)），换下一个")
            }
        }
        Log.write("检查更新：几个地址都读不到，跳过")
    }

    func skip() {
        if let v = available?.version { UserDefaults.standard.set(v, forKey: Self.skipKey); Log.write("检查更新：跳过 \(v)") }
        available = nil
    }
}

/// 顶栏的「新版本」小标签 + 弹出的说明
struct UpdateBadge: View {
    @ObservedObject var up = UpdateCheck.shared
    @State private var open = ProcessInfo.processInfo.environment["FI_UPDATEPOPOVER"] == "1"

    var body: some View {
        if let info = up.available {
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.circle.fill").font(.system(size: 11, weight: .bold))
                    Text("新版本 \(info.version)").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.ok)
                .padding(.horizontal, 9).frame(height: 22)
                .background(Theme.ok.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.ok.opacity(0.4)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .bottom) { panel(info) }
        }
    }

    private func panel(_ info: UpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FrameInterp \(info.version) 发布了").font(.system(size: 13, weight: .bold))
            Text("现在用的是 \(UpdateCheck.current)").font(.system(size: 11)).foregroundStyle(Theme.muted)
            if !info.notes.isEmpty {
                Text(info.notes).font(.system(size: 12)).foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if let cn = info.domestic {
                    PillButton(title: "夸克网盘下载", icon: "arrow.down.to.line", filled: true) { NSWorkspace.shared.open(cn); open = false }
                }
                PillButton(title: "GitHub 下载", icon: "arrow.up.right.square", filled: info.domestic == nil) { NSWorkspace.shared.open(info.github); open = false }
            }
            Text("下载新的安装包，拖进「应用程序」替换旧的就行，设置会保留").font(.system(size: 11)).foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("跳过这个版本") { up.skip(); open = false }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(Theme.panel)
    }
}
