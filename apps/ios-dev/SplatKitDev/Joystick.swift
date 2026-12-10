import SwiftUI

/// A thumb stick that reports a direction in [-1, 1] on each axis while held.
struct Joystick: View {
    let onChange: (_ forward: Float, _ right: Float) -> Void
    @State private var offset = CGSize.zero
    private let radius: CGFloat = 60
    private let knobDiameter: CGFloat = 44

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.12)).frame(width: radius * 2, height: radius * 2)
            Circle().fill(Color.white.opacity(0.5))
                .frame(width: knobDiameter, height: knobDiameter)
                .offset(offset)
        }
        .frame(width: radius * 2, height: radius * 2)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    var stick = drag.translation
                    let len = hypot(stick.width, stick.height)
                    if len > radius {
                        stick = CGSize(width: stick.width / len * radius,
                                       height: stick.height / len * radius)
                    }
                    offset = stick
                    onChange(Float(-stick.height / radius), Float(stick.width / radius))
                }
                .onEnded { _ in
                    offset = .zero
                    onChange(0, 0)
                }
        )
    }
}
