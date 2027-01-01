import AppKit
import SwiftUI

@main
enum Main {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--self-check") { exit(SelfCheck.run() ? 0 : 1) }
        if let index = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(index + 1) {
            Snapshots.run(directory: URL(fileURLWithPath: arguments[index + 1]))
        }
        MacVitalsApp.main()
    }
}

/// One shared set of objects for the window, the menu bar item and the quit handler.
enum Shared {
    static let history = HistoryStore()
    static let store = VitalsStore(history: history)
    static let scanner = FolderScanner()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { Shared.store.start() }
    // Closing the window keeps the menu bar item running so history has no holes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { Shared.history.flush() }
}

struct MacVitalsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var store = Shared.store

    var body: some Scene {
        Window("MacVitals", id: "main") {
            RootView()
                .environmentObject(Shared.store).environmentObject(Shared.history).environmentObject(Shared.scanner)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(.dark)
                .tint(Palette.blue)
        }
        .defaultSize(width: 1120, height: 820)

        MenuBarExtra {
            MenuContent().environmentObject(Shared.store)
        } label: {
            Text("CPU \(Format.percent(store.now.cpu.total))  MEM \(Format.percent(store.now.memory.fraction))\(store.now.thermal.chip.map { "  \(Format.degrees($0))" } ?? "")").monospacedDigit()
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject var store: VitalsStore
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text("Memory: \(Format.memory(store.now.memory.used)) of \(Format.memory(store.now.memory.total))")
        if let chip = store.now.thermal.chip, let hottest = store.now.thermal.hottest {
            Text("Chip: \(Format.temperature(chip)), hottest spot \(Format.temperature(hottest))")
        }
        if let disk = store.bootVolume { Text("Disk: \(Format.file(disk.available)) available") }
        Text("Network: \(Format.rate(store.now.download)) down, \(Format.rate(store.now.upload)) up")
        if let battery = store.now.battery { Text("Battery: \(Format.percent(battery.charge)), \(batteryStatus(battery))") }
        Divider()
        Button("Open MacVitals") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
        Button("Quit MacVitals") { NSApp.terminate(nil) }
    }
}

final class Navigation: ObservableObject { @Published var page: Page? = .overview }

struct RootView: View {
    @StateObject private var navigation = Navigation()
    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $navigation.page) { page in
                Label(page.rawValue, systemImage: page.symbol).tag(page)
            }
            .scrollContentBackground(.hidden)
            .background(Palette.page)
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } detail: {
            PageView(page: navigation.page ?? .overview).navigationTitle((navigation.page ?? .overview).rawValue)
                .toolbarBackground(Palette.page, for: .windowToolbar)
                .toolbarBackground(.visible, for: .windowToolbar)
        }
    }
}
