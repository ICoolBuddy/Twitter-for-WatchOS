import SwiftUI

/// Perch's bird, drawn from the app icon's own geometry (a 1024 pt canvas) so it is sharp
/// at any size. Decorative: hidden from VoiceOver, the text next to it says what matters.
struct BirdView: View {
    enum Mood { case happy, asleep, puzzled }
    var mood: Mood = .happy
    var showsBranch = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lifted = false

    var body: some View {
        ZStack {
            if showsBranch {
                Poly(points: [(121, 688), (920, 783), (920, 835), (121, 740)]).fill(Color(red: 0.36, green: 0.25, blue: 0.16))
            }
            bird
                // A small breath, not a bounce; still when motion is reduced.
                .offset(y: lifted ? -2 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: lifted)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { if !reduceMotion { lifted = true } }
        .accessibilityHidden(true)
    }

    private var bird: some View {
        ZStack {
            Poly(points: [(461, 740), (480, 740), (480, 801), (461, 801)]).fill(Theme.amber)
            Poly(points: [(551, 740), (570, 740), (570, 801), (551, 801)]).fill(Theme.amber)
            Poly(points: [(210, 394), (330, 500), (330, 590), (210, 484)]).fill(.white)
            Oval(x: 250, y: 345, w: 500, h: 430).fill(.white)
            Poly(points: [(760, 360), (861, 395), (760, 430)]).fill(Theme.amber)
            Oval(x: 507, y: 245, w: 268, h: 268).fill(.white)
            Oval(x: 390, y: 500, w: 300, h: 240).fill(Color(red: 0.86, green: 0.92, blue: 0.98))
            eye
        }
        .rotationEffect(.degrees(mood == .puzzled ? -6 : 0), anchor: .bottom)
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
    }

    @ViewBuilder private var eye: some View {
        let ink = Color(red: 0.06, green: 0.08, blue: 0.12)
        if mood == .asleep {
            Lid().stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        } else {
            Oval(x: 658, y: 338, w: 44, h: 44).fill(ink)
            Oval(x: 682, y: 344, w: 13, h: 13).fill(.white)
        }
    }

    private struct Poly: Shape {
        let points: [(CGFloat, CGFloat)]
        func path(in r: CGRect) -> Path {
            let k = min(r.width, r.height) / 1024
            var p = Path()
            p.addLines(points.map { CGPoint(x: r.minX + $0.0 * k, y: r.minY + $0.1 * k) })
            p.closeSubpath()
            return p
        }
    }

    private struct Oval: Shape {
        let x, y, w, h: CGFloat
        func path(in r: CGRect) -> Path {
            let k = min(r.width, r.height) / 1024
            return Path(ellipseIn: CGRect(x: r.minX + x * k, y: r.minY + y * k, width: w * k, height: h * k))
        }
    }

    private struct Lid: Shape {
        func path(in r: CGRect) -> Path {
            let k = min(r.width, r.height) / 1024
            var p = Path()
            p.move(to: CGPoint(x: r.minX + 655 * k, y: r.minY + 358 * k))
            p.addQuadCurve(to: CGPoint(x: r.minX + 707 * k, y: r.minY + 358 * k),
                           control: CGPoint(x: r.minX + 681 * k, y: r.minY + 386 * k))
            return p
        }
    }
}

/// The bird on its sky, for places that sit on a plain background.
struct BirdBadge: View {
    var mood: BirdView.Mood = .happy
    var size: CGFloat = 132

    var body: some View {
        BirdView(mood: mood)
            .padding(size * 0.06)
            .frame(width: size, height: size)
            .background(Theme.skyGradient, in: Circle())
            .clipShape(Circle())
    }
}
