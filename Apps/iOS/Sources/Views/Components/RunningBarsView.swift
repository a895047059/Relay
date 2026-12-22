import SwiftUI

struct RunningBarsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private let heights: [[CGFloat]] = [[5, 12, 7], [10, 6, 12], [7, 10, 4], [12, 5, 9]]

    private func bars(_ phase: Int) -> some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .frame(width: 2.5, height: 12)
                    .scaleEffect(x: 1, y: heights[phase][index] / 12)
            }
        }
        .frame(width: 14, height: 14)
    }

    var body: some View {
        Group {
            if reduceMotion || scenePhase != .active {
                bars(0)
            } else {
                PhaseAnimator(0..<heights.count) { phase in
                    bars(phase)
                } animation: { _ in
                    .easeInOut(duration: 0.32)
                }
            }
        }
        .accessibilityElement(children: .ignore)
    }
}
