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
    static func devices() -> ([Phone], String) {
        let p = process(["adb","devices","-l"])
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            if p.terminationStatus != 0 { return ([],text) }
            return (Phone.parse(text), "")
        } catch { return ([],error.localizedDescription) }
    }
}

@MainActor final class Console: ObservableObject {
    @Published var devices: [Phone] = []
    @Published var running: [String:Process] = [:]
    @Published var history = ["已就绪"]
    @Published var busy = false
    func note(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        history = Array((history + [t]).suffix(20))
    }
    func refresh() {
        guard !busy else { return }
        busy = true
        Task {
            let result = await Task.detached { Tools.devices() }.value
            devices = result.0
            busy = false
            note(result.1.isEmpty ? "检测到 \(devices.count) 条 ADB 连接" : result.1)
        }
    }
    func pixel(_ off: Bool, mirror: Bool) {
        guard let file = Bundle.module.url(forResource: "wiredesk", withExtension: "py") else {
            note("未找到 Pixel 脚本资源")
            return
        }
        var args = ["python3","-u",file.path]
        if !off { args.append("--screen-on") }
        if mirror { args.append("--mirror") }
        start("pixel", args)
    }
    func mirror(_ phone: Phone, off: Bool) {
        var args = ["scrcpy","-s",phone.id,"-K","--stay-awake","--window-title="+phone.name]
        if off { args.append("--turn-screen-off") }
        start(phone.id,args)
    }
    func start(_ id: String, _ args: [String]) {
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
                self?.note("会话结束 · \(code)")
            }
        }
        do {
            try p.run()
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

