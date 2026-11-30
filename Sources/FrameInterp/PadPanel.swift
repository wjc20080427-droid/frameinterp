#if FI_XNATIVE
import AppKit
import GameController
import SwiftUI

// MARK: - 「串流设置」里的手柄页：按键测试 + 键盘映射（2026-11-29）
// 用户要求：两个功能放在一个区域里，共用一张手柄图。图用 xbox.com 的官方正面产品图（抠掉白底，Vendor/xbox-controller.png，
// 不进 git，make-app.sh 拷进 app 的 Resources）；没有这张图时退回 XboxKeyMap.swift 里自己画的 PadDiagram。
// 按键测试独立于键盘映射：直接读 GameController，不用连主机——看手柄连没连上、哪些键按下、摇杆 / 扳机的量，能测震动。

/// 手柄上每个控件在官方图里的位置（相对图片宽高 0～1）和大小（相对图片宽）
private let photoSpots: [PadControl: (x: CGFloat, y: CGFloat, d: CGFloat)] = [
    .home: (0.498, 0.134, 0.085),
    .view: (0.427, 0.274, 0.052), .menu: (0.574, 0.274, 0.052),
    .ls: (0.247, 0.275, 0.125), .rs: (0.628, 0.499, 0.125),
    .dpad: (0.365, 0.507, 0.150),
    .y: (0.757, 0.179, 0.066), .x: (0.688, 0.277, 0.066), .b: (0.828, 0.280, 0.066), .a: (0.757, 0.374, 0.066),
]

/// 实体手柄现在的状态（按键测试用）
struct PadLive {
    var pressed: Set<PadControl> = []
    var ls = CGPoint.zero, rs = CGPoint.zero   // -1～1，y 向上为正
    var lt: Float = 0, rt: Float = 0
    var dpad = CGPoint.zero

    /// FI_PADFAKE=1：没连手柄时图上显示一个假的按键状态（截图检查用）
    static let fake: PadLive? = ProcessInfo.processInfo.environment["FI_PADFAKE"] == "1"
        ? PadLive(pressed: [.a, .lb, .rs, .lt], ls: CGPoint(x: 0.6, y: 0.6), rs: .zero, lt: 0.6, rt: 0, dpad: .zero) : nil

    @MainActor static func read() -> (GCController, PadLive)? {
        guard let c = GCController.controllers().first(where: { $0.extendedGamepad != nil }), let g = c.extendedGamepad else { return nil }
        var s = PadLive()
        func on(_ b: GCControllerButtonInput?, _ p: PadControl) { if (b?.value ?? 0) > 0.1 { s.pressed.insert(p) } }
        on(g.buttonA, .a); on(g.buttonB, .b); on(g.buttonX, .x); on(g.buttonY, .y)
        on(g.leftShoulder, .lb); on(g.rightShoulder, .rb); on(g.buttonOptions, .view); on(g.buttonMenu, .menu); on(g.buttonHome, .home)
        s.lt = g.leftTrigger.value; s.rt = g.rightTrigger.value
        if s.lt > 0.05 { s.pressed.insert(.lt) }
        if s.rt > 0.05 { s.pressed.insert(.rt) }
        s.ls = CGPoint(x: CGFloat(g.leftThumbstick.xAxis.value), y: CGFloat(g.leftThumbstick.yAxis.value))
        s.rs = CGPoint(x: CGFloat(g.rightThumbstick.xAxis.value), y: CGFloat(g.rightThumbstick.yAxis.value))
        // 摇杆：推动和按下（L3 / R3）分开——推动只动光点，按下整个亮（2026-11-29 用户：两种反馈原来没区别）
        if g.leftThumbstickButton?.isPressed == true { s.pressed.insert(.ls) }
        if g.rightThumbstickButton?.isPressed == true { s.pressed.insert(.rs) }
        s.dpad = CGPoint(x: CGFloat(g.dpad.xAxis.value), y: CGFloat(g.dpad.yAxis.value))
        if s.dpad != .zero { s.pressed.insert(.dpad) }
        return (c, s)
    }
}

