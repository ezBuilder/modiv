import Foundation
import ModivCore

let args = CommandLine.arguments
let usage = "Modiv update helper is unavailable or received invalid arguments.\n"
guard args.count == 5, args[1] == "--apply", let pid = Int32(args[4]) else {
    FileHandle.standardError.write(Data(usage.utf8))
    exit(1)
}
do {
    try ModivUpdateOrchestrator.install(live: URL(fileURLWithPath: args[2], isDirectory: true),
                                        expectedVersion: args[3], parentPID: pid)
} catch {
    FileHandle.standardError.write(Data("Update failed: \(error.localizedDescription)\n".utf8))
    exit(1)
}
