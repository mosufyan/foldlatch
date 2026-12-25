import MapKit
import XCTest
import ImageIO
@testable import Foldlatch

final class PlaceTests: XCTestCase {
    func testReadsSouthAndWestAsNegative() {
        let p: [CFString: Any] = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 33.92, kCGImagePropertyGPSLatitudeRef: "S", kCGImagePropertyGPSLongitude: 70.65, kCGImagePropertyGPSLongitudeRef: "W"] as [CFString: Any]]
        XCTAssertEqual(MediaTools.place(p), [-33.92, -70.65])
    }
    func testIgnoresMissingAndNullIsland() {
        XCTAssertNil(MediaTools.place(nil))
        XCTAssertNil(MediaTools.place([kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 0.0, kCGImagePropertyGPSLongitude: 0.0] as [CFString: Any]]))
        XCTAssertNil(MediaTools.place([kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 120.0, kCGImagePropertyGPSLongitude: 10.0] as [CFString: Any]]))
    }
    func testLandShipsWithTheApp() {
        XCTAssertGreaterThan(WorldLand.rings.count, 100, "the map is drawn from land carried inside the app")
        XCTAssertTrue(WorldLand.rings.allSatisfy { $0.allSatisfy { abs($0.x) <= 180 && abs($0.y) <= 90 } })
    }
    func testMapCollectionHoldsOnlyPlacedPhotos() {
        var a = VaultItem(kind: .photo, filename: "a.jpg", type: "public.jpeg", byteCount: 1, createdAt: .now, blobID: UUID(), digest: Data())
        XCTAssertFalse(Place.map.holds(a)); a.place = [38.7, -9.1]; XCTAssertTrue(Place.map.holds(a))
    }
}

/// Where the detailed map opens: on the photos near the middle one, never wider than a continent, and never a broken region.
final class MapHomeTests: XCTestCase {
    func testOpensOnTheMiddlePhotoNotTheWholeWorld() {
        let lisbon = [38.72, -9.14], paris = [48.86, 2.35], tokyo = [35.68, 139.69], newYork = [40.71, -74.0], capeTown = [-33.92, 18.42]
        let r = DetailedMapView.home([lisbon, paris, paris, tokyo, newYork, capeTown, lisbon])
        XCTAssertLessThanOrEqual(r.span.longitudeDelta, 55); XCTAssertLessThanOrEqual(r.span.latitudeDelta, 45)
        XCTAssertEqual(r.center.longitude, -9.14, accuracy: 12, "centred in western Europe, where most photos are")
    }
    func testOnePhotoAndPolesStayValid() {
        let one = DetailedMapView.home([[51.5, -0.12]])
        XCTAssertEqual(one.center.latitude, 51.5, accuracy: 0.001); XCTAssertGreaterThan(one.span.latitudeDelta, 0); XCTAssertGreaterThan(one.span.longitudeDelta, 0)
        for p in [[89.9, 179.9], [-89.9, -179.9]] { let r = DetailedMapView.home([p]); XCTAssertTrue(CLLocationCoordinate2DIsValid(r.center)); XCTAssertGreaterThan(r.span.latitudeDelta, 0) }
    }
}
