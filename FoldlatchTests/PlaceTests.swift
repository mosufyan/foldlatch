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