struct PadPanel: View {
    var back: () -> Void
    @ObservedObject var km = XboxKeyMap.shared
    @State private var tab = ProcessInfo.processInfo.environment["FI_PADTAB"].flatMap(Int.init) ?? UserDefaults.standard.integer(forKey: "padTab.v1")   // 0 按键测试 / 1 键盘映射（FI_PADTAB 截图用）
    @State private var sel: PadControl = .ls
    @State private var rumble: XboxRumble?
    static let photo: NSImage? = Bundle.main.url(forResource: "xbox-controller", withExtension: "png").flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.muted)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain)
                Text("手柄").font(.system(size: 13, weight: .bold))
                Spacer()
                if tab == 1 {
                    Text(km.enabled ? "已开" : "已关").font(.system(size: 11, weight: .semibold)).foregroundStyle(km.enabled ? Theme.ok : Theme.muted)
                    SwitchLine(title: "", isOn: Binding(get: { km.enabled }, set: { km.setEnabled($0) })).frame(width: 44)
                }
            }
            Segmented(labels: ["按键测试", "键盘映射"], selection: tab) { tab = $0; UserDefaults.standard.set($0, forKey: "padTab.v1") }

            TimelineView(.animation(minimumInterval: 1 / 60, paused: tab != 0)) { _ in
                let live = tab == 0 ? PadLive.read() : nil
                VStack(alignment: .leading, spacing: 10) {
                    diagram(live: tab == 0 ? (PadLive.fake ?? live?.1) : nil)
                    if tab == 0 { testInfo(live) } else { mapDetail }
                }
            }
        }
        .padding(14)
        .frame(width: 430)
        .background(Theme.panel)
        .onDisappear { km.listening = nil; rumble?.stop(); rumble = nil }
    }

    // MARK: 手柄图
    @ViewBuilder
    private func diagram(live: PadLive?) -> some View {
        if let img = Self.photo {
            PadPhoto(image: img, km: km, sel: $sel, live: live, mapping: tab == 1)
                .frame(maxWidth: .infinity)
        } else {
            PadDiagram(km: km, sel: $sel).frame(width: PadDiagram.W, height: PadDiagram.H).frame(maxWidth: .infinity)
        }
    }

    // MARK: 按键测试
    @ViewBuilder
    private func testInfo(_ live: (GCController, PadLive)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let (c, s) = live {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                    Text("已连接：\(c.vendorName ?? "手柄")").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if let b = c.battery, b.batteryState != .unknown || b.batteryLevel > 0 {
                        Image(systemName: b.batteryState == .charging ? "battery.100.bolt" : b.batteryLevel > 0.5 ? "battery.75" : b.batteryLevel > 0.2 ? "battery.25" : "battery.0")
                            .foregroundStyle(b.batteryLevel > 0.2 || b.batteryState == .charging ? Theme.muted : Theme.amber)
                        Text("\(Int(b.batteryLevel * 100))%").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    }
                }
                let names = PadControl.allCases.filter { s.pressed.contains($0) }.map { $0 == .ls || $0 == .rs ? $0.title + (Lang.english ? " press" : "按下") : $0.title }
                Text(names.isEmpty ? "按一下手柄上的键，图上对应的位置会亮" : "正在按：" + names.joined(separator: "、"))
                    .font(.system(size: 11)).foregroundStyle(names.isEmpty ? Theme.muted : Theme.accent)
                HStack(spacing: 8) {
                    SmallButton(title: "测试震动") { testRumble() }
                    Text("强马达 → 弱马达 → 扳机，各震一下").font(.system(size: 11)).foregroundStyle(Theme.faint)
                    Spacer()
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "gamecontroller").foregroundStyle(Theme.amber)
                    Text("没检测到手柄").font(.system(size: 12, weight: .semibold))
                }
                Text("用蓝牙或 USB 线把手柄连到 Mac（系统设置 → 蓝牙），连上后这里会显示，按键会在图上亮起来")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
    }

    /// 强马达 → 弱马达 → 扳机，各震 0.35 秒（和串流时用的是同一套震动代码）
    private func testRumble() {
        let r = rumble ?? XboxRumble()
        rumble = r
        let steps: [(Double, RumbleCommand)] = [
            (0.0, RumbleCommand(pad: 0, strong: 1, weak: 0, lt: 0, rt: 0, durationMs: 350, delayMs: 0, repeatCount: 0)),
            (0.5, RumbleCommand(pad: 0, strong: 0, weak: 1, lt: 0, rt: 0, durationMs: 350, delayMs: 0, repeatCount: 0)),
            (1.0, RumbleCommand(pad: 0, strong: 0, weak: 0, lt: 1, rt: 1, durationMs: 350, delayMs: 0, repeatCount: 0)),
        ]
        for (t, c) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t) { MainActor.assumeIsolated { r.handle(c) } } }
        Log.write("按键测试：测试震动")
    }

    // MARK: 键盘映射
    private var mapDetail: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("原生 Xbox 串流时把键盘当手柄用，和手柄可以一起用。串流中按 \(km.key(for: .toggle).map { KeyNames.name($0) } ?? "开关键") 随时开 / 关。点手柄上的按钮改键。")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(sel.title).font(.system(size: 12, weight: .semibold))
                ForEach(XboxKeyMap.actions(of: sel)) { a in BindRow(km: km, action: a) }
            }
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
            BindRow(km: km, action: .toggle)
            HStack {
                Text("开着时这些键发给主机，不再触发 FrameInterp 的快捷键（比如 F 全屏）；带 ⌘ 的组合键照常")
                    .font(.system(size: 11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                SmallButton(title: "恢复默认") { km.resetDefaults() }
            }
        }
    }
}

