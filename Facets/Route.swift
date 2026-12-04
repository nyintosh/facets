import CoreLocation

/// Where a page is told the device is, as the Geolocation API gives it: heading in degrees clockwise from north and
/// speed in metres a second, nil when not known.
struct Position: Equatable {
    var latitude: Double
    var longitude: Double
    var accuracy: Double
    var heading: Double? = nil
    var speed: Double? = nil
}

/// A way from one place to another that every device moves along, as a phone's GPS reports a walk or a drive.
struct Route: Identifiable {
    enum Travel: String, CaseIterable, Identifiable {
        case driving = "Driving"
        case walking = "Walking"
        case cycling = "Cycling"

        var id: Self { self }
    }

    let id = UUID()
    /// The places the way starts and ends at, as the person named them.
    let from: String
    let to: String
    let travel: Travel
    let points: [CLLocationCoordinate2D]
    /// Metres along the way to each point.
    let distances: [Double]
    /// How fast the device goes, in metres a second.
    let speed: Double

    /// How near, in metres, the route says the device is, as a phone's GPS outdoors.
    static let accuracy = 10.0

    init(from: String, to: String, travel: Travel, points: [CLLocationCoordinate2D], speed: Double) {
        self.from = from
        self.to = to
        self.travel = travel
        self.points = points
        self.speed = speed
        var distances: [Double] = []
        for (index, point) in points.enumerated() {
            let previous = index == 0 ? point : points[index - 1]
            let step = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
                .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
            distances.append((distances.last ?? 0) + step)
        }
        self.distances = distances
    }

    /// Metres from the start to the end.
    var length: Double { distances.last ?? 0 }

    /// Seconds the whole way takes at the route's speed.
    var duration: Double { speed > 0 ? length / speed : 0 }

    /// Where the device is after `elapsed` seconds on the way, heading along it; at the end it stands still.
    func position(after elapsed: Double) -> Position {
        let travelled = min(max(elapsed, 0) * speed, length)
        guard let last = points.last else { return Position(latitude: 0, longitude: 0, accuracy: Self.accuracy) }
        // The stretch the device is on: the first that ends past where it is.
        guard let end = distances.firstIndex(where: { $0 > travelled }), end > 0 else {
            let heading = points.count > 1 ? Self.heading(from: points[points.count - 2], to: last) : nil
            return Position(latitude: last.latitude, longitude: last.longitude, accuracy: Self.accuracy, heading: heading, speed: points.count > 1 ? 0 : nil)
        }
        let start = points[end - 1]
        let share = (travelled - distances[end - 1]) / (distances[end] - distances[end - 1])
        return Position(
            latitude: start.latitude + (points[end].latitude - start.latitude) * share,
            longitude: start.longitude + (points[end].longitude - start.longitude) * share,
            accuracy: Self.accuracy,
            heading: Self.heading(from: start, to: points[end]),
            speed: speed
        )
    }

    /// The way already travelled after `elapsed` seconds: the points passed, then where the device is.
    func travelled(after elapsed: Double) -> [CLLocationCoordinate2D] {
        let travelled = min(max(elapsed, 0) * speed, length)
        let here = position(after: elapsed)
        return zip(points, distances).filter { $0.1 < travelled }.map(\.0) + [CLLocationCoordinate2D(latitude: here.latitude, longitude: here.longitude)]
    }

    /// The compass bearing from one point to another, in degrees clockwise from north.
    static func heading(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let startLatitude = start.latitude * .pi / 180
        let endLatitude = end.latitude * .pi / 180
        let longitudes = (end.longitude - start.longitude) * .pi / 180
        let y = sin(longitudes) * cos(endLatitude)
        let x = cos(startLatitude) * sin(endLatitude) - sin(startLatitude) * cos(endLatitude) * cos(longitudes)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }
}
