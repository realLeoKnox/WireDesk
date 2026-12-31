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

