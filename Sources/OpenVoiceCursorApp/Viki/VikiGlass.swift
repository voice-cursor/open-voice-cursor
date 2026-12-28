import SwiftUI

enum VikiGlass {
    static let text = Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255)
    static let secondary = Color(red: 81 / 255, green: 81 / 255, blue: 84 / 255)
}

extension View {
    func vikiGlass(in shape: some InsettableShape) -> some View {
        background(Color(white: 0.96).opacity(0.67), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.7), lineWidth: 0.85))
            .shadow(color: .black.opacity(0.15), radius: 5, y: 3)
    }
}
