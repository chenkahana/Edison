import Carbon
let want = CommandLine.arguments[1]
let all = TISCreateInputSourceList([kTISPropertyInputSourceID as String: want] as CFDictionary, true).takeRetainedValue() as! [TISInputSource]
guard let s = all.first else { print("missing"); exit(1) }
print("enable", TISEnableInputSource(s), "select", TISSelectInputSource(s))
let c = TISCopyCurrentKeyboardInputSource().takeRetainedValue(); print(unsafeBitCast(TISGetInputSourceProperty(c, kTISPropertyInputSourceID), to: CFString.self))
