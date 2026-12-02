import AppKit

let destination = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let apps = NSWorkspace.shared.runningApplications.filter {
    $0.bundleURL?.standardizedFileURL == destination
}
for app in apps { _ = app.terminate() }
let deadline = Date().addingTimeInterval(5)
while apps.contains(where: { !$0.isTerminated }) && Date() < deadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
guard apps.allSatisfy(\.isTerminated) else {
    fputs("PaperClip did not quit. Refusing to replace a running app.\n", stderr)
    exit(1)
}
