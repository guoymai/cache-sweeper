import AppKit
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
if !arguments.isEmpty {
    if CacheSweeperCLI.run(arguments) {
        exit(0)
    } else {
        FileHandle.standardError.write("用法: CacheSweeper --scan <目录...>\n".data(using: .utf8)!)
        exit(2)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.activate(ignoringOtherApps: true)
app.run()
