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
                Art { p in
                    p.move(to: (110, 776))
                    p.curve((330, 752), (640, 800), (900, 752))
                    p.curve((936, 748), (940, 800), (904, 806))
                    p.curve((640, 850), (330, 808), (114, 830))
                    p.curve((76, 830), (74, 780), (110, 776))
                }
                .fill(LinearGradient(colors: [Color(red: 0.54, green: 0.35, blue: 0.21), Color(red: 0.37, green: 0.23, blue: 0.13)],
                                     startPoint: .top, endPoint: .bottom))
                Art { p in
                    p.move(to: (838, 764))
                    p.curve((830, 692), (870, 642), (940, 630))
                    p.curve((948, 702), (910, 754), (838, 764))
                }
                .fill(Color(red: 0.34, green: 0.78, blue: 0.52))
            }
            bird
                // A small breath, not a bounce; still when motion is reduced.
                .offset(y: lifted ? -2 : 0)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: lifted)
            if showsBranch {
                Art { p in
                    p.move(to: (470, 776)); p.line((470, 806))
                    p.move(to: (596, 776)); p.line((596, 808))
                }
                .stroke(Color(red: 0.95, green: 0.60, blue: 0.05), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { lifted = !reduceMotion }
        .onChange(of: reduceMotion) { _, reduced in lifted = !reduced }
        .accessibilityHidden(true)
    }

    /// The same curves as docs/design/icon.svg.
    private var bird: some View {
        ZStack {
            Art { p in
                p.move(to: (786, 330))
                p.curve((840, 338), (884, 356), (902, 378))
                p.curve((908, 386), (906, 394), (896, 398))
                p.curve((866, 412), (826, 420), (780, 420))
            }
            .fill(Theme.beak)
            Art { p in
                p.move(to: (148, 452))
                p.curve((142, 436), (156, 424), (172, 430))
                p.curve((236, 452), (300, 440), (352, 402))
                p.curve((408, 360), (436, 330), (462, 290))
                p.curve((496, 232), (556, 196), (626, 196))
                p.curve((730, 196), (808, 276), (808, 376))
                p.curve((808, 420), (820, 462), (820, 520))
                p.curve((820, 678), (700, 790), (536, 790))
                p.curve((372, 790), (262, 706), (218, 584))
                p.curve((200, 534), (168, 506), (148, 452))
            }
            .fill(LinearGradient(stops: [.init(color: .white, location: 0.65),
                                         .init(color: Color(red: 0.86, green: 0.92, blue: 0.98), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            Art { p in
                p.move(to: (300, 520))
                p.curve((380, 470), (500, 470), (570, 520))
                p.curve((590, 534), (590, 556), (576, 574))
                p.curve((528, 640), (428, 668), (350, 626))
                p.curve((316, 606), (296, 566), (290, 538))
                p.curve((288, 530), (292, 524), (300, 520))
            }
            .fill(Color(red: 0.73, green: 0.86, blue: 0.97))
            eye
        }
        .rotationEffect(.degrees(mood == .puzzled ? -6 : 0), anchor: .bottom)
        .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
    }

    @ViewBuilder private var eye: some View {
        let ink = Color(red: 0.06, green: 0.09, blue: 0.16)
        if mood == .asleep {
            Art { p in
                p.move(to: (650, 342))
                p.curve((666, 372), (698, 372), (714, 342))
            }
            .stroke(ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
        } else {
            Art { p in p.circle((682, 344), radius: 31) }.fill(ink)
            Art { p in p.circle((693, 333), radius: 10) }.fill(.white)
        }
    }

    /// A shape written in the icon's 1024-point coordinates.
    private struct Art: Shape {
        struct Pen {
            let k: CGFloat, origin: CGPoint
            var path = Path()
            private func pt(_ p: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: origin.x + p.0 * k, y: origin.y + p.1 * k) }
            mutating func move(to p: (CGFloat, CGFloat)) { path.move(to: pt(p)) }
            mutating func line(_ p: (CGFloat, CGFloat)) { path.addLine(to: pt(p)) }
            mutating func curve(_ c1: (CGFloat, CGFloat), _ c2: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat)) {
                path.addCurve(to: pt(end), control1: pt(c1), control2: pt(c2))
            }
            mutating func circle(_ c: (CGFloat, CGFloat), radius: CGFloat) {
                let o = pt((c.0 - radius, c.1 - radius))
                path.addEllipse(in: CGRect(x: o.x, y: o.y, width: radius * 2 * k, height: radius * 2 * k))
            }
        }

        let draw: @Sendable (inout Pen) -> Void
        init(_ draw: @escaping @Sendable (inout Pen) -> Void) { self.draw = draw }

        func path(in r: CGRect) -> Path {
            var pen = Pen(k: min(r.width, r.height) / 1024, origin: CGPoint(x: r.minX, y: r.minY))
            draw(&pen)
            return pen.path
        }
    }
}

/// The bird sitting on the edge of what is below it: the frame ends at its feet, so a
/// view placed directly underneath is what it stands on.
struct PerchedBird: View {
    var mood: BirdView.Mood = .happy
    var size: CGFloat = 120
    static let heightRatio: CGFloat = 0.62

    /// The bird's body spans y 196–790 of the drawing's 1024.
    var body: some View {
        BirdView(mood: mood, showsBranch: false)
            .frame(width: size, height: size)
            .offset(y: size * (1024 - 788) / 1024)
            .frame(width: size, height: size * Self.heightRatio, alignment: .bottom)
    }
}
