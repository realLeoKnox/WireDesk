import Foundation

struct Phone: Identifiable, Hashable {
    let id: String
    let name: String
    let status: String
    let usb: Bool
    var online: Bool { status == "device" }
    var kind: String { usb ? "USB" : "网络" }
    static func parse(_ output: String) -> [Phone] {
        output.split(separator: "\n").compactMap { line -> Phone? in
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count > 1, ["device", "offline", "unauthorized"].contains(parts[1]) else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) }
            let usb = parts.contains { $0.hasPrefix("usb:") } || (!parts[0].contains(":") && !parts[0].contains("._adb"))
            return Phone(id: parts[0], name: model?.replacingOccurrences(of: "_", with: " ") ?? parts[0], status: parts[1], usb: usb)
        }
    }
}


struct Device: Identifiable, Hashable {
    let id: String
    let routes: [Phone]
    var primary: Phone { routes[0] }
    var name: String { primary.name }
    var online: Bool { primary.online }

    static func group(_ phones: [Phone], identities: [String:String]) -> [Device] {
        let groups = Dictionary(grouping: phones) { phone -> String in
            guard phone.online, let serial = identities[phone.id],
                  serial.range(of: #"^[A-Za-z0-9_-]{5,64}$"#, options: .regularExpression) != nil,
                  !["unknown","null","00000000"].contains(serial.lowercased()),
                  !phone.usb || serial == phone.id else { return "route:" + phone.id }
            return "serial:" + serial
        }
        return groups.map { key, value in
            let sorted = value.sorted { a,b in a.usb != b.usb ? a.usb : a.id < b.id }
            return Device(id:key, routes:sorted)
        }.sorted { $0.name == $1.name ? $0.id < $1.id : $0.name < $1.name }
    }
}

enum Wireless {
    static func valid(_ endpoint: String) -> Bool {
        let parts = endpoint.split(separator:":", omittingEmptySubsequences:false)
        guard parts.count == 2, let port = UInt16(parts[1]), port > 0 else { return false }
        let host = String(parts[0])
        if host.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*\.local$"#, options:.regularExpression) != nil {
            return true
        }
        let octets = host.split(separator:".", omittingEmptySubsequences:false)
        return octets.count == 4 && octets.allSatisfy { UInt8($0) != nil }
    }
    static func services(_ raw: String) -> [String] {
        let addresses = raw.split(separator:"\n").compactMap { line -> String? in
            let cols = line.split(whereSeparator: { $0.isWhitespace })
            guard cols.count == 3, cols[1] == "_adb-tls-connect._tcp",
                  valid(String(cols[2])) else { return nil }
            return String(cols[2])
        }
        return Array(Set(addresses)).sorted()
    }
}
