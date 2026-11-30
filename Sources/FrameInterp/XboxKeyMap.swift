#if FI_XNATIVE
import AppKit
import SwiftUI

// MARK: - 原生 Xbox 串流 · 键盘映射（2026-11-29）
// 用户要求：不放在设置面板里，做在首页「串流设置」里；画一个手柄预览图，点哪个按钮就改它对应的键。
// 原生串流时键盘当一个手柄用：和实体手柄的输入合并后一起发给主机（XboxInput.tick 里合）。
// 开关键（默认 B）串流中随时开 / 关；开着时被映射的键发给主机，不再触发 FrameInterp 自己的快捷键（空格补帧、F 全屏）；带 ⌘ 的组合键照常。
// 键位存 UserDefaults keymap.v1（和测试版 KeyPad 的 keypad.v1 分开）。以后再做开车 / 开飞机 / 走路 / 射击等场景预设。

enum PadKey: String, CaseIterable, Identifiable {
    case stickUp, stickDown, stickLeft, stickRight, l3
    case rStickUp, rStickDown, rStickLeft, rStickRight, r3
    case a, b, x, y, lb, rb, lt, rt, view, menu, home
    case dpadUp, dpadDown, dpadLeft, dpadRight
    case toggle
    var id: String { rawValue }

    var name: String {
        // 单字的方向 / 按钮名不放进翻译表（会误替换别的句子里的字），这里直接按语言给
        let en = Lang.english
        switch self {
        case .stickUp, .rStickUp, .dpadUp: return en ? "Up" : "上"
        case .stickDown, .rStickDown, .dpadDown: return en ? "Down" : "下"
        case .stickLeft, .rStickLeft, .dpadLeft: return en ? "Left" : "左"
        case .stickRight, .rStickRight, .dpadRight: return en ? "Right" : "右"
        case .view: return en ? "View" : "视图"
        case .menu: return en ? "Menu" : "菜单"
        default: break
        }
        switch self {
        case .stickUp: return "上"
        case .stickDown: return "下"
        case .stickLeft: return "左"
        case .stickRight: return "右"
        case .l3: return "按下（L3）"
        case .rStickUp: return "上"
        case .rStickDown: return "下"
        case .rStickLeft: return "左"
        case .rStickRight: return "右"
        case .r3: return "按下（R3）"
        case .dpadUp: return "上"
        case .dpadDown: return "下"
        case .dpadLeft: return "左"
        case .dpadRight: return "右"
        case .view: return "视图"
        case .menu: return "菜单"
        case .home: return "Xbox 键"
        case .toggle: return "开 / 关键盘映射"
        default: return rawValue.uppercased()
        }
    }

    /// Xbox 手柄包里的按键位（和 XboxInput.encodePad 一样）
    var bit: UInt16? {
        switch self {
        case .home: return 2
        case .menu: return 4
        case .view: return 8
        case .a: return 16
        case .b: return 32
        case .x: return 64
        case .y: return 128
        case .dpadUp: return 256
        case .dpadDown: return 512
        case .dpadLeft: return 1024
        case .dpadRight: return 2048
        case .lb: return 4096
        case .rb: return 8192
        case .l3: return 16384
        case .r3: return 32768
        default: return nil
        }
    }

    /// 摇杆：(轴 0 左X / 1 左Y / 2 右X / 3 右Y, 方向)；Xbox 的 Y 轴向上为正
    var stick: (axis: Int, dir: Float)? {
        switch self {
        case .stickUp: return (1, 1)
        case .stickDown: return (1, -1)
        case .stickLeft: return (0, -1)
        case .stickRight: return (0, 1)
        case .rStickUp: return (3, 1)
        case .rStickDown: return (3, -1)
        case .rStickLeft: return (2, -1)
        case .rStickRight: return (2, 1)
        default: return nil
        }
    }

    /// 默认键位（沿用用户 2026-11-27 给测试版定的）
    static let defaults: [PadKey: UInt16] = [
        .stickUp: 13, .stickLeft: 0, .stickDown: 1, .stickRight: 2,     // W A S D
        .rStickUp: 34, .rStickLeft: 38, .rStickDown: 40, .rStickRight: 37, // I J K L
        .a: 36, .b: 53, .x: 15, .y: 3,                                  // 回车 Esc R F
        .lt: 41, .rt: 35,                                               // ; P
        .lb: 12, .rb: 14,                                               // Q E
        .view: 48, .menu: 46,                                           // Tab M
        .l3: 56, .r3: 8,                                                // 左 Shift、C
        .dpadUp: 126, .dpadDown: 125, .dpadLeft: 123, .dpadRight: 124,  // 方向键
        .home: 4,                                                       // H
        .toggle: 11,                                                    // B
    ]
}

