import CoreGraphics
import Darwin

let session = CGSessionCopyCurrentDictionary() as? [String: Any]
let primary = CGMainDisplayID()
guard session?[kCGSessionOnConsoleKey as String] as? Bool == true,
    session?["CGSSessionScreenIsLocked"] as? Bool != true,
    CGDisplayIsActive(primary) != 0, CGDisplayIsAsleep(primary) == 0
else { exit(1) }
