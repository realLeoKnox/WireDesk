import SwiftUI
import AppKit
import Combine

@main @MainActor struct WireDesk: App {
    var body: some Scene {
        Window("WireDesk", id:"main") { Dashboard() }
            .defaultSize(width:920,height:640)
    }
}

@MainActor struct Dashboard: View {
    @StateObject private var vm = Console()
    @AppStorage("screenOff") private var off = true
    @AppStorage("keyboard") private var keyboard = true
    @AppStorage("mute") private var mute = false
    @AppStorage("compact") private var compact = false
    @State private var diagnostics = false
    @State private var wifi = false
    @State private var log = false
    @State private var route = ""
    private let timer = Timer.publish(every:5,on:.main,in:.common).autoconnect()

    var body: some View {
        NavigationSplitView {
            List(selection:$vm.selected) {
                Section("Android 设备 · \(vm.devices.count)") {
                    ForEach(vm.devices) { d in
                        HStack {
                            Image(systemName:"iphone.gen3").font(.title2)
                            VStack(alignment:.leading,spacing:4) {
                                Text(d.name).lineLimit(1)
                                Text(d.online ? d.routes.map(\.kind).joined(separator:" + ") : (d.primary.status == "unauthorized" ? "待授权" : d.primary.status))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Circle().fill(d.online ? Color.green : Color.orange).frame(width:7,height:7)
                        }.padding(.vertical,6).tag(d.id)
                    }
                }
                Section("快捷入口") {
                    Label("已绑定的 Pixel", systemImage:"bolt.fill").tag(Console.shortcut)
                }
            }
            .navigationSplitViewColumnWidth(min:195,ideal:230,max:300)
            .safeAreaInset(edge:.bottom) {
                Button { wifi = true } label: {
                    Label("无线连接",systemImage:"wifi").frame(maxWidth:.infinity)
                }.controlSize(.large).padding()
            }
        } detail: {
            VStack(spacing:0) {
                ScrollView {
                    VStack(alignment:.leading,spacing:20) {
                        if !vm.failure.isEmpty {
                            Label(vm.failure,systemImage:"exclamationmark.triangle").foregroundStyle(.orange)
                            Text("检查 Android Platform Tools 是否已安装。").foregroundStyle(.secondary)
                        }
                        if let device = vm.current {
                            devicePanel(device)
                        } else if vm.selected == Console.shortcut {
                            pixelPanel
                        } else {
                            placeholder
                        }
                        if !vm.running.isEmpty {
                            Divider()
                            Text("投屏会话").font(.headline)
                            ForEach(vm.running.keys.sorted(),id:\.self) { key in
                                HStack {
                                    Image(systemName:"rectangle.on.rectangle").foregroundStyle(.blue)
                                    Text(vm.names[key] ?? "投屏")
                                    Spacer()
                                    Button("停止") { vm.stop(key) }
                                }
                            }
                        }
                    }.padding(28).frame(maxWidth:.infinity,alignment:.leading)
                }
                Divider()
                HStack {
                    if vm.busy { ProgressView().controlSize(.small) }
                    Text(vm.history.last ?? "").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("活动记录") { log = true }.buttonStyle(.link)
                }.font(.caption).foregroundStyle(.secondary).padding(12)
            }.frame(minWidth:510,minHeight:500)
        }
        .toolbar {
            ToolbarItemGroup {
                if let scan = vm.lastScan {
                    Text(scan,style:.time).font(.caption).foregroundStyle(.secondary)
                }
                Button("USB 诊断") { diagnostics = true }
                Button(action:vm.refresh) { Label("刷新",systemImage:"arrow.clockwise") }
                    .disabled(vm.busy).keyboardShortcut("r")
            }
        }
        .sheet(isPresented:$diagnostics) { DiagnosticsSheet() }
        .sheet(isPresented:$wifi) { WirelessSheet(vm:vm) }
        .sheet(isPresented:$log) {
            VStack(alignment:.leading) {
                Text("活动记录").font(.title2.bold())
                ScrollView {
                    Text(vm.history.reversed().joined(separator:"\n\n")).font(.system(.caption,design:.monospaced))
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }
                HStack {
                    Button("清空") { vm.history = [] }
                    Spacer()
                    Button("完成") { log = false }.keyboardShortcut(.defaultAction)
                }
            }.frame(width:540,height:350).padding(22)
        }
        .onAppear { vm.refresh() }
        .onReceive(timer) { _ in vm.refresh() }
        .onChange(of:vm.selected) { _ in route = "" }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in
            for id in Array(vm.running.keys) { vm.stop(id) }
        }
    }

