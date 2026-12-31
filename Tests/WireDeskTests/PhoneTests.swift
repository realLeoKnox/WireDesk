import XCTest
@testable import WireDesk

final class PhoneTests: XCTestCase {
    func testMixedConnections() {
        let phones = Phone.parse("""
        List of devices attached
        TEST_USB device usb:1 model:Pixel_8_Pro
        192.0.2.10:40001 device model:Redmi_7
        adb-EXAMPLE._adb-tls-connect._tcp offline
        TEST_LOCKED unauthorized usb:2
        """)
        XCTAssertEqual(phones.map { $0.usb }, [true, false, false, true])
        XCTAssertEqual(phones.map { $0.online }, [true, true, false, false])
        XCTAssertEqual(phones.first?.name, "Pixel 8 Pro")
    }

    func testEmptyList() {
        XCTAssertTrue(Phone.parse("List of devices attached\n").isEmpty)
    }
}