/// 官方手柄图 + 上面能点 / 会亮的控件
private struct PadPhoto: View {
    let image: NSImage
    @ObservedObject var km: XboxKeyMap
    @Binding var sel: PadControl
    let live: PadLive?
    let mapping: Bool
    static let width: CGFloat = 390
    var body: some View {
        let w = Self.width, h = w * image.size.height / max(image.size.width, 1)
        let top: CGFloat = 30   // 图上方留给 LT / RT
        ZStack(alignment: .topLeading) {
            // 背后一圈淡淡的光，黑色手柄在深色底上不至于糊成一片
            Ellipse().fill(RadialGradient(colors: [Color.white.opacity(0.10), Color.clear], center: .center, startRadius: 10, endRadius: w * 0.5))
                .frame(width: w * 1.0, height: h * 0.9).position(x: w / 2, y: top + h * 0.5)
            Image(nsImage: image).resizable().interpolation(.high).frame(width: w, height: h).position(x: w / 2, y: top + h / 2)
            ForEach(PadControl.allCases.filter { photoSpots[$0] != nil }) { c in
                let s = photoSpots[c]!
                spot(c, at: CGPoint(x: s.x * w, y: top + s.y * h), d: s.d * w)
            }
            // 肩键 / 扳机：正面图上看不清，用带名字的胶囊（扳机在上面一排，肩键压在图上的肩键位置）
            shoulder(.lt, at: CGPoint(x: w * 0.19, y: top / 2), value: live?.lt)
            shoulder(.rt, at: CGPoint(x: w * 0.81, y: top / 2), value: live?.rt)
            shoulder(.lb, at: CGPoint(x: w * 0.21, y: top + h * 0.058), value: live.map { $0.pressed.contains(.lb) ? 1 : 0 })
            shoulder(.rb, at: CGPoint(x: w * 0.79, y: top + h * 0.058), value: live.map { $0.pressed.contains(.rb) ? 1 : 0 })
        }
        .frame(width: w, height: top + h)
    }

