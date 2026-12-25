import AppKit
let pb=NSPasteboard.general; let ms=UInt32(CommandLine.arguments[1])!; let n=Int(CommandLine.arguments[2])!
for i in 0..<n { pb.clearContents(); let c=pb.changeCount; usleep(ms*1000); pb.setString("late \(ms) \(i)",forType:.string); if i==0 { print("change after clear",c,"after set",pb.changeCount) }; usleep(1_500_000) }
