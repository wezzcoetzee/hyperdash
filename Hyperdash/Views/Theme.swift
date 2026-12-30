import SwiftUI
import UIKit

extension ShapeStyle where Self == Color {
    static var gain: Color { .gainText }
    static var loss: Color { .lossText }
    static var caution: Color { .cautionText }

    static func direction(isPositive: Bool) -> Color {
        isPositive ? .gain : .loss
    }

    static var gainText: Color { Theme.adaptive(light: 0x006A4F, dark: 0x80F4CF) }
    static var lossText: Color { Theme.adaptive(light: 0xB62742, dark: 0xFFA099) }
    static var cautionText: Color { Theme.adaptive(light: 0x854700, dark: 0xFFCE7A) }

    static func directionText(isPositive: Bool) -> Color {
        isPositive ? gainText : lossText
    }
}

enum Theme {
    static let badgeFillOpacity: Double = 0.18
    static let networkFillOpacity: Double = 0.22
    static let surfaceRadius: CGFloat = 16
    static let mint = adaptive(light: 0x006C68, dark: 0x74F2DC)
    static let ocean = adaptive(light: 0xEDF6F5, dark: 0x071D25)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x102E36)
    static let tide = LinearGradient(
        stops: [.init(color: adaptive(light: 0xBEECE6, dark: 0x104F58), location: 0),
                .init(color: ocean, location: 0.55)],
        startPoint: .topLeading, endPoint: .bottom
    )

    static func adaptive(light: Int, dark: Int) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension View {
    func tidalScreen() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.tide.ignoresSafeArea())
            .toolbarBackground(Theme.ocean, for: .navigationBar, .tabBar)
            .tint(Theme.mint)
    }
}
