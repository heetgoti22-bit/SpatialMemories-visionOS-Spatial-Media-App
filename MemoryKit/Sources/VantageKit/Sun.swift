import Foundation

/// Where the sun stood, from NOAA's solar equations. Good to a fraction of a degree this century.
public enum Sun {
    /// Heading and pitch in the same terms as a photo's. Refraction near the horizon is ignored.
    public static func pose(at date: Date, latitude: Double, longitude: Double) -> ViewPose {
        let days = date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545
        let century = days / 36_525
        let meanLongitude = (280.46646 + century * (36_000.76983 + century * 0.0003032)).radians
        let anomaly = (357.52911 + century * (35_999.05029 - 0.0001537 * century)).radians
        let centre = sin(anomaly) * (1.914602 - century * 0.004817) + sin(2 * anomaly) * 0.019993 + sin(3 * anomaly) * 0.000289
        let node = (125.04 - 1_934.136 * century).radians
        let apparent = meanLongitude + (centre - 0.00569 - 0.00478 * sin(node)).radians
        let tilt = (23.4392911 - 0.0130042 * century + 0.00256 * cos(node)).radians
        let declination = asin(sin(tilt) * sin(apparent))
        let ascension = atan2(cos(tilt) * sin(apparent), cos(apparent))
        let sidereal = (280.46061837 + 360.98564736629 * days + longitude).radians
        let hour = Angle.wrapped(sidereal - ascension)
        let phi = latitude.radians
        let height = asin(sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(hour))
        let heading = atan2(-sin(hour) * cos(declination),
                            sin(declination) * cos(phi) - cos(declination) * sin(phi) * cos(hour))
        return ViewPose(heading: heading, pitch: height)
    }
}
