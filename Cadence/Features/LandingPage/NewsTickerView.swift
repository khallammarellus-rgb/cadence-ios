import SwiftUI

struct NewsTickerView: View {
    @ObservedObject var service: TickerDataService

    var body: some View {
        MarqueeTickerText(text: service.tickerText)
            .frame(height: 22)
            .opacity(0.72)
            .onAppear { service.start() }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                service.refreshClock()
            }
    }
}

private struct MarqueeTickerText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var segmentWidth: CGFloat = 0
    @State private var animate = false

    private let font = Font.custom("CourierNewPSMT", size: 11)

    var body: some View {
        GeometryReader { geo in
            if reduceMotion {
                segment
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
            } else {
            HStack(spacing: 48) {
                segment
                segment
            }
            .offset(x: animate ? -(segmentWidth + 48) : geo.size.width)
            .onAppear { restartAnimation(containerWidth: geo.size.width) }
            .onChange(of: text) { _, _ in
                animate = false
                restartAnimation(containerWidth: geo.size.width)
            }
            }
        }
        .clipped()
        // Fade the text itself at the edges instead of laying black smudges over the map.
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.06),
                    .init(color: .black, location: 0.94),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }

    private var segment: some View {
        Text(text)
            .font(font)
            .foregroundStyle(CadenceLightSkin.onMapSecondaryText)
            .fixedSize()
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { segmentWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, w in segmentWidth = w }
                }
            )
    }

    private func restartAnimation(containerWidth: CGFloat) {
        guard segmentWidth > 0 else { return }
        let travel = segmentWidth + 48
        // Points per second — slow enough to read while standing, not a distraction.
        let duration = Double(travel + containerWidth) / 12
        animate = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.linear(duration: duration).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
    }
}