    /// 一个控件：映射页 = 选中圈 + 键位小标签；测试页 = 按下时亮
    @ViewBuilder
    private func spot(_ c: PadControl, at p: CGPoint, d: CGFloat) -> some View {
        let isBumper = c == .lb || c == .rb
        let size = isBumper ? CGSize(width: d, height: d * 0.26) : CGSize(width: d, height: d)
        let pressed = live?.pressed.contains(c) == true
        let selected = mapping && sel == c
        Button { if mapping { sel = c } } label: {
            ZStack {
                let shape = isBumper ? AnyShape(Capsule()) : AnyShape(Circle())
                shape.fill(pressed ? Theme.accent.opacity(0.45) : selected ? Theme.accent.opacity(0.18) : Color.clear)
                shape.stroke(pressed || selected ? Theme.accent : mapping ? Color.white.opacity(0.22) : Color.clear, lineWidth: pressed || selected ? 2.2 : 1)
                    .shadow(color: pressed ? Theme.accent.opacity(0.9) : .clear, radius: 6)
                // 测试页：摇杆的点 / 十字键方向跟着手柄动
                if !mapping, let l = live {
                    if c == .ls || c == .rs {
                        let v = c == .ls ? l.ls : l.rs
                        let moved = abs(v.x) > 0.12 || abs(v.y) > 0.12
                        // 推动：细圈 + 光点跟着走；按下（上面的 pressed）才整个填色发光
                        if moved && !pressed { Circle().stroke(Theme.accent.opacity(0.7), lineWidth: 1.5) }
                        Circle().fill(Theme.accent).frame(width: 10, height: 10)
                            .shadow(color: Theme.accent, radius: moved ? 4 : 0)
                            .offset(x: v.x * d * 0.32, y: -v.y * d * 0.32)
                    } else if c == .dpad, l.dpad != .zero {
                        Circle().fill(Theme.accent).frame(width: 10, height: 10).offset(x: l.dpad.x * d * 0.3, y: -l.dpad.y * d * 0.3)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(c.title)
        .position(p)
        if mapping {   // 键位标签：在控件下面（肩键在上面）
            Text(km.label(c))
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(selected ? Color.black : Color.white)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(selected ? Theme.accent : Color.black.opacity(0.72), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0 : 0.18)))
                .position(x: p.x, y: isBumper ? p.y + 14 : p.y + size.height / 2 + 7)
                .allowsHitTesting(false)
        }
    }

    /// 肩键 / 扳机：深色实心胶囊，左边名字、右边绑定的键；测试页按下按多深从左往右填（裁在胶囊里），映射页选中时描边
    private func shoulder(_ c: PadControl, at p: CGPoint, value: Float?) -> some View {
        let selected = mapping && sel == c
        let analog = c == .lt || c == .rt   // 扳机是线性的；LB / RB 只有按下 / 松开
        let v = CGFloat(max(0, min(1, value ?? 0)))
        let active = v > 0.02
        return Button { if mapping { sel = c } } label: {
            HStack(spacing: 0) {
                Text(c.title).font(.system(size: 10, weight: .heavy)).foregroundStyle(active ? Color.white : Theme.text)
                    .frame(width: 26)
                if mapping {
                    Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 12)
                    Text(km.label(c)).font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? Theme.accent : Color.white.opacity(0.85))
                        .lineLimit(1).fixedSize()
                        .padding(.leading, 7)
                } else if c == .lt || c == .rt {
                    Text("\(Int(v * 100))%").font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(active ? Color.white : Theme.faint).padding(.leading, 4)
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 78, minHeight: 22)
            .background {
                ZStack(alignment: .leading) {
                    Color(white: 0.09).opacity(0.92)
                    if analog {
                        GeometryReader { g in Theme.accent.opacity(0.75).frame(width: g.size.width * v) }
                            .animation(.easeOut(duration: 0.06), value: v)
                    } else if active {
                        Theme.accent.opacity(0.75)   // 按下整个亮
                    }
                }
                .clipShape(Capsule())
            }
            .overlay(Capsule().strokeBorder(selected ? Theme.accent : Color.white.opacity(active ? 0.5 : 0.16), lineWidth: selected ? 1.8 : 1))
            .shadow(color: !analog && active ? Theme.accent.opacity(0.9) : .black.opacity(0.5), radius: !analog && active ? 6 : 3, y: !analog && active ? 0 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(c.title)
        .fixedSize()
        .position(p)
    }
}
#endif