@MainActor
final class XboxKeyMap: ObservableObject {
    static let shared = XboxKeyMap()
    /// 开关切换时（主线程），main 里用来弹提示
    var onToggle: ((Bool) -> Void)?
    /// 原生串流正在进行（XboxStreamSession 开始 / 结束时设）：只有这时按键才当手柄用
    var streaming = false { didSet { if !streaming { down.removeAll() } } }
    @Published private(set) var enabled: Bool
    @Published private(set) var binds: [PadKey: UInt16]
    @Published var listening: PadKey?            // 正在等用户按新键
    private var down = Set<UInt16>()
    private var swallowUp = Set<UInt16>()
    private var monitor: Any?
    private static let bindsKey = "keymap.v1", onKey = "keymap.on.v1"

    private init() {
        var b = PadKey.defaults
        if let saved = UserDefaults.standard.dictionary(forKey: Self.bindsKey) as? [String: Int] {
            for (k, v) in saved { if let a = PadKey(rawValue: k) { b[a] = v < 0 ? nil : UInt16(v) } }
        }
        binds = b
        enabled = UserDefaults.standard.bool(forKey: Self.onKey)
    }

    // MARK: 绑定
    func key(for a: PadKey) -> UInt16? { binds[a] }
    private func action(for code: UInt16) -> PadKey? { binds.first { $0.value == code }?.key }
    func bind(_ a: PadKey, to code: UInt16) {
        for (other, c) in binds where c == code && other != a { binds[other] = nil }   // 一个键只管一个动作
        binds[a] = code
        save()
        Log.write("键盘映射：\(a.rawValue) 改成 \(KeyNames.name(code))")
    }
    func unbind(_ a: PadKey) { binds[a] = nil; save() }
    func resetDefaults() { binds = PadKey.defaults; save(); Log.write("键盘映射：恢复默认键位") }
    private func save() {
        var d: [String: Int] = [:]
        for a in PadKey.allCases { d[a.rawValue] = binds[a].map(Int.init) ?? -1 }
        UserDefaults.standard.set(d, forKey: Self.bindsKey)
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        down.removeAll()
        UserDefaults.standard.set(on, forKey: Self.onKey)
        Log.write("键盘映射：\(on ? "开" : "关")")
        onToggle?(on)
    }

