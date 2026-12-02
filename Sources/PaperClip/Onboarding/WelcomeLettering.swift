import SwiftUI

struct NotchWelcomeView: View {
    static let contentHeight: CGFloat = 120

    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    let reduceMotion: Bool
    let start: () -> Void

    @ViewState private var word = HandwrittenGreeting.Word.hello
    @ViewState private var drawn: CGFloat = 0
    @ViewState private var heart: CGFloat = 0
    @ViewState private var inkOpacity = 1.0
    @ViewState private var showStart = false

    private var staticGreeting: Bool { reduceMotion || accessibilityReduceMotion }

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                HandwrittenGreeting(word: word)
                    .trim(from: 0, to: drawn)
                    .stroke(
                        LinearGradient(colors: [Color(red: 0.80, green: 0.97, blue: 0.89), notchMint],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: 2.7, lineCap: .round, lineJoin: .round)
                    )
                if word == .welcome {
                    HandwrittenGreeting(word: .welcome, isHeart: true)
                        .trim(from: 0, to: heart)
                        .stroke(Color(red: 1, green: 0.62, blue: 0.64),
                                style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: word == .hello ? 96 : 188, height: 47)
            .opacity(inkOpacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(word == .hello ? Text("Hello") : Text("Welcome"))

            Button(action: start) {
                Text("Start")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .frame(height: 28)
                    .background(notchMint, in: Capsule())
            }
            .buttonStyle(.plain)
            .opacity(showStart ? 1 : 0)
            .allowsHitTesting(showStart)
            .accessibilityHidden(!showStart)
            .accessibilityHint("Open PaperClip setup")
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.contentHeight)
        .task(id: staticGreeting) { await writeGreeting() }
    }

    private func writeGreeting() async {
        let pen = Animation.timingCurve(0.28, 0.54, 0.49, 0.96, duration: 1)
        do {
            while !Task.isCancelled {
                word = .hello
                heart = 0
                inkOpacity = 1
                drawn = staticGreeting ? 1 : 0
                if !staticGreeting {
                    // Commit the empty stroke before starting the next pen pass.
                    try await Task.sleep(for: .milliseconds(35))
                    withAnimation(pen) { drawn = 1 }
                }
                try await Task.sleep(for: .milliseconds(1350))
                try await fadeInk()
                word = .welcome
                drawn = staticGreeting ? 1 : 0
                inkOpacity = 1
                if !staticGreeting {
                    try await Task.sleep(for: .milliseconds(35))
                    withAnimation(.easeOut(duration: 1.24)) { drawn = 1 }
                    try await Task.sleep(for: .milliseconds(1160))
                }
                withAnimation(staticGreeting ? nil : .easeInOut(duration: 0.28)) { heart = 1 }
                withAnimation(staticGreeting ? nil : .easeOut(duration: 0.19)) { showStart = true }
                try await Task.sleep(for: .seconds(3))
                try await fadeInk()
            }
        } catch {
            // Leaving the welcome surface cancels the pending hold immediately.
        }
    }

    private func fadeInk() async throws {
        guard !staticGreeting else { return }
        withAnimation(.easeOut(duration: 0.18)) { inkOpacity = 0 }
        try await Task.sleep(for: .milliseconds(180))
    }
}

private struct HandwrittenGreeting: Shape {
    enum Word { case hello, welcome }

    let word: Word
    var isHeart = false

