import SwiftUI

/// Muse Spaces 的玻璃只使用 iOS 26+ 原生 Liquid Glass。
/// 不绘制渐变、不叠加仿玻璃背景；玻璃只用于少量必要的悬浮控件。
struct LiquidGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content.glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct LiquidGlassBar: ViewModifier {
    func body(content: Content) -> some View {
        content.glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

struct LiquidGlassCircle: ViewModifier {
    func body(content: Content) -> some View {
        content.glassEffect(.regular.interactive(), in: .circle)
    }
}

extension View {
    func liquidGlassCapsule() -> some View { modifier(LiquidGlassCapsule()) }
    func liquidGlassBar() -> some View { modifier(LiquidGlassBar()) }
    func liquidGlassCircle() -> some View { modifier(LiquidGlassCircle()) }
}

/// 相邻玻璃控件共享系统采样区域，支持 iOS 26 原生形变过渡。
struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        GlassEffectContainer(spacing: spacing) { content }
    }
}

struct SettingsGearButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .accessibilityLabel("设置")
        }
        .liquidGlassCircle()
    }
}
