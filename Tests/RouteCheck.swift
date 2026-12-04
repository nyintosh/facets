import CoreLocation
import Foundation

// Checks a route's positions in Facets/Route.swift. Run tools/check-route.sh.
@main
struct RouteCheck {
    static func main() {
        // Due north for about 1 km, then due east for about 1 km, at 10 m/s.
        let points = [
            CLLocationCoordinate2D(latitude: 0, longitude: 0),
            CLLocationCoordinate2D(latitude: 0.009, longitude: 0),
            CLLocationCoordinate2D(latitude: 0.009, longitude: 0.009),
        ]
        let route = Route(from: "A", to: "B", travel: .driving, points: points, speed: 10)
        check(abs(route.length - 2_000) < 10, "the way is about 2 km (got \(route.length))")
        check(abs(route.duration - route.length / 10) < 0.001, "the way takes its length over its speed")

        let start = route.position(after: 0)
        check(start.latitude == 0 && start.longitude == 0, "it starts at the first point")
        check(start.heading == 0 && start.speed == 10, "it starts heading north at its speed")

        let half = route.position(after: route.distances[1] / 2 / 10)
        check(abs(half.latitude - 0.0045) < 0.000001 && half.longitude == 0, "halfway along the first stretch is halfway up it")

        let turn = route.position(after: route.distances[1] / 10 + 1)
        check(abs(turn.heading! - 90) < 0.01, "on the second stretch it heads east (got \(turn.heading!))")
        check(turn.latitude == 0.009 && turn.longitude > 0, "on the second stretch it moves east")

        let end = route.position(after: route.duration + 60)
        check(end.latitude == 0.009 && end.longitude == 0.009, "past the end it stays at the last point")
        check(end.speed == 0 && abs(end.heading! - 90) < 0.01, "at the end it stands still, facing the way it came")

        check(route.position(after: -5) == start, "before the start it is at the start")

        // A point repeated along the way doesn't stop it or divide by nothing.
        let repeated = Route(from: "A", to: "B", travel: .walking, points: [points[0], points[0], points[1]], speed: 1)
        let early = repeated.position(after: 1)
        check(early.latitude > 0 && early.latitude.isFinite, "a repeated point is passed over")

        // One point: the device stands there.
        let single = Route(from: "A", to: "A", travel: .walking, points: [points[1]], speed: 1)
        check(single.position(after: 10) == Position(latitude: 0.009, longitude: 0, accuracy: Route.accuracy), "a one-point route stands at its point")

        let passed = route.travelled(after: route.distances[1] / 10 + 1)
        check(passed.count == 3 && passed[0].latitude == 0 && passed[1].latitude == 0.009, "the travelled way holds the points passed")
        check(passed[2].latitude == turn.latitude && passed[2].longitude == turn.longitude, "the travelled way ends where the device is")
        check(route.travelled(after: 0).count == 1, "at the start nothing is travelled but the start")

        check(abs(Route.heading(from: points[1], to: points[0]) - 180) < 0.01, "south is 180°")
        check(abs(Route.heading(from: points[1], to: CLLocationCoordinate2D(latitude: 0.009, longitude: -0.009)) - 270) < 0.01, "west is 270°")

        print("Route: all checks passed.")
    }

    static func check(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAILED: \(message)")
            exit(1)
        }
    }
}
