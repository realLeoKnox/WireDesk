import Foundation

struct Phone: Identifiable, Hashable {
    let id: String
    let name: String
    let status: String
    let usb: Bool
    var online: Bool { status == "device" }
    var kind: String { usb ? "USB" : "网络" }
    var guidance: String {
        switch status {
        case "unauthorized", "authorizing": return "请解锁手机并确认 USB 调试授权。"
        case "offline": return "设备离线，请检查数据线或重新连接无线调试。"
        case "no permissions": return "ADB 无权访问此 USB 设备，请检查系统的配件访问权限。"
        default: return "ADB 状态为 " + status + "。请确认手机已正常启动。"
        }
    }
    static func parse(_ output: String) -> [Phone] {
        output.split(separator: "\n").compactMap { line -> Phone? in
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard parts.count > 1 else { return nil }
            let status = parts.count >= 3 && parts[1] == "no" && parts[2] == "permissions" ? "no permissions" : parts[1]
            guard ["device","offline","unauthorized","authorizing","connecting","recovery","sideload","bootloader","rescue","no permissions"].contains(status) else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)) }
            let usb = parts.contains { $0.hasPrefix("usb:") } || (!parts[0].contains(":") && !parts[0].contains("._adb"))
            return Phone(id: parts[0], name: model?.replacingOccurrences(of: "_", with: " ") ?? parts[0], status: status, usb: usb)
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
    struct Service: Identifiable, Hashable {
        let instance: String
        let address: String
        var id: String { instance + "|" + address }
        var hint: String? {
            guard instance.hasPrefix("adb-"), let end = instance.dropFirst(4).lastIndex(of:"-") else { return nil }
            let value = String(instance[instance.index(instance.startIndex,offsetBy:4)..<end])
            return value.count >= 5 ? value : nil
        }
        func label(_ devices: [Device]) -> String {
            guard let hint else { return instance }
            let name = devices.first { $0.id == "serial:" + hint }?.name ?? "Android"
            return name + " · 尾号 " + hint.suffix(4)
        }
        func refreshed(in list: [Service]) -> Service? {
            let matches = list.filter { $0.instance == instance }
            return matches.count == 1 ? matches[0] : nil
        }
    }
    static func entries(_ raw: String) -> [Service] {
        let rows = raw.split(separator:"\n").compactMap { line -> Service? in
            let cols = line.split(whereSeparator: { $0.isWhitespace })
            guard cols.count >= 3, ["_adb-tls-connect._tcp","_adb-tls-connect._tcp."].contains(String(cols[1])),
                  valid(String(cols[2])) else { return nil }
            return Service(instance:String(cols[0]), address:String(cols[2]))
        }
        return Array(Set(rows)).sorted { $0.id < $1.id }
    }
    static func services(_ raw: String) -> [String] {
        Array(Set(entries(raw).map(\.address))).sorted()
    }
}

enum USBReport {
    static func products(_ raw: String) -> [String] {
        raw.components(separatedBy:"\n").compactMap { line in
            guard let key = line.range(of:"\"USB Product Name\" = \"") else { return nil }
            return String(line[key.upperBound...].prefix(while: { $0 != "\"" }))
        }
    }
    static func summary(_ raw: String) -> String {
        let rows = Phone.parse(raw)
        if rows.isEmpty { return "ADB 没有列出可识别的设备" }
        return rows.map { p in
            let name = p.id == p.name ? "设备" : p.name
            return "\(name) · \(p.kind) · 尾号 \(p.id.suffix(4)) · \(p.status)"
        }.joined(separator:"\n")
    }
}
