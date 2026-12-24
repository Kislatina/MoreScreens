import SwiftUI

struct Wallpaper: View {
    @Environment(\.colorScheme) var scheme
    var body: some View {
        Canvas { context, size in
            let night = scheme == .dark
            let w = size.width
            let h = size.height
            func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: w * x, y: h * y) }
            func rgb(_ hex: Int) -> Color {
                Color(
                    red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255
                )
            }
            let sky = night ? [0x10282e, 0x26433f, 0x376055] : [0xd4e7e6, 0xf1f5ee, 0xfff0cc]
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .linearGradient(
                    Gradient(colors: sky.map(rgb)), startPoint: pt(0.5, 0), endPoint: pt(0.55, 0.84)))
            let glow = night ? Color.mint.opacity(0.15) : Color.white.opacity(0.8)
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [glow, .clear]), center: pt(0.73, 0.43), startRadius: 0, endRadius: w * 0.49))
            func ridge(
                _ start: Double, _ first: [Double], _ last: [Double], _ colors: [Int], _ dark: [Int],
                reverse: Bool = false
            ) {
                var p = Path()
                p.move(to: pt(-0.02, start))
                for a in [first, last] {
                    p.addCurve(to: pt(a[4], a[5]), control1: pt(a[0], a[1]), control2: pt(a[2], a[3]))
                }
                p.addLine(to: pt(1.02, 1.05))
                p.addLine(to: pt(-0.02, 1.05))
                p.closeSubpath()
                context.fill(
                    p,
                    with: .linearGradient(
                        Gradient(colors: (night ? dark : colors).map(rgb)),
                        startPoint: pt(reverse ? 1 : 0, 0.68), endPoint: pt(reverse ? 0 : 1, 1)))
                context.stroke(p, with: .color(.white.opacity(night ? 0.075 : 0.32)), lineWidth: 0.9)
            }
            ridge(
                0.5, [0.25, 0.56, 0.31, 0.88, 0.66, 0.72], [0.83, 0.64, 0.92, 0.47, 1.02, 0.44],
                [0x98bdb4, 0xc0d9c0, 0xe8edbd], [0x274946, 0x45736a, 0x75937a])
            ridge(
                0.61, [0.23, 0.5, 0.53, 1.05, 0.9, 0.69], [0.97, 0.62, 0.98, 0.54, 1.02, 0.53],
                [0x6ba69c, 0x97c7ae, 0xe0eaba], [0x244643, 0x35615c, 0x567560])
            ridge(
                0.94, [0.27, 0.99, 0.52, 0.67, 0.77, 0.68], [0.90, 0.69, 0.99, 0.74, 1.02, 0.77],
                [0x397d75, 0x72ad93, 0xd1e8a7], [0x102d31, 0x274e48, 0x648f69], reverse: true)
            ridge(
                0.68, [0.21, 0.62, 0.32, 0.94, 0.65, 0.9], [0.89, 0.87, 0.91, 0.65, 1.02, 0.63],
                [0x236b64, 0x468c78, 0x98c47e], [0x163533, 0x29544b, 0x608662])
            ridge(
                0.79, [0.18, 0.83, 0.31, 1.08, 0.61, 0.9], [0.81, 0.78, 0.88, 0.76, 1.02, 0.86],
                [0x0d4547, 0x287365, 0x7aba87], [0x0b2629, 0x133931, 0x49705c], reverse: true)
            ridge(
                0.83, [0.22, 0.69, 0.4, 1.06, 0.77, 0.99], [0.88, 0.97, 0.97, 0.94, 1.02, 0.92],
                [0x124b49, 0x257668, 0x318673], [0x091f22, 0x133830, 0x194336])
        }
        .accessibilityHidden(true)
    }
}
