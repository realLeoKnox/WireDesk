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

final class RouteTests: XCTestCase {
    let usb = Phone(id:"TEST1",name:"Phone",status:"device",usb:true)
    let wifi = Phone(id:"host.local:4000",name:"Phone",status:"device",usb:false)
    func testUSBPriority() {
        let result = Device.group([wifi,usb],identities:[wifi.id:usb.id,usb.id:usb.id])
        XCTAssertEqual(result.count,1)
        XCTAssertEqual(result.first?.routes,[usb,wifi])
    }
    func testUnverifiedAndDifferentDevicesStaySeparate() {
        for identity in ["unknown","TEST2",""] {
            XCTAssertEqual(Device.group([usb,wifi],identities:[wifi.id:identity,usb.id:usb.id]).count,2)
        }
    }
    func testServices() {
        XCTAssertEqual(Wireless.services("""
        adb-a _adb._tcp 192.0.2.1:5555
        adb-a _adb-tls-pairing._tcp 192.0.2.1:3333
        adb-a _adb-tls-connect._tcp 192.0.2.1:4000
        """), ["192.0.2.1:4000"])
        XCTAssertTrue(Wireless.valid("Android_TEST.local:1234"))
        for bad in ["127.0.0.1:0","host:foo","192.0.2.2:65536","999.0.0.1:1000","-x"] {
            XCTAssertFalse(Wireless.valid(bad))
        }
    }
}

final class DiscoveryTests: XCTestCase {
    func testServiceChange() {
        let old = Wireless.Service(instance:"adb-TEST123-abc",address:"192.0.2.1:4111")
        let fresh = Wireless.entries("adb-TEST123-abc _adb-tls-connect._tcp. 192.0.2.1:4222")
        XCTAssertEqual(old.hint,"TEST123")
        XCTAssertEqual(old.refreshed(in:fresh)?.address,"192.0.2.1:4222")
        XCTAssertNil(old.refreshed(in:fresh+[old]))
        XCTAssertNil(old.refreshed(in:[Wireless.Service(instance:"other",address:old.address)]))
    }
    func testUSB() {
        let raw = "FAKE1234 device usb:1 product:lineage_onclite model:Redmi_7 device:onclite transport_id:7"
        XCTAssertTrue(USBReport.summary(raw).contains("Redmi 7 · USB"))
        XCTAssertFalse(USBReport.summary(raw).contains("FAKE1234"))
        XCTAssertEqual(USBReport.products("  | \"USB Product Name\" = \"Redmi 7\"\n\"USB Serial Number\" = \"secret\""),["Redmi 7"])
        let phones = Phone.parse("ABC123 authorizing\nXYZ123 no permissions\nTEST9 recovery")
        XCTAssertEqual(phones.count,3)
        XCTAssertFalse(phones.contains { $0.online })
    }
}
