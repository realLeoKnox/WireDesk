import SwiftUI
import AppKit
import Foundation

@MainActor struct Dashboard: View {
    @StateObject private var vm = Console()
    @AppStorage("screenOff") var off = true
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Android 设备").font(.title.bold())
                Spacer()
                Toggle("投屏时关闭实体屏",isOn:$off).toggleStyle(.switch)
                Button(action: vm.refresh) { Label("刷新",systemImage:"arrow.clockwise") }
                    .keyboardShortcut("r").disabled(vm.busy)
            }
            HStack(spacing: 14) {
                Image(systemName:"smartphone").font(.largeTitle).foregroundStyle(.blue)
                VStack(alignment:.leading, spacing:4) {
                    Text("Pixel 8 Pro").font(.headline)
                    Text("需先在终端绑定 · 优先 USB，其次 Wi-Fi").foregroundStyle(.secondary)
                }
                Spacer()
                if vm.running["pixel"] != nil {
                    Button("结束会话") { vm.stop("pixel") }
                } else {
                    Button("仅投屏") { vm.pixel(off,mirror:true) }
                    Button("解锁并投屏") { vm.pixel(off,mirror:false) }
                        .buttonStyle(.borderedProminent)
                }
            }.padding().background(Color.blue.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
            Text("已发现的连接 · 仅投屏").font(.headline)
            List(vm.devices) { phone in
                HStack(spacing:12) {
                    Image(systemName:phone.usb ? "cable.connector" : "wifi").frame(width:25)
                    VStack(alignment:.leading) {
                        Text(phone.name).fontWeight(.medium)
                        Text(phone.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(phone.kind+" · "+phone.status).foregroundStyle(.secondary)
                    if vm.running[phone.id] != nil {
                        Button("停止") { vm.stop(phone.id) }
                    } else {
                        Button("投屏") { vm.mirror(phone,off:off) }.disabled(!phone.online)
                    }
                }.padding(.vertical,5).buttonStyle(.bordered)
            }.overlay {
                if vm.devices.isEmpty { Text(vm.busy ? "正在检测…" : "还没有 ADB 连接").foregroundStyle(.secondary) }
            }
            GroupBox("最近活动") {
                ScrollView {
                    Text(vm.history.suffix(4).reversed().joined(separator:"\n"))
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:80)
            }
        }.padding(20).frame(minWidth:700,minHeight:510)
        .onAppear { vm.refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in
            for id in Array(vm.running.keys) { vm.stop(id) }
        }
    }
}

@main @MainActor struct WireDesk: App {
    var body: some Scene {
        Window("WireDesk",id:"main") { Dashboard() }.defaultSize(width:780,height:590)
    }
}
