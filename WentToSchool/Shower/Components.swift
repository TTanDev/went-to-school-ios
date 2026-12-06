import SwiftUI

/// 无淡出、缩放或系统按压背景；用于箭头、模式切换和卡片编辑。
struct InstantButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentTransition(.identity)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

// MARK: - 尾部优先省略

/// 单行文本，**尾部优先省略**（保留结尾）。
///
/// 为什么需要：设备名有辨识度的部分在**结尾**（房号 `320洗手台`），
/// MAC 的厂商前缀是固定的、区别也在末尾。普通 `Text` 放不下时会折行，
/// 把卡片撑变形——Android 注释里专门写了这个坑（系统字体调大更明显）。
struct TailEllipsisText: View {
    let text: String
    var fontSize: CGFloat = 15
    var weight: Font.Weight = .regular
    var color: Color

    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: weight))
            .foregroundStyle(color)
            .lineLimit(1)
            // 保留结尾、省略开头
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 图例点

/// 信号强度图例：`● 强`
struct LegendDot: View {
    let color: Color
    let label: String
    let textColor: Color

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(textColor)
        }
    }
}

// MARK: - 设备图标

/// 设备图标块：彩色圆角底 + 图标
///
/// 花洒 / 牙刷用项目自己的矢量图标（`DeviceIcons`），其余（饮水机）仍画 emoji——
/// 和 Android 的 `DeviceGlyph` 完全一致：那张映射表只覆盖这两个，
/// 数据层继续用 emoji 字符串，老数据零迁移。
///
/// ⚠️ 图标固定用**白色**：它压在设备类型色的圆底上（洗手台橙、饮水机绿、其余蓝），
/// 单色图标跟底色同色就糊了。
struct DeviceGlyph: View {
    let emoji: String
    var boxSize: CGFloat = 48
    var cornerRadius: CGFloat = 14
    var emojiSize: CGFloat = 22
    var iconSize: CGFloat = 26
    let background: Color

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(background)
            .frame(width: boxSize, height: boxSize)
            .overlay {
                if let icon = DeviceIcons.icon(for: emoji) {
                    VectorIconView(icon: icon, size: iconSize, tint: .white)
                } else {
                    Text(emoji)
                        .font(.system(size: emojiSize))
                }
            }
    }

    /// 上次使用和常用设备按设备类型使用固定底色。
    static func background(for emoji: String, defaultColor: Color = Color(hex: 0x2563EB)) -> Color {
        switch emoji {
        case "🪥": return Color(hex: 0xFFCC80)
        case "❄️", "♨️", "🚰": return Color(hex: 0x10B981)
        default: return defaultColor
        }
    }
}

// MARK: - Toast

/// 轻提示。Android 用自己的 `LinYuToast`（圆角深色胶囊 + 淡入淡出），
/// 这里用同样的视觉，挂在窗口顶层。
struct LinYuToast: View {
    let message: String
    let isDark: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            // ⚠️ 必须单行：多行会把气泡撑成方块，弹出位置也跟着跳
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(Color(hex: 0x1F2937))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .padding(.horizontal, 24)
        // 宽度上限：超长文案（「已绑定寝室：龙川北苑-3号楼南-3层-320」）要能截断
        .frame(maxWidth: 420, alignment: .center)
    }
}


// MARK: - 按钮样式

/// 强调色实心按钮（圆角 16，对照 Android 的 `RoundedCornerShape(16.dp)`）
struct AccentButtonStyle: ButtonStyle {
    let colors: AppColorSet
    var radius: CGFloat = 16
    var height: CGFloat = 40

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: height)
            .background(colors.accent.opacity(configuration.isPressed ? 0.82 : 1))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
