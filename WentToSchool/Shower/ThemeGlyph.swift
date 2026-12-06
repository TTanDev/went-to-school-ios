import SwiftUI

/// 主题图标 —— 自绘「日蚀形变」组件（二开 v4）。
///
/// ## 设计
///
/// - **浅色**：暖色圆盘 + 8 条光芒
/// - **深色**：影子圆盘从右侧扫入把圆盘"咬"成月牙，光芒收拢淡出，星点淡入
/// - 两种状态由同一个图形连续变形而来（`isDark` 单值驱动全部子动画），
///   切换是形变而不是换图 —— 参考系统外观切换的经典 eclipse morph
/// - `auto` 为 true 时右下角加一枚强调色小圆点，表示"跟随系统"（共用同一套图形）
struct ThemeGlyph: View {
    let isDark: Bool
    /// 跟随系统模式：图标仅作状态展示（右下角带自动徽标）
    let auto: Bool
    var size: CGFloat = 22

    @Environment(\.appColors) private var colors

    private var sunColor: Color { Color(hex: 0xFFC53D) }
    private var discColor: Color { isDark ? colors.textPrimary : sunColor }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            glyph
                // 单值驱动：isDark 变化时所有子视图同步形变
                .animation(.spring(response: 0.45, dampingFraction: 0.78), value: isDark)

            if auto {
                // 自动主题徽标：右下角强调色小圆点
                Circle()
                    .frame(width: size * 0.30, height: size * 0.30)
                    .foregroundStyle(colors.accent)
                    .overlay(
                        Circle().strokeBorder(colors.background, lineWidth: 1.5)
                    )
                    .offset(x: size * 0.12, y: size * 0.12)
            }
        }
        .frame(width: size, height: size, alignment: .center)
    }

    // MARK: - 图形本体

    private var glyph: some View {
        ZStack {
            // 光芒：8 条短棒，深色时收拢并淡出
            ForEach(0..<8, id: \.self) { i in
                Capsule()
                    .frame(width: size * 0.085, height: size * 0.20)
                    .offset(y: -size * 0.40)
                    .rotationEffect(.degrees(Double(i) * 45))
                    .scaleEffect(isDark ? 0.35 : 1)
                    .opacity(isDark ? 0 : 1)
            }

            // 星点：深色时在右上区域淡入（错落两颗）
            star(at: CGPoint(x: size * 0.16, y: -size * 0.16), scale: 1.0)
            star(at: CGPoint(x: size * 0.30, y: -size * 0.02), scale: 0.65)

            // 圆盘 + 蚀影：影子扫入把圆盘咬成月牙
            ZStack {
                Circle()
                    .frame(width: size * 0.58, height: size * 0.58)
                    .foregroundStyle(discColor)
                Circle()
                    .frame(width: size * 0.58, height: size * 0.58)
                    .offset(x: isDark ? -size * 0.24 : size * 0.58, y: isDark ? -size * 0.06 : 0)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
    }

    private func star(at point: CGPoint, scale: CGFloat) -> some View {
        Circle()
            .frame(width: size * 0.075 * scale, height: size * 0.075 * scale)
            .foregroundStyle(colors.textPrimary)
            .offset(x: point.x, y: point.y)
            .scaleEffect(isDark ? 1 : 0.2)
            .opacity(isDark ? 1 : 0)
    }
}
