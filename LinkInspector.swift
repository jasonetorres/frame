import SwiftUI
import Foundation

struct LinkInspector: View {
 @State private var values: [String:String] = [:]
 @State private var busy = false
 @State private var status = "Read camera settings to connect"
 @State private var iso = "100"
 @State private var shutter = ""
 @State private var wb = ""
 @State private var focus = ""
 private var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/LinkControl") }
 var body: some View {
 VStack(alignment:.leading,spacing:10) {
 Text("LINK 2C · HARDWARE").font(.caption.bold()).foregroundStyle(.purple)
 Text("Aperture: f/1.8 (fixed)").font(.caption)
 Button("Read camera settings") { run(["read"]) }.disabled(busy)
 Text(status).font(.caption).foregroundStyle(.secondary)
 if !values.isEmpty {
 VStack(alignment:.leading,spacing:8) {
 if values["ae"] != nil { mode("Auto exposure","ae") }
 Group {
 if values["iso"] != nil {
 Picker("ISO",selection:$iso) { ForEach(["100","125","160","200","250","320","400","500","640","800","1000","1250","1600","2000","2500","3200"],id:\.self) { Text($0).tag($0) } }
 Button("Apply ISO") { run(["iso",iso]) }.disabled(values["ae"] != "0" || values["hdr"] == "1")
 }
 if let speeds = values["speeds"], !speeds.isEmpty {
 Picker("Shutter (SDK units)",selection:$shutter) { ForEach(speeds.split(separator:",").map(String.init),id:\.self) { Text($0).tag($0) } }
 Button("Apply shutter") { run(["shutter",shutter]) }.disabled(values["ae"] != "0" || values["hdr"] == "1" || shutter.isEmpty)
 }
 }.disabled(values["ae"] != "0" || values["hdr"] == "1")
 if values["awb"] != nil { mode("Auto white balance","awb") }
 if values["wbMin"] != nil { numeric("White balance (K)",key:"wb",value:$wb).disabled(values["awb"] != "0") }
 if values["af"] != nil { mode("Autofocus","af") }
 if values["focusMin"] != nil { numeric("Manual focus",key:"focus",value:$focus).disabled(values["af"] != "0") }
 if values["hdr"] != nil { mode("HDR","hdr") }
 }.disabled(busy)
 }
 }
 }
 func mode(_ label:String,_ key:String) -> some View {
 Toggle(label,isOn:Binding(get:{values[key]=="1"},set:{run([key,$0 ? "1":"0"])}))
 }
 func numeric(_ label:String,key:String,value:Binding<String>) -> some View {
 let minimum = values[key + "Min"] ?? "?"
 let maximum = values[key + "Max"] ?? "?"
 let step = values[key + "Step"] ?? "?"
 let rangeLabel = "Range: \(minimum)–\(maximum) · step \(step)"
 return VStack(alignment:.leading) {
 Text(label).font(.caption)
 Text(rangeLabel).font(.caption2)
 HStack { TextField(label,text:value); Button("Apply") { run([key,value.wrappedValue]) } }
 }
 }
 func run(_ args:[String]) {
 guard !busy else { return }
 guard FileManager.default.isExecutableFile(atPath:helper.path) else { status="SDK helper missing. Rebuild with Link SDK."; return }
 busy=true; status="Communicating with camera…"
 let url=helper
 DispatchQueue.global(qos:.userInitiated).async {
 func invoke(_ arguments:[String]) throws -> String {
 let p=Process(); let pipe=Pipe(); p.executableURL=url; p.arguments=arguments; p.standardOutput=pipe; p.standardError=pipe
 try p.run()
 let data=pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
 let output=String(decoding:data,as:UTF8.self)
 guard p.terminationStatus == 0 else { throw NSError(domain:"Link SDK",code:Int(p.terminationStatus),userInfo:[NSLocalizedDescriptionKey:output]) }
 return output
 }
 do {
 if args != ["read"] { _ = try invoke(args) }
 let result=try invoke(["read"])
 var parsed:[String:String]=[:]
 let keys=Set(["iso","shutter","ae","wb","awb","af","focus","focusMin","focusMax","focusStep","wbMin","wbMax","wbStep","speeds","hdr"])
 for line in result.split(separator:"\n") { let parts=line.split(separator:"=",maxSplits:1); if parts.count==2 && keys.contains(String(parts[0])) { parsed[String(parts[0])]=String(parts[1]) } }
 let snapshot=parsed
 DispatchQueue.main.async {
 values=snapshot; iso=snapshot["iso"] ?? "100"; let supported = (snapshot["speeds"] ?? "").split(separator:",").compactMap { Int($0) }; if let current = Int(snapshot["shutter"] ?? ""), let closest = supported.min(by:{ abs($0-current) < abs($1-current) }) { shutter=String(closest) } else { shutter="" }; wb=snapshot["wb"] ?? ""; focus=snapshot["focus"] ?? ""; busy=false
 status=snapshot.isEmpty ? "No supported settings returned" : "Camera settings read back"
 }
 } catch { DispatchQueue.main.async { busy=false; status=error.localizedDescription.trimmingCharacters(in:.whitespacesAndNewlines) } }
 }
 }
}
