import Combine
import Foundation

enum Tools {
    static func process(_ args: [String]) -> Process {
        let p = Process()
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        p.environment = env
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        return p
    }
    static func execute(_ args: [String], program: String = "adb") -> (Bool, String) {
        let p = process([program] + args)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                if p.isRunning { p.terminate() }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let output = String(decoding:data, as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            return (p.terminationStatus == 0, output)
        } catch { return (false, error.localizedDescription) }
    }

    static func diagnostics() -> String {
        let usb = execute(["-p","IOUSB","-l","-w","0"],program:"/usr/sbin/ioreg")
        let products = USBReport.products(usb.1)
        let list = execute(["devices","-l"])
        let version = execute(["version"])
        let system = !usb.0 ? "无法读取 USB 列表" : (products.isEmpty ? "未取得设备名称" : products.joined(separator:" · "))
        return ["1   macOS USB 产品名称", system, "", "2   ADB 连接", list.0 ? USBReport.summary(list.1) : list.1,
                "", "3   本机 ADB", version.1].joined(separator: "\n")
    }

    static func scan() -> ([Device], String) {
        let (ok, raw) = execute(["devices","-l"])
        guard ok else { return ([],raw.isEmpty ? "ADB 未响应，请检查连接" : raw) }
        let phones = Phone.parse(raw)
        var ids = [String:String]()
        for phone in phones where phone.online {
            let (success, serial) = execute(["-s",phone.id,"shell","getprop","ro.serialno"])
            if success { ids[phone.id] = serial }
        }
        return (Device.group(phones, identities:ids),"")
    }
}

@MainActor final class Console: ObservableObject {
    @Published var devices = [Device]()
    @Published var running: [String:Process] = [:]
    @Published var history = ["已就绪"]
    @Published var busy = false
    @Published var failure = ""
    @Published var selected: String?
    @Published var services = [Wireless.Service]()
    @Published var connecting = false
    @Published var feedback = ""
    @Published var lastScan: Date?
    @Published var names = [String:String]()
    static let shortcut = "pixel"
    var current: Device? { devices.first { $0.id == selected } }

    func note(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        history = Array((history + [String(t.prefix(1600))]).suffix(40))
    }
    func refresh() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await Task.detached { Tools.scan() }.value
            if failure != result.1 { note(result.1) }
            failure = result.1
            devices = result.0
            if selected == nil { selected = devices.first?.id }
            lastScan = Date()
            busy = false
        }
    }

    func discover() async {
        services = []
        let result = await Task.detached { Tools.execute(["mdns","services"]) }.value
        services = Wireless.entries(result.1)
        if !result.0 { feedback = result.1 }
    }

    func connect(_ endpoint: String, selection: Wireless.Service?) async -> Bool {
        guard !connecting, Wireless.valid(endpoint) else { return false }
        connecting = true
        feedback = ""
        defer { connecting = false }
        var target = endpoint
        if let selection {
            await discover()
            guard let current = selection.refreshed(in:services) else {
                feedback = "广播已消失或重复，请核对手机上的连接地址并重新选择。"
                return false
            }
            target = current.address
        }
        let address = target
        let result = await Task.detached { Tools.execute(["connect",address]) }.value
        if result.1.localizedCaseInsensitiveContains("connection refused") {
            await discover()
            feedback = "连接被拒绝。已重新查找，请核对手机无线调试主页上的地址和端口。若相同，请在该手机上重开无线调试。"
            note(feedback)
            return false
        }
        feedback = result.1.isEmpty ? "连接超时，请检查无线调试端口" : result.1
        note(feedback)
        refresh()
        return result.0 && (result.1.hasPrefix("connected to ") || result.1.hasPrefix("already connected to "))
    }

    func key(_ phone: Phone, _ code: String) {
        Task {
            let result = await Task.detached {
                Tools.execute(["-s",phone.id,"shell","input","keyevent",code])
            }.value
            note(result.0 ? phone.name + " · 已发送 " + code : result.1)
        }
    }
    func pixel(_ off: Bool, mirror: Bool) {
        guard let file = Bundle.main.url(forResource:"wiredesk",withExtension:"py") ?? Bundle.module.url(forResource: "wiredesk", withExtension: "py") else {
            note("未找到 Pixel 脚本资源")
            return
        }
        var args = ["python3","-u",file.path]
        if !off { args.append("--screen-on") }
        if mirror { args.append("--mirror") }
        start(Self.shortcut, args, "Pixel 快捷会话")
    }
    func mirror(_ device: Device, via phone: Phone, off: Bool, keyboard: Bool, mute: Bool, compact: Bool) {
        guard phone.online, device.routes.contains(phone) else { return }
        var args = ["scrcpy","-s",phone.id,"--stay-awake","--window-title="+phone.name]
        if off { args.append("--turn-screen-off") }
        if keyboard { args.append("-K") }
        if mute { args.append("--no-audio") }
        if compact { args += ["--max-size","1280"] }
        start(device.id,args,phone.name+" · "+phone.kind)
    }
    func start(_ id: String, _ args: [String], _ label: String) {
        guard running[id] == nil else { note("会话已经存在"); return }
        let p = Tools.process(args)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            let msg = String(decoding: data, as: UTF8.self)
            Task { @MainActor in self?.note(msg) }
        }
        p.terminationHandler = { [weak self] process in
            let code = process.terminationStatus
            Task { @MainActor in
                self?.running[id] = nil
                self?.names[id] = nil
                self?.note("会话结束 · \(code)")
            }
        }
        do {
            try p.run()
            names[id] = label
            running[id] = p
            note("正在启动投屏…")
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            note(error.localizedDescription)
        }
    }
    func stop(_ id: String) {
        if let p = running[id], p.isRunning { p.terminate() }
    }
}

