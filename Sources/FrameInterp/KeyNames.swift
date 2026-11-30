import Foundation

// MARK: - 键名（按键位置 keyCode → 显示的名字）
// 键盘当手柄（测试版 KeyPad、原生 Xbox 串流的键盘映射 XboxKeyMap）共用。按键盘位置，不受输入法影响。
enum KeyNames {
    static func name(_ c: UInt16) -> String {
        let names: [UInt16: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
            16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
            30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "回车", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
            43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "空格", 50: "`", 51: "删除", 53: "Esc",
            56: "左 Shift", 60: "右 Shift", 59: "左 Control", 62: "右 Control", 58: "左 Option", 61: "右 Option", 57: "大写锁定",
            123: "←", 124: "→", 125: "↓", 126: "↑", 117: "向前删除", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            82: "小键盘 0", 83: "小键盘 1", 84: "小键盘 2", 85: "小键盘 3", 86: "小键盘 4", 87: "小键盘 5", 88: "小键盘 6", 89: "小键盘 7",
            91: "小键盘 8", 92: "小键盘 9", 76: "小键盘回车",
        ]
        if Lang.english, let en = english[c] { return en }
        return names[c] ?? (Lang.english ? "Key \(c)" : "键 \(c)")
    }

    /// 英文界面下中文键名的对应
    static let english: [UInt16: String] = [
        36: "Return", 49: "Space", 51: "Delete", 56: "Left Shift", 60: "Right Shift", 59: "Left Control", 62: "Right Control",
        58: "Left Option", 61: "Right Option", 57: "Caps Lock", 117: "Fwd Delete",
        82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5", 88: "Keypad 6", 89: "Keypad 7",
        91: "Keypad 8", 92: "Keypad 9", 76: "Keypad Enter",
    ]

    /// 修饰键（按下 / 松开走 flagsChanged）：左右 Shift、Control、Option、Caps Lock
    static let modifiers: Set<UInt16> = [56, 60, 59, 62, 58, 61, 57]
}
