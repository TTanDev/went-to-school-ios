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

/// 单行文本，尾部优先省略（保留结尾）。
///
/// 设备名有辨识度的部分在结尾（如房号与位置），MAC 厂商前缀也固定、差异在末尾。
/// 普通 `Text` 放不下时会折行把卡片撑变形，系统大字号下尤为明显。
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

/// 设备图标块：彩色圆角底 + 图标。
///
/// 花洒与牙刷使用内置矢量图标（`DeviceIcons`），其余类型沿用 emoji，数据层无需迁移。
/// 图标固定用白色，避免与设备类型底色（洗手台橙、饮水机绿、其余蓝）撞色糊成一团。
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

/// 顶部轻提示气泡，全 App 共用（用水提示、设置提示等）。
/// 背景跟随外观主题：浅色纯白、深色纯黑；靠细描边与页面背景区分边界。
///
/// ⚠️ 不要加阴影：模糊阴影在弹出/收起动画里每帧重算、还把光栅化范围撑大，动画会掉帧；
/// 换成无模糊的偏移投影又会在气泡下方露出硬边。只靠描边即可。
struct WtsToast: View {
    let message: String
    @Environment(\.isDarkMode) private var isDark

    var body: some View {
        HStack(spacing: 10) {
            Image("AppLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            // ⚠️ 必须单行：多行会把气泡撑成方块，弹出位置也跟着跳
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isDark ? Color.white : Color.black)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .truncationMode(.tail)
        }
        .padding(.leading, 12)
        .padding(.trailing, 18)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(isDark ? Color.black : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.25) : Color.black.opacity(0.10), lineWidth: 1)
        )
        // 外边距与宽度上限由调用方放在光栅化之外，避免把透明区域一起光栅化
    }
}


// MARK: - 按钮样式

/// 强调色实心按钮（圆角 16）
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