    // MARK: 按键
    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { e in
            nonisolated(unsafe) let ev = e   // 本地事件监听本来就在主线程
            return MainActor.assumeIsolated { XboxKeyMap.shared.handle(ev) } ? nil : e
        }
    }

    /// 这个按键现在归键盘映射管吗（FrameInterp 自己的空格 / F 快捷键要让开）
    func isMapped(_ e: NSEvent) -> Bool {
        if listening != nil { return true }
        guard streaming, !e.modifierFlags.contains(.command), let a = action(for: e.keyCode) else { return false }
        return a == .toggle || enabled
    }

    /// 返回 true = 吃掉
    func handle(_ e: NSEvent) -> Bool {
        if let a = listening {   // 设置里正在改键：下一个键就是新键位（Esc 取消）
            if e.type == .keyDown {
                if e.keyCode != 53 || a == .b { bind(a, to: e.keyCode) }
                listening = nil
                swallowUp.insert(e.keyCode)
                return true
            }
            if e.type == .flagsChanged, KeyNames.modifiers.contains(e.keyCode), isPress(e) {
                bind(a, to: e.keyCode); listening = nil; return false
            }
            return e.type == .keyUp
        }
        if e.type == .keyUp, swallowUp.remove(e.keyCode) != nil { return true }
        guard streaming, !(NSApp.keyWindow?.firstResponder is NSText) else { return false }
        if e.modifierFlags.contains(.command) && e.type != .flagsChanged { return false }
        guard let a = action(for: e.keyCode) else { return false }
        if a == .toggle {
            guard e.type == .keyDown else { return e.type == .keyUp }
            if !e.isARepeat { setEnabled(!enabled) }
            return true
        }
        guard enabled else { return false }
        switch e.type {
        case .flagsChanged:
            if isPress(e) { down.insert(e.keyCode) } else { down.remove(e.keyCode) }
            return false
        case .keyDown:
            if !e.isARepeat { down.insert(e.keyCode) }
            return true
        default:
            down.remove(e.keyCode)
            return true
        }
    }

    private func isPress(_ e: NSEvent) -> Bool {
        switch e.keyCode {
        case 56, 60: return e.modifierFlags.contains(.shift)
        case 59, 62: return e.modifierFlags.contains(.control)
        case 58, 61: return e.modifierFlags.contains(.option)
        case 57: return e.modifierFlags.contains(.capsLock)
        default: return !down.contains(e.keyCode)
        }
    }

    /// 现在键盘按住的东西（给 XboxInput 合并）：按键位、四个摇杆轴（-1～1）、两个扳机（0～1）
    func state() -> (mask: UInt16, axes: [Float], lt: Float, rt: Float)? {
        guard streaming, enabled, !down.isEmpty else { return nil }
        var mask: UInt16 = 0
        var ax: [Float] = [0, 0, 0, 0]
        var lt: Float = 0, rt: Float = 0
        for k in down {
            guard let a = action(for: k) else { continue }
            if let b = a.bit { mask |= b }
            if let s = a.stick { ax[s.axis] += s.dir }
            if a == .lt { lt = 1 }
            if a == .rt { rt = 1 }
        }
        for i in 0..<4 { ax[i] = max(-1, min(1, ax[i])) }
        for (x, y) in [(0, 1), (2, 3)] where ax[x] != 0 && ax[y] != 0 { ax[x] *= 0.7071; ax[y] *= 0.7071 }   // 斜着推不超过 1
        return (mask, ax, lt, rt)
    }

    /// 手柄图上一个控件对应的几个动作
    static func actions(of c: PadControl) -> [PadKey] {
        switch c {
        case .ls: return [.stickUp, .stickDown, .stickLeft, .stickRight, .l3]
        case .rs: return [.rStickUp, .rStickDown, .rStickLeft, .rStickRight, .r3]
        case .dpad: return [.dpadUp, .dpadDown, .dpadLeft, .dpadRight]
        case .lt: return [.lt]
        case .rt: return [.rt]
        case .lb: return [.lb]
        case .rb: return [.rb]
        case .view: return [.view]
        case .menu: return [.menu]
        case .home: return [.home]
        case .a: return [.a]
        case .b: return [.b]
        case .x: return [.x]
        case .y: return [.y]
        }
    }

    /// 控件上显示的键（摇杆 / 十字键显示四个方向的键）
    func label(_ c: PadControl) -> String {
        // 摇杆 / 十字键按 上 左 下 右 排（W A S D 的习惯）
        var acts = Self.actions(of: c).filter { $0 != .l3 && $0 != .r3 }
        if acts.count == 4 { acts = [acts[0], acts[2], acts[1], acts[3]] }
        let keys = acts.compactMap { binds[$0].map { KeyNames.name($0) } }
        if keys.isEmpty { return "—" }
        let short = keys.map { $0.count > 2 ? String($0.prefix(1)) : $0 }
        return keys.count == 1 ? keys[0] : short.joined(separator: " ")
    }
}

/// FI_KEYMAPTEST=1：程序内造按键事件直接交给 handle()（不经过系统，不会发到别的 App），检查合出来的手柄状态；测完恢复原来的键位和开关
@MainActor
enum XboxKeyMapTest {
    static func run() {
        let km = XboxKeyMap.shared
        let savedOn = km.enabled, savedBinds = km.binds
        func ev(_ code: UInt16, _ down: Bool) -> NSEvent {
            NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                             context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        }
        var ok = 0, total = 0
        func check(_ name: String, _ cond: Bool) { total += 1; if cond { ok += 1 } else { Log.write("键盘映射自测：\(name) 不对") } }
        km.resetDefaults()
        km.streaming = true
        km.setEnabled(false)
        check("关着时不吃键", km.handle(ev(13, true)) == false && km.state() == nil)
        _ = km.handle(ev(13, false))
        check("开关键 B 打开", km.handle(ev(11, true)) && km.enabled); _ = km.handle(ev(11, false))
        for c: UInt16 in [13, 2, 36, 35] { _ = km.handle(ev(c, true)) }   // W D 回车 P
        let st = km.state()
        check("W+D 斜推", st.map { abs($0.axes[0] - 0.7071) < 0.01 && abs($0.axes[1] - 0.7071) < 0.01 } ?? false)
        check("回车 = A", st.map { $0.mask & 16 != 0 } ?? false)
        check("P = RT", st.map { $0.rt == 1 && $0.lt == 0 } ?? false)
        let bytes = st.map { XboxInput.encode(mask: $0.mask, axes: $0.axes, lt: $0.lt, rt: $0.rt) } ?? []
        check("编码 23 字节", bytes.count == 23 && bytes[1] == 16)
        for c: UInt16 in [13, 2, 36, 35] { _ = km.handle(ev(c, false)) }
        check("全松开后没状态", km.state() == nil)
        km.listening = .a
        _ = km.handle(ev(49, true)); _ = km.handle(ev(49, false))   // 改 A 为空格
        check("改键：A = 空格", km.key(for: .a) == 49 && km.listening == nil)
        _ = km.handle(ev(49, true))
        check("空格现在按 A", km.state().map { $0.mask & 16 != 0 } ?? false)
        _ = km.handle(ev(49, false))
        km.streaming = false
        check("不在串流时不吃键", km.handle(ev(13, true)) == false)
        // 恢复
        for (a, c) in savedBinds { km.bind(a, to: c) }
        for a in PadKey.allCases where savedBinds[a] == nil { km.unbind(a) }
        km.setEnabled(savedOn)
        Log.write("键盘映射自测：\(ok)/\(total) 通过（测完恢复了原来的键位和开关）")
    }
}

