import AppKit
import EspressoCLICore

let arguments = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
if !arguments.isEmpty && arguments != ["__app"] {
    exit(CLIRuntime.run(arguments: arguments))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
