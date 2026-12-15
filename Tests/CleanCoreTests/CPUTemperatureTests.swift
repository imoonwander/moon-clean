import XCTest
@testable import CleanCore

final class CPUTemperatureTests: XCTestCase {
    func testInvalidAndMissingNeverBecomeZeroTemperature() {
        XCTAssertNil(CPUTemperature.aggregate([], expected: 12))
        XCTAssertNil(CPUTemperature.aggregate([0, 1.5, 2.2, -.infinity, .nan, 150, -3], expected: 12))
        let reading = CPUTemperature.aggregate([40, 60, .nan, 0], expected: 12)!
        XCTAssertEqual(reading.celsius, 50)
        XCTAssertEqual(reading.sensorCount, 2)
        XCTAssertTrue(reading.partial)
    }
    func testWireFormatsAndUnknownTypes() {
        XCTAssertEqual(CPUTemperatureReader.decode(type: 0x666c7420, bytes: [0, 0, 32, 66]), 40)
        XCTAssertEqual(CPUTemperatureReader.decode(type: 0x73703738, bytes: [42, 128]), 42.5)
        XCTAssertEqual(CPUTemperatureReader.decode(type: 0x73703738, bytes: [255, 0]), -1)
        XCTAssertNil(CPUTemperatureReader.decode(type: 0x666c7420, bytes: [0, 0]))
        XCTAssertNil(CPUTemperatureReader.decode(type: 0, bytes: [42, 0]))
    }
    func testUnknownChipDoesNotGuessSensorMapping() {
        XCTAssertTrue(CPUTemperatureReader.sensorKeys(chip: "Apple M99").isEmpty)
        XCTAssertEqual(CPUTemperatureReader.sensorKeys(chip: "Apple M4 Pro").count, 12)
        XCTAssertFalse(CPUTemperatureReader.sensorKeys(chip: "Apple M4 Pro").contains("TB0T"))
    }
}
