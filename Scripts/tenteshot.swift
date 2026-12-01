import Foundation
// Runs /usr/sbin/screencapture with the given args, as this app (so the
// Screen Recording permission belongs to TenteShot, not to the terminal).
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
p.arguments = Array(CommandLine.arguments.dropFirst())
try? p.run(); p.waitUntilExit()
exit(p.terminationStatus)