    private var placeholder: some View {
        VStack(spacing:15) {
            Image(systemName:"cable.connector").font(.system(size:42)).foregroundStyle(.blue)
            Text(vm.devices.isEmpty ? "连接 Android 设备" : "从侧栏选择设备").font(.title2.bold())
            Text("用 USB 连接手机，在开发者选项中开启 USB 调试并允许此 Mac。已配对的设备也可通过无线网络连接。")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth:345)
            Button("查找无线设备") { wifi = true }.controlSize(.large)
        }.frame(maxWidth:.infinity,minHeight:330)
    }

    private func devicePanel(_ d: Device) -> some View {
        let phone = d.routes.first { $0.id == route } ?? d.primary
        let active = vm.running[d.id] != nil
        return VStack(alignment:.leading,spacing:20) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text(d.name).font(.largeTitle.bold()).lineLimit(1)
                    Text(phone.id).font(.system(.caption,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button {
                    if active { vm.stop(d.id) }
                    else { vm.mirror(d,via:phone,off:off,keyboard:keyboard,mute:mute,compact:compact) }
                } label: {
                    Label(active ? "停止投屏" : "开始投屏",systemImage:active ? "stop.fill" : "play.fill")
                }.buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(!active && (!d.online || vm.running[Console.shortcut] != nil))
            }
            if !d.online {
                Label(phone.guidance,systemImage:"exclamationmark.triangle")
            } else {
                GroupBox {
                    VStack(spacing:14) {
                        HStack {
                            Label("连接方式",systemImage:phone.usb ? "cable.connector" : "wifi")
                            Spacer()
                            if d.routes.count > 1 {
                                Picker("连接",selection:$route) {
                                    Text("自动 · USB 优先").tag("")
                                    ForEach(d.routes) { p in Text(p.kind+" · "+p.id).tag(p.id) }
                                }.labelsHidden().frame(maxWidth:240).disabled(active)
                            } else { Text(phone.kind).foregroundStyle(.secondary) }
                        }
                        Divider()
                        HStack {
                            Text("设备控制")
                            Spacer()
                            Button("唤醒") { vm.key(phone,"KEYCODE_WAKEUP") }
                            Button("休眠") { vm.key(phone,"KEYCODE_SLEEP") }
                            Button("主页") { vm.key(phone,"KEYCODE_HOME") }
                            Button("返回") { vm.key(phone,"KEYCODE_BACK") }
                        }.disabled(vm.running[Console.shortcut] != nil)
                    }.padding(10)
                }
                Text("投屏选项").font(.headline)
                GroupBox {
                    VStack(spacing:12) {
                        Toggle("关闭手机实体屏",isOn:$off)
                        Toggle("使用 UHID 实体键盘模式",isOn:$keyboard)
                        Toggle("不转发音频",isOn:$mute)
                        Toggle("节省带宽 · 最长边 1280 像素",isOn:$compact)
                    }.toggleStyle(.switch).padding(10)
                }
                Text("选项在下次启动投屏时生效。若设备不支持 UHID，请关闭实体键盘模式。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var pixelPanel: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Pixel 8 Pro").font(.largeTitle.bold())
            Text("实验性快捷会话 · 用本机绑定自动选择 USB 或无线连接。")
            Toggle("关闭手机实体屏",isOn:$off).toggleStyle(.switch)
            HStack {
                Button("仅投屏") { vm.pixel(off,mirror:true) }
                Button("解锁并投屏") { vm.pixel(off,mirror:false) }.buttonStyle(.borderedProminent)
            }.disabled(!vm.running.isEmpty).controlSize(.large)
            Text("请先结束其他投屏会话。首次使用需在终端绑定，单次解锁还需配置钥匙串和辅助使用权限。").foregroundStyle(.secondary)
            Link("查看绑定步骤",destination:URL(string:"https://github.com/realLeoKnox/WireDesk#readme")!)
        }
    }
}

@MainActor struct WirelessSheet: View {
    @ObservedObject var vm: Console
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Wireless.Service?
    @State private var address = ""
    @State private var scanning = false
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("无线调试").font(.title2.bold())
            Text("选择已与此 Mac 配对的手机，或填写无线调试主页上的 IPv4 地址和连接端口。配对码页面的端口仅用于配对。")
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Text("局域网设备").font(.headline)
                Spacer()
                Button("重新查找") { Task { await scan() } }.disabled(scanning || vm.connecting)
            }
            List(vm.services) { item in
                Button { selection = item; address = item.address; vm.feedback = "" } label: {
                    HStack {
                        Label(item.label(vm.devices),systemImage:"wifi")
                        Text(item.address).font(.caption.monospaced())
                        Spacer()
                        if selection == item { Image(systemName:"checkmark").foregroundStyle(.blue) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.disabled(vm.connecting || scanning).frame(height:140).overlay {
                if vm.services.isEmpty { Text(scanning ? "查找中…" : "未发现服务，可手动输入").foregroundStyle(.secondary) }
            }
            TextField("192.0.2.10:40000",text:Binding(get:{ address },set:{ address = $0; selection = nil; vm.feedback = "" }))
                .textFieldStyle(.roundedBorder).disabled(scanning || vm.connecting)
            if !vm.feedback.isEmpty { Text(vm.feedback).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(vm.connecting)
                Button(vm.connecting ? "连接中…" : "连接") {
                    Task {
                        if await vm.connect(address,selection:selection) { dismiss() }
                        else if let selection {
                            self.selection = selection.refreshed(in:vm.services)
                            address = self.selection?.address ?? ""
                        }
                    }
                }.keyboardShortcut(.defaultAction).disabled(!Wireless.valid(address) || vm.connecting || scanning)
            }
        }.padding(24).frame(width:455).task { vm.feedback = ""; await scan() }
    }
    func scan() async {
        scanning = true
        vm.feedback = ""
        await vm.discover()
        if let selection {
            self.selection = selection.refreshed(in:vm.services)
            address = self.selection?.address ?? ""
        }
        scanning = false
    }
}

@MainActor struct DiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var report = ""
    @State private var busy = false
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("USB 诊断").font(.title2.bold())
            Text("只读取本机 USB 和 ADB 列表，不重启服务。对比插拔目标手机前后的变化。")
                .foregroundStyle(.secondary)
            ScrollView {
                Text(report).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.frame(height:225)
            Text("USB 列表无变化时，换用确认支持数据的线和直连接口。USB 可见但 ADB 缺失时，检查手机的 USB 调试。显示 unauthorized 时解锁手机确认授权。")
                .fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("重新检测") { Task { await scan() } }.disabled(busy)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:540).task { await scan() }
    }
    func scan() async {
        busy = true
        report = await Task.detached { Tools.diagnostics() }.value
        busy = false
    }
}