    func path(in rect: CGRect) -> Path {
        let ink: Path
        let bounds: CGRect
        switch word {
        case .hello:
            ink = hello
            bounds = CGRect(x: 14, y: 9, width: 290, height: 108)
        case .welcome:
            ink = isHeart ? heart : welcome
            bounds = CGRect(x: 5, y: 13, width: 361, height: 79)
        }

        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        return ink.applying(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: rect.midX - bounds.midX * scale, ty: rect.midY - bounds.midY * scale
        ))
    }

    private var hello: Path {
        Path { ink in
            ink.move(to: CGPoint(x: 15, y: 104))
            ink.addCurve(to: CGPoint(x: 81, y: 45), control1: CGPoint(x: 34, y: 119), control2: CGPoint(x: 64, y: 79))
            ink.addCurve(to: CGPoint(x: 85, y: 17), control1: CGPoint(x: 96, y: 16), control2: CGPoint(x: 93, y: 11))
            ink.addCurve(to: CGPoint(x: 50, y: 109), control1: CGPoint(x: 75, y: 24), control2: CGPoint(x: 62, y: 61))
            ink.addCurve(to: CGPoint(x: 86, y: 71), control1: CGPoint(x: 62, y: 84), control2: CGPoint(x: 75, y: 71))
            ink.addCurve(to: CGPoint(x: 93, y: 106), control1: CGPoint(x: 100, y: 72), control2: CGPoint(x: 80, y: 111))
            ink.addCurve(to: CGPoint(x: 145, y: 77), control1: CGPoint(x: 105, y: 103), control2: CGPoint(x: 129, y: 91))
            ink.addCurve(to: CGPoint(x: 132, y: 67), control1: CGPoint(x: 160, y: 64), control2: CGPoint(x: 144, y: 57))
            ink.addCurve(to: CGPoint(x: 131, y: 107), control1: CGPoint(x: 117, y: 78), control2: CGPoint(x: 110, y: 112))
            ink.addCurve(to: CGPoint(x: 193, y: 43), control1: CGPoint(x: 152, y: 101), control2: CGPoint(x: 180, y: 71))
            ink.addCurve(to: CGPoint(x: 192, y: 15), control1: CGPoint(x: 206, y: 21), control2: CGPoint(x: 203, y: 11))
            ink.addCurve(to: CGPoint(x: 158, y: 100), control1: CGPoint(x: 180, y: 21), control2: CGPoint(x: 156, y: 76))
            ink.addCurve(to: CGPoint(x: 228, y: 40), control1: CGPoint(x: 161, y: 125), control2: CGPoint(x: 211, y: 72))
            ink.addCurve(to: CGPoint(x: 225, y: 17), control1: CGPoint(x: 241, y: 16), control2: CGPoint(x: 234, y: 9))
            ink.addCurve(to: CGPoint(x: 193, y: 98), control1: CGPoint(x: 212, y: 26), control2: CGPoint(x: 190, y: 78))
            ink.addCurve(to: CGPoint(x: 237, y: 78), control1: CGPoint(x: 196, y: 121), control2: CGPoint(x: 224, y: 94))
            ink.addCurve(to: CGPoint(x: 257, y: 65), control1: CGPoint(x: 245, y: 68), control2: CGPoint(x: 252, y: 65))
            ink.addCurve(to: CGPoint(x: 231, y: 94), control1: CGPoint(x: 245, y: 62), control2: CGPoint(x: 233, y: 80))
            ink.addCurve(to: CGPoint(x: 252, y: 105), control1: CGPoint(x: 228, y: 109), control2: CGPoint(x: 241, y: 113))
            ink.addCurve(to: CGPoint(x: 263, y: 68), control1: CGPoint(x: 266, y: 94), control2: CGPoint(x: 273, y: 76))
            ink.addCurve(to: CGPoint(x: 258, y: 80), control1: CGPoint(x: 255, y: 60), control2: CGPoint(x: 253, y: 73))
            ink.addCurve(to: CGPoint(x: 303, y: 76), control1: CGPoint(x: 270, y: 94), control2: CGPoint(x: 292, y: 89))
        }
    }

    private var welcome: Path {
        Path { ink in
            // W
            ink.move(to: CGPoint(x: 8, y: 34))
            ink.addCurve(to: CGPoint(x: 39, y: 28), control1: CGPoint(x: 19, y: 15), control2: CGPoint(x: 42, y: 14))
            ink.addCurve(to: CGPoint(x: 26, y: 83), control1: CGPoint(x: 34, y: 50), control2: CGPoint(x: 16, y: 82))
            ink.addCurve(to: CGPoint(x: 55, y: 29), control1: CGPoint(x: 39, y: 86), control2: CGPoint(x: 47, y: 51))
            ink.addCurve(to: CGPoint(x: 53, y: 81), control1: CGPoint(x: 48, y: 55), control2: CGPoint(x: 43, y: 78))
            ink.addCurve(to: CGPoint(x: 89, y: 23), control1: CGPoint(x: 67, y: 83), control2: CGPoint(x: 88, y: 44))
            ink.addCurve(to: CGPoint(x: 82, y: 47), control1: CGPoint(x: 78, y: 23), control2: CGPoint(x: 73, y: 42))
            ink.addCurve(to: CGPoint(x: 106, y: 57), control1: CGPoint(x: 88, y: 51), control2: CGPoint(x: 99, y: 52))
            // el
            ink.addCurve(to: CGPoint(x: 91, y: 67), control1: CGPoint(x: 109, y: 65), control2: CGPoint(x: 99, y: 70))
            ink.addCurve(to: CGPoint(x: 109, y: 57), control1: CGPoint(x: 88, y: 61), control2: CGPoint(x: 104, y: 47))
            ink.addCurve(to: CGPoint(x: 105, y: 82), control1: CGPoint(x: 87, y: 56), control2: CGPoint(x: 76, y: 86))
            ink.addCurve(to: CGPoint(x: 143, y: 35), control1: CGPoint(x: 122, y: 79), control2: CGPoint(x: 134, y: 51))
            ink.addCurve(to: CGPoint(x: 142, y: 21), control1: CGPoint(x: 152, y: 15), control2: CGPoint(x: 149, y: 16))
            ink.addCurve(to: CGPoint(x: 123, y: 78), control1: CGPoint(x: 129, y: 31), control2: CGPoint(x: 115, y: 80))
            // co
            ink.addCurve(to: CGPoint(x: 165, y: 60), control1: CGPoint(x: 136, y: 82), control2: CGPoint(x: 165, y: 49))
            ink.addCurve(to: CGPoint(x: 165, y: 82), control1: CGPoint(x: 153, y: 45), control2: CGPoint(x: 136, y: 85))
            ink.addCurve(to: CGPoint(x: 188, y: 61), control1: CGPoint(x: 173, y: 81), control2: CGPoint(x: 180, y: 66))
            ink.addCurve(to: CGPoint(x: 186, y: 83), control1: CGPoint(x: 175, y: 66), control2: CGPoint(x: 174, y: 82))
            ink.addCurve(to: CGPoint(x: 198, y: 56), control1: CGPoint(x: 196, y: 84), control2: CGPoint(x: 208, y: 62))
            ink.addCurve(to: CGPoint(x: 205, y: 69), control1: CGPoint(x: 189, y: 54), control2: CGPoint(x: 195, y: 68))
            // me
            ink.addCurve(to: CGPoint(x: 223, y: 55), control1: CGPoint(x: 218, y: 69), control2: CGPoint(x: 214, y: 56))
            ink.addCurve(to: CGPoint(x: 215, y: 83), control1: CGPoint(x: 225, y: 59), control2: CGPoint(x: 219, y: 74))
            ink.addCurve(to: CGPoint(x: 241, y: 55), control1: CGPoint(x: 228, y: 66), control2: CGPoint(x: 235, y: 54))
            ink.addCurve(to: CGPoint(x: 234, y: 81), control1: CGPoint(x: 246, y: 55), control2: CGPoint(x: 239, y: 73))
            ink.addCurve(to: CGPoint(x: 261, y: 56), control1: CGPoint(x: 245, y: 68), control2: CGPoint(x: 256, y: 55))
            ink.addCurve(to: CGPoint(x: 262, y: 81), control1: CGPoint(x: 269, y: 56), control2: CGPoint(x: 246, y: 85))
            ink.addCurve(to: CGPoint(x: 300, y: 58), control1: CGPoint(x: 277, y: 77), control2: CGPoint(x: 296, y: 67))
            ink.addCurve(to: CGPoint(x: 278, y: 77), control1: CGPoint(x: 304, y: 46), control2: CGPoint(x: 279, y: 60))
            ink.addCurve(to: CGPoint(x: 324, y: 70), control1: CGPoint(x: 276, y: 94), control2: CGPoint(x: 309, y: 81))
        }
    }

    private var heart: Path {
        Path { ink in
            ink.move(to: CGPoint(x: 344, y: 59))
            ink.addCurve(to: CGPoint(x: 328, y: 40), control1: CGPoint(x: 336, y: 53), control2: CGPoint(x: 328, y: 48))
            ink.addCurve(to: CGPoint(x: 344, y: 36), control1: CGPoint(x: 328, y: 31), control2: CGPoint(x: 338, y: 29))
            ink.addCurve(to: CGPoint(x: 363, y: 35), control1: CGPoint(x: 351, y: 27), control2: CGPoint(x: 362, y: 28))
            ink.addCurve(to: CGPoint(x: 344, y: 59), control1: CGPoint(x: 367, y: 43), control2: CGPoint(x: 353, y: 53))
        }
    }
}
