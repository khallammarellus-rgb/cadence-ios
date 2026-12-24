import SwiftUI
import UIKit

struct LaunchScreenView: View {
    var onFinished: (() -> Void)?

    /// Drawn once per launch, when typing starts, so text + speaker never desync. Not drawn in the
    /// initializer: SwiftUI re-runs that on every parent redraw, which would skip lines in the deck.
    /// The skin picks the pool: a service skin shows its own lines, the CADENCE skin every line.
    @State private var quote: ServiceQuote?
    @State private var displayedText = ""
    @State private var logoOpacity: Double = 0.0
    @State private var cursorVisible = true
    @State private var isTypingComplete = false
    /// The italic context line under the attribution fades in after the quote is typed.
    @State private var contextOpacity: Double = 0
    /// Kept so it can be stopped: it used to fire every 0.55 s for the life of the app.
    @State private var cursorTimer: Timer?

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            // Large mark, bleeds off right like Marine lock-screen treatment.
            let markSize = min(side * 0.95, 340)

            ZStack {
                // Diagonal ground + splash (Marine navy/red style for every skin).
                CadenceTheme.loadingGradient
                    .ignoresSafeArea()

                // Large mark off-center right, bleeding off screen.
                HStack {
                    Spacer(minLength: 0)
                    Group {
                        if UIImage(named: CadenceTheme.markImageName) != nil {
                            Image(CadenceTheme.markImageName)
                                .resizable()
                                .scaledToFit()
                        } else {
                            Image(systemName: CadenceTheme.markSystemImage)
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(CadenceTheme.gold.opacity(0.55))
                        }
                    }
                    .frame(width: markSize, height: markSize)
                    .opacity(logoOpacity * 0.16)
                    .offset(x: markSize * 0.28, y: geometry.size.height * 0.06)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)

                VStack(spacing: 16) {
                    Text(displayedText + (isTypingComplete ? "" : (cursorVisible ? "█" : "")))
                        .font(.system(size: 17, weight: .regular, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineSpacing(3)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if isTypingComplete, let quote {
                        Text("— " + quote.attribution)
                            .font(.system(size: 13, weight: .regular, design: .monospaced))
                            .foregroundStyle(CadenceLightSkin.splashRank)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)

                        if let context = quote.context {
                            Text(context)
                                .font(.system(size: 13, weight: .regular, design: .monospaced).italic())
                                .foregroundStyle(.white.opacity(0.75))
                                .lineSpacing(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .opacity(contextOpacity)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .frame(width: geometry.size.width * 0.72, alignment: .leading)
                .frame(maxHeight: geometry.size.height * 0.5, alignment: .top)
                .padding(.top, geometry.safeAreaInsets.top + 72)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // Subtle Cadence wordmark at bottom (C A D E N C E).
                VStack {
                    Spacer()
                    CadenceBrand.wordmarkText
                        .padding(.bottom, max(geometry.safeAreaInsets.bottom, 12) + 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .overlay(alignment: .top) {
                DeviceStatusBarView()
                    .padding(.top, geometry.safeAreaInsets.top + 10)
                    .frame(width: geometry.size.width)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
        .statusBar(hidden: true)
        .task { await runFancySequence() }
        .onAppear {
            withAnimation(.easeIn(duration: 2.2)) {
                logoOpacity = 1.0
            }
            startCursorBlink()
        }
        .onChange(of: isTypingComplete) { _, done in
            if done { stopCursorBlink() }
        }
        .onDisappear { stopCursorBlink() }
    }

    private func startCursorBlink() {
        cursorTimer?.invalidate()
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: true) { _ in
            withAnimation(.linear(duration: 0.05)) {
                cursorVisible.toggle()
            }
        }
    }

    private func stopCursorBlink() {
        cursorTimer?.invalidate()
        cursorTimer = nil
    }

    @MainActor
    private func runFancySequence() async {
        let quote = self.quote ?? ServiceQuotesProvider.next()
        self.quote = quote
        let full = quote.text
        displayedText = ""
        isTypingComplete = false
        let started = ContinuousClock.now
        let maxDuration: Duration = .seconds(10)

        // Readable typewriter pace (was too fast / cut short).
        for (i, ch) in full.enumerated() {
            if Task.isCancelled { return }
            if ContinuousClock.now - started > maxDuration {
                displayedText = full
                break
            }
            displayedText.append(ch)
            let delay: UInt64 = ch == " " || ch == "," || ch == "." ? 55_000_000 : 42_000_000
            try? await Task.sleep(nanoseconds: delay)
            if i > 0, i % 28 == 0 {
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        isTypingComplete = true
        // Hold fully typed quote briefly before dismissing (shorter if we already hit the cap).
        var hold: UInt64 = ContinuousClock.now - started > maxDuration ? 400_000_000 : 2_000_000_000
        if quote.context != nil {
            withAnimation(.easeIn(duration: 0.8).delay(0.6)) { contextOpacity = 1 }
            // Time to read the context, kept inside RootView's 12 s splash failsafe.
            let elapsed = Double((ContinuousClock.now - started).components.seconds)
            hold = UInt64(max(1.5, min(5.0, 11.0 - elapsed)) * 1_000_000_000)
        }
        try? await Task.sleep(nanoseconds: hold)
        if !Task.isCancelled {
            onFinished?()
        }
    }
}
