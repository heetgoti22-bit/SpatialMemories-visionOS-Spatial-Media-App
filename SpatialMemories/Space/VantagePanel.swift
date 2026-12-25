import SwiftUI
import VantageKit

/// The controls while standing in a place: which photos are where, when they were taken, and turning.
struct VantagePanel: View {
    let vantage: VantageStage

    var body: some View {
        HStack(spacing: 24) {
            PhotoCompass(vantage: vantage).frame(width: 116, height: 116)
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline)
                Text(status).font(.callout).foregroundStyle(.secondary).contentTransition(.opacity)
                HStack(spacing: 12) {
                    Button(vantage.isReplaying ? "Stop" : "Replay the moment",
                           systemImage: vantage.isReplaying ? "stop.fill" : "play.fill") { vantage.toggleReplay() }
                        .labelStyle(.iconOnly)
                    Slider(value: Binding { Double(vantage.shownCount) } set: { vantage.setShownCount(Int($0.rounded())) },
                           in: 1...Double(max(vantage.poses.count, 2)), step: 1)
                        .frame(width: 210)
                        .accessibilityLabel("Photos shown, in the order they were taken")
                    Text("\(vantage.shownCount)/\(vantage.poses.count)").monospacedDigit().font(.callout)
                }
                .disabled(vantage.phase != .standing)
            }
            VStack(spacing: 10) {
                HStack {
                    Button("Turn left", systemImage: "arrow.turn.up.left") { vantage.turn(by: -30) }
                    Button("Turn right", systemImage: "arrow.turn.up.right") { vantage.turn(by: 30) }
                }
                HStack {
                    if vantage.spots.count > 1 {
                        Button("Next spot", systemImage: "shoeprints.fill") {
                            vantage.show((vantage.spotIndex + 1) % vantage.spots.count)
                        }
                    }
                    Toggle("Compass", systemImage: "safari", isOn: Binding { vantage.showsCompass } set: { vantage.showsCompass = $0 })
                        .toggleStyle(.button)
                }
            }
            .labelStyle(.iconOnly)
            .disabled(vantage.phase != .standing)
        }
        .animation(.default, value: vantage.phase)
    }

    private var title: String {
        guard let shot = vantage.currentShot else { return "Going back" }
        let time = shot.date.formatted(date: .omitted, time: .shortened)
        let place = vantage.spots.count > 1 ? "Spot \(vantage.spotIndex + 1) of \(vantage.spots.count) · " : ""
        return "\(place)\(time)"
    }

    private var status: String {
        switch vantage.phase {
        case .closed: ""
        case .gathering: "Hanging each photo where you were facing"
        case .aligning: "Lining the photos up with each other"
        case .standing:
            if let index = vantage.selection, let pose = vantage.poses[index] {
                "Photo \(index + 1), looking \(pose.compassName)"
            } else {
                "\(vantage.matchedCount) of \(vantage.poses.count) photos lined up"
            }
        }
    }
}

/// Every photo as a slice of the horizon, seen from above. Straight ahead is at the top.
private struct PhotoCompass: View {
    let vantage: VantageStage

    var body: some View {
        let ahead = vantage.ahead
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2), radius = min(size.width, size.height) / 2
            func point(_ heading: Double, _ distance: CGFloat) -> CGPoint {
                let angle = heading - ahead
                return CGPoint(x: centre.x + sin(angle) * distance, y: centre.y - cos(angle) * distance)
            }
            let circle = Path(ellipseIn: CGRect(x: centre.x - radius + 1, y: centre.y - radius + 1, width: radius * 2 - 2, height: radius * 2 - 2))
            context.stroke(circle, with: .color(.white.opacity(0.35)), lineWidth: 1)
            for (index, pose) in vantage.poses.enumerated() {
                guard let pose, index < vantage.shownCount, let shot = vantage.spot?.shots[index] else { continue }
                let half = shot.tag.fieldOfView.horizontal / 2
                var slice = Path()
                slice.move(to: centre)
                for step in 0...12 { slice.addLine(to: point(pose.heading - half + half * Double(step) / 6, radius * 0.74)) }
                slice.closeSubpath()
                let isCurrent = vantage.selection == index
                context.fill(slice, with: .color(isCurrent ? .orange.opacity(0.9) : .white.opacity(0.17)))
                context.stroke(slice, with: .color(.white.opacity(0.3)), lineWidth: 0.5)
            }
            for (name, heading) in [("N", 0.0), ("E", .pi / 2), ("S", .pi), ("W", -.pi / 2)] {
                context.draw(Text(name).font(.system(size: 11, weight: .bold)).foregroundStyle(name == "N" ? .orange : .white),
                             at: point(heading, radius * 0.87))
            }
            if let sun = vantage.sun, sun.pitch > -2.0.radians {
                context.draw(Text(Image(systemName: "sun.max.fill")).font(.system(size: 13)).foregroundStyle(.yellow),
                             at: point(sun.heading, radius * 0.56))
            }
            let me = CGRect(x: centre.x - 4, y: centre.y - 4, width: 8, height: 8)
            context.fill(Path(ellipseIn: me), with: .color(.white))
        }
        .accessibilityElement()
        .accessibilityLabel("Map of the photos around you, \(vantage.shownCount) shown")
    }
}