/// 手柄图上能点的控件
enum PadControl: String, CaseIterable, Identifiable {
    case lt, rt, lb, rb, ls, rs, dpad, view, menu, home, a, b, x, y
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ls: return "左摇杆"
        case .rs: return "右摇杆"
        case .dpad: return "十字键"
        case .view: return "视图键"
        case .menu: return "菜单键"
        case .home: return "Xbox 键"
        default: return rawValue.uppercased()
        }
    }
}

// MARK: - 界面：手柄预览图 + 改键

/// 一行：动作名 + 当前键 + 改 / 清除
struct BindRow: View {
    @ObservedObject var km: XboxKeyMap
    let action: PadKey
    var body: some View {
        HStack(spacing: 8) {
            Text(action.name).font(.system(size: 12)).foregroundStyle(Theme.text)
            Spacer()
            let listening = km.listening == action
            Text(listening ? "按一个键…（Esc 取消）" : km.key(for: action).map { KeyNames.name($0) } ?? "未设")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(listening ? Theme.accent : km.key(for: action) == nil ? Theme.faint : Theme.text)
                .padding(.horizontal, 8).frame(minWidth: 54, minHeight: 22)
                .background(listening ? Theme.accent.opacity(0.16) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            SmallButton(title: Lang.english ? "Change" : "改") { km.listening = action }
            if km.key(for: action) != nil { SmallButton(title: "清除") { km.unbind(action) } }
        }
    }
}

/// 手柄预览图：照 Xbox Series 手柄的比例自己画的矢量图（不用任何官方图片和商标图形）。2026-11-29 用户嫌第一版太别扭，重画
struct PadDiagram: View {
    @ObservedObject var km: XboxKeyMap
    @Binding var sel: PadControl
    static let W: CGFloat = 380, H: CGFloat = 250
    /// 机身在画布里的位置（上面留给扳机）
    static let body = CGRect(x: 6, y: 34, width: 368, height: 212)
    static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: body.minX + x * body.width, y: body.minY + y * body.height) }

    var body: some View {
        ZStack {
            // 扳机（在机身后面）
            spot(.lt, at: CGPoint(x: 86, y: 22), size: CGSize(width: 64, height: 30), kind: .trigger(left: true))
            spot(.rt, at: CGPoint(x: 294, y: 22), size: CGSize(width: 64, height: 30), kind: .trigger(left: false))
            // 机身：阴影 + 渐变 + 顶部高光 + 描边
            PadBody().fill(Color.black.opacity(0.45)).offset(y: 5).blur(radius: 6)
                .frame(width: Self.body.width, height: Self.body.height).position(x: Self.body.midX, y: Self.body.midY)
            PadBody().fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.16), Color(white: 0.11)], startPoint: .top, endPoint: .bottom))
                .frame(width: Self.body.width, height: Self.body.height).position(x: Self.body.midX, y: Self.body.midY)
            PadBody().stroke(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                .frame(width: Self.body.width, height: Self.body.height).position(x: Self.body.midX, y: Self.body.midY)
            // 摇杆 / 十字键的凹槽
            well(Self.pt(0.255, 0.33), 66); well(Self.pt(0.615, 0.60), 66); well(Self.pt(0.385, 0.60), 62)
            // 分享键（装饰，不能映射）
            Capsule().fill(Color.black.opacity(0.5)).frame(width: 14, height: 8).position(Self.pt(0.5, 0.42))

            // 肩键：贴着机身上沿，微微倾斜
            spot(.lb, at: Self.pt(0.22, 0.035), size: CGSize(width: 82, height: 20), kind: .bumper(-9))
            spot(.rb, at: Self.pt(0.78, 0.035), size: CGSize(width: 82, height: 20), kind: .bumper(9))
            spot(.home, at: Self.pt(0.5, 0.16), size: CGSize(width: 34, height: 34), kind: .guide)
            spot(.view, at: Self.pt(0.415, 0.33), size: CGSize(width: 26, height: 26), kind: .small("rectangle.on.rectangle"))
            spot(.menu, at: Self.pt(0.585, 0.33), size: CGSize(width: 26, height: 26), kind: .small("line.3.horizontal"))
            spot(.ls, at: Self.pt(0.255, 0.33), size: CGSize(width: 54, height: 54), kind: .stick)
            spot(.rs, at: Self.pt(0.615, 0.60), size: CGSize(width: 54, height: 54), kind: .stick)
            spot(.dpad, at: Self.pt(0.385, 0.60), size: CGSize(width: 52, height: 52), kind: .dpad)
            let f = Self.pt(0.745, 0.33)
            spot(.y, at: CGPoint(x: f.x, y: f.y - 25), size: CGSize(width: 29, height: 29), kind: .face(Color(red: 0.97, green: 0.80, blue: 0.20)))
            spot(.x, at: CGPoint(x: f.x - 25, y: f.y), size: CGSize(width: 29, height: 29), kind: .face(Color(red: 0.28, green: 0.58, blue: 0.98)))
            spot(.b, at: CGPoint(x: f.x + 25, y: f.y), size: CGSize(width: 29, height: 29), kind: .face(Color(red: 0.95, green: 0.32, blue: 0.30)))
            spot(.a, at: CGPoint(x: f.x, y: f.y + 25), size: CGSize(width: 29, height: 29), kind: .face(Color(red: 0.38, green: 0.82, blue: 0.40)))
        }
        .frame(width: Self.W, height: Self.H)
    }

    private func well(_ c: CGPoint, _ d: CGFloat) -> some View {
        Circle().fill(RadialGradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0.25)], center: .center, startRadius: d * 0.2, endRadius: d * 0.5))
            .overlay(Circle().stroke(Color.white.opacity(0.06), lineWidth: 1))
            .frame(width: d, height: d).position(c)
    }

    enum Kind { case trigger(left: Bool), bumper(Double), guide, small(String), stick, dpad, face(Color) }

    @ViewBuilder
    private func spot(_ c: PadControl, at p: CGPoint, size: CGSize, kind: Kind) -> some View {
        let on = sel == c
        let ring = on ? Theme.accent : Color.white.opacity(0.14)
        let key = km.label(c)
        Button { sel = c } label: {
            ZStack {
                switch kind {
                case .trigger(let left):
                    TriggerShape(left: left)
                        .fill(LinearGradient(colors: [Color(white: on ? 0.32 : 0.24), Color(white: 0.12)], startPoint: .top, endPoint: .bottom))
                        .overlay(TriggerShape(left: left).stroke(ring, lineWidth: on ? 2 : 1))
                case .bumper:
                    Capsule().fill(LinearGradient(colors: [Color(white: on ? 0.34 : 0.26), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
                        .overlay(Capsule().strokeBorder(ring, lineWidth: on ? 2 : 1))
                case .guide:
                    Circle().fill(RadialGradient(colors: [Color(white: 0.35), Color(white: 0.12)], center: .topLeading, startRadius: 2, endRadius: 30))
                        .overlay(Circle().strokeBorder(on ? Theme.accent : Color.white.opacity(0.22), lineWidth: on ? 2 : 1))
                case .small:
                    Circle().fill(Color(white: 0.10)).overlay(Circle().strokeBorder(ring, lineWidth: on ? 2 : 1))
                case .stick:
                    Circle().fill(RadialGradient(colors: [Color(white: 0.30), Color(white: 0.09)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 2, endRadius: 34))
                        .overlay(Circle().inset(by: 8).stroke(Color.white.opacity(0.05), lineWidth: 6))
                        .overlay(Circle().strokeBorder(on ? Theme.accent : Color.black.opacity(0.6), lineWidth: on ? 2.5 : 1))
                        .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                case .dpad:
                    CrossShape().fill(LinearGradient(colors: [Color(white: 0.26), Color(white: 0.10)], startPoint: .top, endPoint: .bottom))
                        .overlay(CrossShape().stroke(on ? Theme.accent : Color.white.opacity(0.14), lineWidth: on ? 2 : 1))
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                case .face(let col):
                    Circle().fill(RadialGradient(colors: [Color(white: 0.24), Color(white: 0.06)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 1, endRadius: 18))
                        .overlay(Circle().strokeBorder(on ? Theme.accent : col.opacity(0.35), lineWidth: on ? 2 : 1))
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                }
                // 按钮上的字：名字 + 绑定的键
                VStack(spacing: 0) {
                    switch kind {
                    case .face(let col): Text(c.title).font(.system(size: 12, weight: .heavy)).foregroundStyle(col)
                    case .guide: Image(systemName: "circle.circle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.white.opacity(0.85))
                    case .small(let icon): Image(systemName: icon).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.white.opacity(0.8))
                    case .stick, .dpad: Text(c.title).font(.system(size: 8, weight: .bold)).foregroundStyle(Color.white.opacity(0.45))
                    default: Text(c.title).font(.system(size: 9, weight: .bold)).foregroundStyle(Color.white.opacity(0.55))
                    }
                    Text(key)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(on ? Theme.accent : Color.white.opacity(0.92))
                        .lineLimit(1).minimumScaleFactor(0.55)
                        .padding(.horizontal, 2)
                }
                .offset(y: { if case .trigger = kind { return -2 } else { return 0 } }())
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(c.title)
        .rotationEffect({ if case .bumper(let d) = kind { return .degrees(d) } else { return .zero } }())
        .position(p)
    }
}

/// 机身外形：照 Xbox Series 手柄的比例（肩部、两个往下外张的握把、中间下沿内凹）
private struct PadBody: SwiftUI.Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.5, 0.06))
        path.addCurve(to: p(0.79, 0.0), control1: p(0.62, 0.05), control2: p(0.70, -0.01))
        path.addCurve(to: p(0.965, 0.30), control1: p(0.89, 0.01), control2: p(0.95, 0.15))
        path.addCurve(to: p(0.905, 0.97), control1: p(0.99, 0.52), control2: p(1.0, 0.86))
        path.addCurve(to: p(0.755, 0.90), control1: p(0.86, 1.02), control2: p(0.79, 0.99))
        path.addCurve(to: p(0.635, 0.74), control1: p(0.725, 0.83), control2: p(0.69, 0.76))
        path.addCurve(to: p(0.365, 0.74), control1: p(0.56, 0.71), control2: p(0.44, 0.71))
        path.addCurve(to: p(0.245, 0.90), control1: p(0.31, 0.76), control2: p(0.275, 0.83))
        path.addCurve(to: p(0.095, 0.97), control1: p(0.21, 0.99), control2: p(0.14, 1.02))
        path.addCurve(to: p(0.035, 0.30), control1: p(0.0, 0.86), control2: p(0.01, 0.52))
        path.addCurve(to: p(0.21, 0.0), control1: p(0.05, 0.15), control2: p(0.11, 0.01))
        path.addCurve(to: p(0.5, 0.06), control1: p(0.30, -0.01), control2: p(0.38, 0.05))
        path.closeSubpath()
        return path
    }
}

/// 扳机：上面圆、下面平
private struct TriggerShape: SwiftUI.Shape {
    let left: Bool
    func path(in r: CGRect) -> Path {
        var p = Path()
        let rr = r.height * 0.55
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + rr * (left ? 0.9 : 0.6)))
        p.addQuadCurve(to: CGPoint(x: r.minX + rr, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - rr, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + rr * (left ? 0.6 : 0.9)), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// 十字键
private struct CrossShape: SwiftUI.Shape {
    func path(in r: CGRect) -> Path {
        let t = r.width * 0.36
        var p = Path()
        p.addRoundedRect(in: CGRect(x: r.midX - t / 2, y: r.minY, width: t, height: r.height), cornerSize: CGSize(width: 4, height: 4))
        p.addRoundedRect(in: CGRect(x: r.minX, y: r.midY - t / 2, width: r.width, height: t), cornerSize: CGSize(width: 4, height: 4))
        return p
    }
}
#endif
