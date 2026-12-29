import SwiftUI

enum FamiljenTheme {
    static let ink = Color(red: 0.10, green: 0.16, blue: 0.25)
    static let navy = Color(red: 0.13, green: 0.21, blue: 0.32)
    static let sand = Color(red: 0.94, green: 0.91, blue: 0.85)
    static let champagne = Color(red: 0.83, green: 0.75, blue: 0.61)
    static let champagneDeep = Color(red: 0.58, green: 0.47, blue: 0.32)
    static let paper = Color(red: 0.985, green: 0.978, blue: 0.958)
    static let muted = Color(red: 0.48, green: 0.49, blue: 0.49)
}


/// Applies the user's Dynamic Type setting while retaining Familjen's chosen
/// system-font size, weight and design as the accessibility-size baseline.
struct FamiljenScaledSystemFont: ViewModifier {
    @ScaledMetric private var scaledSize: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) {
        self._scaledSize = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: scaledSize, weight: weight, design: design))
    }
}

extension View {
    func familjenScaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(FamiljenScaledSystemFont(size: size, weight: weight, design: design))
    }
}
