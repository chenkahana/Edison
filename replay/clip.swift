import AppKit
let a = Array(CommandLine.arguments.dropFirst()); let pb = NSPasteboard.general
func img(_ w:Int,_ h:Int,_ seed:Int)->NSBitmapImageRep { let r=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!; let n=r.bytesPerRow*h; var x=UInt64(seed+1)&*0x9E3779B97F4A7C15; let p=r.bitmapData!; for i in stride(from:0,to:n,by:4){ x ^= x<<13; x ^= x>>7; x ^= x<<17; p[i]=UInt8(truncatingIfNeeded:x);p[i+1]=UInt8(truncatingIfNeeded:x>>8);p[i+2]=UInt8(truncatingIfNeeded:x>>16);p[i+3]=255}; return r }
switch a[0] {
case "text": pb.clearContents(); pb.setString(a[1],forType:.string)
case "big": pb.clearContents(); let n=Int(a[1])!; pb.setString(String(repeating:"Lorem ipsum שלום 😀 \n",count:n/22),forType:.string)
case "burst": let n=Int(a[1])!, ms=UInt32(a[2])!; for i in 0..<n { pb.clearContents(); pb.setString("burst \(a.count>3 ? a[3] : "") \(i)",forType:.string); usleep(ms*1000) }
case "files": pb.clearContents(); print(pb.writeObjects(a.dropFirst().map{URL(fileURLWithPath:$0) as NSURL}))
case "png": pb.clearContents(); let it=NSPasteboardItem(); it.setData(img(Int(a[1])!,Int(a[2])!,Int(a[3])!).representation(using:.png,properties:[:])!,forType:.png); pb.writeObjects([it])
case "tiff": pb.clearContents(); pb.setData(img(Int(a[1])!,Int(a[2])!,Int(a[3])!).tiffRepresentation!,forType:.tiff)
case "imgs": for i in 0..<Int(a[1])! { pb.clearContents(); pb.setData(img(Int(a[2])!,Int(a[3])!,i+1000).tiffRepresentation!,forType:.tiff); usleep(1_500_000) }
case "conceal": pb.clearContents(); let it=NSPasteboardItem(); it.setString(a[2],forType:.string); it.setString("",forType:NSPasteboard.PasteboardType("org.nspasteboard."+a[1])); pb.writeObjects([it])
case "multi": pb.clearContents(); print(pb.writeObjects(a.dropFirst().map{$0 as NSString}))
case "show": print("change",pb.changeCount); for (i,it) in (pb.pasteboardItems ?? []).enumerated() { print(i,it.types.map(\.rawValue)); print("   string:",(it.string(forType:.string) ?? "nil").prefix(120)) }
default: print("?") }
