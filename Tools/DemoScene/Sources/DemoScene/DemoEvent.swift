import Foundation
import simd
import VantageKit

/// An invented evening at a lake: photos from two places on the shore, tagged like photos from a phone.
struct DemoEvent {
    let renderer: Renderer
    var width = 2048

    func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        let latitude = 39.0968, longitude = -120.0324
        let first = ISO8601DateFormatter().date(from: "2026-06-20T19:22:00-07:00")!
        var random = Random(state: 7)
        let noise = SensorNoise()

        // Heading from the sun, pitch, lens, portrait. The order is the order they are "taken" in.
        let evening: [(Double, Double, Double, Bool)] = [
            (0, 4, 24, false), (-34, 5, 24, false), (31, 3, 24, false), (12, -14, 24, false), (62, 4, 24, false),
            (88, 6, 24, true), (112, 5, 24, false), (146, 8, 24, false), (-66, 6, 24, false), (-98, 9, 24, true),
            (-125, 8, 24, false), (178, 7, 24, false), (4, 25, 24, false), (-50, -13, 24, false), (80, -12, 24, false),
            (-160, 8, 24, true),
        ]
        let dusk: [(Double, Double, Double, Bool)] = [
            (6, 5, 24, false), (-30, 6, 24, false), (42, 4, 24, false), (76, 5, 24, false), (-62, 7, 24, true),
            (-92, 7, 24, false), (108, 6, 24, false), (10, 27, 24, false), (0, -14, 24, false), (140, 6, 24, false), (176, 6, 24, false), (-128, 7, 24, false),
        ]
        // The second place is the end of the jetty, which runs from the shore towards the first photo's sun.
        let sun = Sun.pose(at: first, latitude: latitude, longitude: longitude).heading
        let towards = SIMD2(sin(sun), -cos(sun)), aside = SIMD2(-towards.y, towards.x)
        let places = [(shots: evening, start: first, centre: SIMD2<Double>(0, 0)),
                      (shots: dusk, start: first.addingTimeInterval(52 * 60), centre: towards * 54.5 + aside * 9)]
        var number = 1
        for place in places {
            let sunset = Sun.pose(at: place.start, latitude: latitude, longitude: longitude)
            let scene = SceneSettings(seed: 2, sun: ViewPose(heading: sun, pitch: max(sunset.pitch, 1.5.radians)))
            let bias = random.normal(noise.headingBias).radians
            for (index, shot) in place.shots.enumerated() {
                let truth = ViewPose(heading: Angle.wrapped(scene.sun.heading + shot.0.radians), pitch: shot.1.radians, roll: random.normal(1.5).radians)
                let size = shot.3 ? (w: width * 3 / 4, h: width) : (w: width, h: width * 3 / 4)
                let view = FieldOfView(focalLength35mm: shot.2, width: Double(size.w), height: Double(size.h))!
                let position = place.centre + [random.normal(0.3), random.normal(0.3)]
                let image = try renderer.render(scene, centre: place.centre, position: position, pose: truth, view: view,
                                                width: size.w, height: size.h, exposure: Float(exp2(random.normal(0.15))))
                let photo = Photo(image: image, truth: truth, reading: noise.reading(of: truth, bias: bias, using: &random),
                                  focalLength35mm: shot.2, date: place.start.addingTimeInterval(Double(index) * 21),
                                  latitude: latitude - position.y / 111_195, longitude: longitude + position.x / 111_195 / cos(latitude.radians))
                try photo.write(to: folder.appending(path: String(format: "lake-%02d.heic", number)), timeZone: zone)
                number += 1
            }
        }
        print("Wrote \(number - 1) photos to \(folder.path)")
    }
}
