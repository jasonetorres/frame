import SwiftUI
import AVFoundation
import AppKit
import Combine
import UniformTypeIdentifiers
import AudioToolbox
import AVKit

@main struct FrameApp: App {
 @StateObject var camera = Camera()
 @StateObject private var updates = FrameUpdates()
 var body: some Scene {
 WindowGroup("Frame") {
 ContentView(camera: camera).frame(minWidth: 1000, minHeight: 640)
 .task { await updates.check() }
 .onReceive(camera.$recording) { _ in updates.presentWhenIdle(camera) }
 .onReceive(camera.$processingEffect) { _ in updates.presentWhenIdle(camera) }
 .onChange(of:updates.available) { _ in updates.presentWhenIdle(camera) }
 .alert("Frame update available",isPresented:$updates.show) {
 Button("Download update") { if let url = updates.releaseURL { NSWorkspace.shared.open(url) } }
 Button("Later",role:.cancel) {}
 } message: { Text("Frame "+(updates.available ?? "")+" is available. Download the new DMG from GitHub Releases.") }
 }.windowStyle(.titleBar)
 .commands { CommandGroup(after:.appInfo) { Button("Check for Updates…") { Task { await updates.check(manual:true) } }.disabled(camera.recording || camera.processingEffect) } }
 }
}
@MainActor final class FrameUpdates: ObservableObject {
 @Published var available: String?
 @Published var show = false
 var releaseURL: URL?
 private var checked = false
 private var checking = false
 private var presented = false
 private struct Release: Decodable { let tag_name: String; let html_url: String; let draft: Bool }
 private func version(_ tag: String) -> [Int]? {
 let pattern = #"^v?(\d+)\.(\d+)\.(\d+)(?:-beta(?:\.(\d+))?)?$"#
 guard let regex = try? NSRegularExpression(pattern:pattern), let match = regex.firstMatch(in:tag,range:NSRange(tag.startIndex...,in:tag)) else { return nil }
 var values = [Int]()
 for i in 1...3 { guard let range = Range(match.range(at:i),in:tag), let n = Int(tag[range]) else { return nil }; values.append(n) }
 values.append(tag.contains("-beta") ? 0 : 1)
 values.append(Range(match.range(at:4),in:tag).flatMap { Int(tag[$0]) } ?? 0)
 return values
 }
 func check(manual:Bool = false) async {
 guard !checking, manual || !checked else { return }
 checked = true; checking = true; defer { checking = false }
 if manual { presented = false }
 let installed = Bundle.main.object(forInfoDictionaryKey:"FrameReleaseTag") as? String ?? "v0.4.0-beta.2"
 guard let current = version(installed), let endpoint = URL(string:"https://api.github.com/repos/jasonetorres/frame/releases?per_page=30") else { return }
 do {
 var request = URLRequest(url:endpoint); request.timeoutInterval = 10; request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
 let (data,response) = try await URLSession.shared.data(for:request)
 guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
 let releases = try JSONDecoder().decode([Release].self,from:data)
 let candidates = releases.filter { !$0.draft && (version($0.tag_name).map { current.lexicographicallyPrecedes($0) } ?? false) }
 if let newest = candidates.max(by:{ (version($0.tag_name) ?? []).lexicographicallyPrecedes(version($1.tag_name) ?? []) }), let url = URL(string:newest.html_url), url.scheme == "https", url.host == "github.com", url.path.hasPrefix("/jasonetorres/frame/releases/tag/") {
 releaseURL = url; available = newest.tag_name
 if manual { show = true; presented = true }
 } else if manual { let alert = NSAlert(); alert.messageText = "Frame is up to date"; alert.runModal() }
 } catch { if manual { let alert = NSAlert(); alert.messageText = "Could not check for updates"; alert.informativeText = "Please try again later."; alert.runModal() } }
 }
 func presentWhenIdle(_ camera:Camera) {
 DispatchQueue.main.async { guard self.available != nil, !self.presented, !camera.recording, !camera.processingEffect else { return }; self.presented = true; self.show = true }
 }
}
struct CameraMode: Identifiable {
 let id: Int; let format: AVCaptureDevice.Format; let fps: Double; let duration: CMTime
 var label: String { let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription); return "\(d.width) × \(d.height) · \(String(format: fps.rounded() == fps ? "%.0f" : "%.3f",fps)) fps" }
}
final class Camera: NSObject, ObservableObject, AVCaptureFileOutputRecordingDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
 let session = AVCaptureSession(); let queue = DispatchQueue(label: "frame.capture")
 let movie = AVCaptureMovieFileOutput(); let ao = AVCaptureAudioDataOutput()
 let effectsOutput = AVCaptureVideoDataOutput(); let effectsQueue = DispatchQueue(label:"frame.effects"); private let effectsLock = NSLock()
 private var effectConfig = (enabled:false,strength:18.0,feather:3.0); private var lastEffectFrame = Date.distantPast
 @Published var effectPreview: CGImage?; @Published var processingEffect = false
 private var effectTake: (Double,Double)?
 @available(macOS 12.0, *) private lazy var processor = BokehProcessor()
 private var previewGeneration = 0
 private var exportInProgress = false
 private var stopPending = false
 private var previewAvailable = false
 func setEffect(_ enabled:Bool,_ strength:Double,_ feather:Double) {
 effectsLock.lock(); if effectConfig.enabled != enabled { previewGeneration += 1 }; effectConfig=(enabled,strength,feather); effectsLock.unlock()
 if !enabled { effectPreview=nil }
 }
 private func generation() -> Int { effectsLock.lock(); defer { effectsLock.unlock() }; return previewGeneration }
 private func currentEffect() -> (enabled:Bool,strength:Double,feather:Double) { effectsLock.lock(); defer { effectsLock.unlock() }; return effectConfig }
 @Published var cameras: [AVCaptureDevice] = []; @Published var microphones: [AVCaptureDevice] = []; @Published var video = ""; @Published var audio = ""; @Published var status = "Choose a camera"; @Published var recording = false
 @Published var modes: [CameraMode] = []; @Published var mode = 0; @Published var channel = 1; @Published var levels: [Float] = []; @Published var lastURL: URL? = UserDefaults.standard.url(forKey:"frame.lastTake").flatMap { FileManager.default.fileExists(atPath:$0.path) ? $0 : nil } { didSet { UserDefaults.standard.set(lastURL,forKey:"frame.lastTake") } }; @Published var ready = false
 @Published var activeFormatLabel = "Checking camera…"
 @Published var nativeModeID: Int?
 private var initialFormats: [String: (AVCaptureDevice.Format, CMTime)] = [:]
 func resetNativeFormat() {
 guard !recording, !processingEffect, let id = nativeModeID else { return }
 if mode == id { configure() } else { mode = id }
 }
 @Published var recordingSince: Date?
 @Published var saveFolder = UserDefaults.standard.url(forKey:"frame.saveFolder") ?? FileManager.default.homeDirectoryForCurrentUser { didSet { publishRecordingFolder() } }
 private func publishRecordingFolder() {
 let root = URL(fileURLWithPath:NSHomeDirectory()).appendingPathComponent("Library/Application Support/Frame")
 do {
 try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
 let data = try JSONEncoder().encode(["path":saveFolder.path])
 try data.write(to:root.appendingPathComponent("recording-folder.json"),options:.atomic)
 } catch { NSLog("Frame recording folder sync: %@",error.localizedDescription) }
 }
 private var target: URL?; private var wantsAudio = true; private var meterTime = Date.distantPast; private var meterTimer: DispatchSourceTimer?
 override init() { super.init(); Task { @MainActor in
 let v = await AVCaptureDevice.requestAccess(for: .video); let a = await AVCaptureDevice.requestAccess(for: .audio)
 guard v else { status = "Camera permission denied"; return }
 if #available(macOS 14.0, *) { cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera], mediaType: .video, position: .unspecified).devices } else { cameras = AVCaptureDevice.devices(for: .video) }
 microphones = a ? AVCaptureDevice.devices(for: .audio) : []; video = cameras.first(where: {$0.localizedName.lowercased().contains("iphone")})?.uniqueID ?? cameras.first?.uniqueID ?? ""; audio = microphones.first(where: {$0.localizedName.lowercased().contains("scarlett")})?.uniqueID ?? microphones.first?.uniqueID ?? ""; let defaults = UserDefaults.standard
 if let saved = defaults.string(forKey:"frame.camera"), cameras.contains(where: {$0.uniqueID == saved}) { video = saved }
 if let saved = defaults.string(forKey:"frame.mic"), saved.isEmpty || microphones.contains(where: {$0.uniqueID == saved}) { audio = saved }
 publishRecordingFolder(); refreshModes(); configure(); startMeters()
 } }
 private func startMeters() {
 queue.async {
 guard self.meterTimer == nil else { return }
 let timer = DispatchSource.makeTimerSource(queue:self.queue)
 timer.schedule(deadline:.now(),repeating:.milliseconds(80),leeway:.milliseconds(15))
 timer.setEventHandler { [weak self] in
 guard let self = self else { return }
 let channels = self.movie.connection(with:.audio)?.audioChannels ?? []
 let peaks = channels.map { channel -> Float in
 let db = channel.peakHoldLevel
 return db.isFinite ? min(1,max(0,powf(10,db/20))) : 0
 }
 DispatchQueue.main.async { [weak self] in self?.levels = peaks }
 }
 self.meterTimer=timer; timer.resume()
 }
 }
 func refreshModes() {
 var result: [CameraMode] = []; var seen = Set<String>()
 nativeModeID = nil
 if let device = cameras.first(where: {$0.uniqueID == video}) {
 if initialFormats[video] == nil { initialFormats[video] = (device.activeFormat, device.activeVideoMinFrameDuration) }
 for f in device.formats {
 let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
 for range in f.videoSupportedFrameRateRanges {
 var durations = [range.minFrameDuration,range.maxFrameDuration]
 for fps in [23.976,24,25,29.97,30,50,59.94,60] {
 let duration = CMTime(seconds:1/fps,preferredTimescale:600000)
 if CMTimeCompare(duration,range.minFrameDuration) >= 0 && CMTimeCompare(duration,range.maxFrameDuration) <= 0 { durations.append(duration) }
 }
 for duration in durations {
 let seconds = duration.seconds
 guard seconds.isFinite && seconds > 0 else { continue }
 let fps = 1/seconds
 let key = "\(d.width)x\(d.height)-"+String(format:"%.3f",fps)
 if seen.insert(key).inserted { result.append(CameraMode(id:result.count,format:f,fps:fps,duration:duration)) }
 }
 }
 }
 if let (format, duration) = initialFormats[video], duration.seconds.isFinite, duration.seconds > 0 {
 let fps = 1 / duration.seconds
 if format.videoSupportedFrameRateRanges.contains(where: { CMTimeCompare(duration,$0.minFrameDuration) >= 0 && CMTimeCompare(duration,$0.maxFrameDuration) <= 0 }) {
 let native = CameraMode(id:result.count,format:format,fps:fps,duration:duration)
 if let index = result.firstIndex(where: { $0.label == native.label }) {
 let id = result[index].id
 result[index] = CameraMode(id:id,format:format,fps:fps,duration:duration)
 nativeModeID = id
 } else { result.append(native); nativeModeID = native.id }
 }
 }
 }
 modes = result.sorted { let a = CMVideoFormatDescriptionGetDimensions($0.format.formatDescription); let b = CMVideoFormatDescriptionGetDimensions($1.format.formatDescription); return a.width == b.width ? $0.fps < $1.fps : a.width > b.width }
 mode = modes.first(where: {$0.label == UserDefaults.standard.string(forKey:"frame.format."+video)})?.id ?? modes.first(where: {abs($0.fps-24)<0.05})?.id ?? modes.first?.id ?? 0
 }
 func configure() { ready = false; activeFormatLabel = "Checking camera…"; let v = cameras.first { $0.uniqueID == video }; let a = microphones.first { $0.uniqueID == audio }; let m = modes.first {$0.id == mode}; UserDefaults.standard.set(video,forKey:"frame.camera"); UserDefaults.standard.set(audio,forKey:"frame.mic"); UserDefaults.standard.set(m?.label,forKey:"frame.format."+video); queue.async {
 guard self.target == nil, !self.movie.isRecording else { return }; self.effectsLock.lock(); self.previewGeneration += 1; self.effectsLock.unlock(); if self.session.isRunning { self.session.stopRunning() }; self.session.beginConfiguration(); self.session.inputs.forEach { self.session.removeInput($0) }
 var audioOK = a == nil; var videoOK = false
 if let v = v, let input = try? AVCaptureDeviceInput(device:v), self.session.canAddInput(input) { self.session.addInput(input); videoOK = true }
 if let a = a, let input = try? AVCaptureDeviceInput(device:a), self.session.canAddInput(input) { self.session.addInput(input); audioOK = true }
 if !self.session.outputs.contains(self.movie), self.session.canAddOutput(self.movie) { self.session.addOutput(self.movie) }
 // Native recording connection supplies audio meters; no extra audio output required.
 if !self.session.outputs.contains(self.effectsOutput) {
 self.effectsOutput.alwaysDiscardsLateVideoFrames=true
 self.effectsOutput.setSampleBufferDelegate(self,queue:self.effectsQueue)
 if self.session.canAddOutput(self.effectsOutput) { self.session.addOutput(self.effectsOutput) }
 }
 // macOS does not support AVCaptureSession.Preset.inputPriority.
 // Configure the session without that preset, then lock the device's active format below.
 if self.session.canSetSessionPreset(.high) { self.session.sessionPreset = .high }
 self.session.commitConfiguration(); if !self.session.isRunning { self.session.startRunning() }
 var problem = ""
 if let v = v, let m = m {
 for _ in 0..<3 {
 do {
 try v.lockForConfiguration()
 v.activeFormat = m.format
 v.activeVideoMinFrameDuration = m.duration
 v.activeVideoMaxFrameDuration = m.duration
 v.unlockForConfiguration()
 } catch { problem = error.localizedDescription; break }
 Thread.sleep(forTimeInterval: 0.15)
 let actual = CMVideoFormatDescriptionGetDimensions(v.activeFormat.formatDescription)
 let requested = CMVideoFormatDescriptionGetDimensions(m.format.formatDescription)
 if actual.width == requested.width && actual.height == requested.height && abs(1/v.activeVideoMinFrameDuration.seconds-m.fps)<0.05 && abs(1/v.activeVideoMaxFrameDuration.seconds-m.fps)<0.05 { break }
 }
 }
 self.wantsAudio = a != nil
 let d = v.map { CMVideoFormatDescriptionGetDimensions($0.activeFormat.formatDescription) }; let actualFPS = v.map { 1 / $0.activeVideoMinFrameDuration.seconds } ?? 0; let matches = m.map { requested in let dimensions = CMVideoFormatDescriptionGetDimensions(requested.format.formatDescription); return d?.width == dimensions.width && d?.height == dimensions.height && abs(actualFPS-requested.fps)<0.05 && abs((v.map { 1 / $0.activeVideoMaxFrameDuration.seconds } ?? 0)-requested.fps)<0.05 } ?? false; let ok = videoOK && audioOK && self.movie.connection(with:.video) != nil && (a == nil || self.movie.connection(with:.audio) != nil)
 DispatchQueue.main.async { self.levels = []; self.ready = ok && matches && problem.isEmpty; self.activeFormatLabel = d.map { "\($0.width) × \($0.height) · " + String(format:"%.3f fps",actualFPS) } ?? "No camera"; self.status = !ok ? "Camera or microphone unavailable" : (!problem.isEmpty ? problem : d.map { (matches ? "Active camera: " : "Format mismatch — recording blocked: ") + "\($0.width) × \($0.height) · " + String(format:"%.3f fps",actualFPS) } ?? "No camera") }
 } }
 func toggle(destination: URL? = nil) {
 if recording { queue.async { self.stopPending=true; if self.movie.isRecording { self.movie.stopRecording() } }; return }
 guard ready && !processingEffect else { return }
 let url: URL
 if let destination = destination { url = destination }
 else {
 let panel = NSSavePanel(); panel.directoryURL = saveFolder; panel.nameFieldStringValue = "Frame-\(Int(Date().timeIntervalSince1970)).mov"; panel.allowedContentTypes = [.quickTimeMovie]
 guard panel.runModal() == .OK, let chosen = panel.url else { return }; url=chosen
 }
 saveFolder = url.deletingLastPathComponent(); UserDefaults.standard.set(saveFolder,forKey:"frame.saveFolder"); recording = true; status = "Starting recording…"
 queue.async {
 guard let videoConnection = self.movie.connection(with:.video), videoConnection.isActive,
 !self.wantsAudio || self.movie.connection(with:.audio)?.isActive == true else {
 DispatchQueue.main.async { self.recording = false; self.status = "Camera or microphone connection inactive" }; return
 }
 self.stopPending=false; self.target = url
 let config = self.currentEffect(); self.effectTake = config.enabled ? (config.strength,config.feather) : nil
 self.movie.startRecording(to:url, recordingDelegate:self)
 }
 }
 func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
 queue.async { if self.stopPending && self.movie.isRecording { self.movie.stopRecording() } }; DispatchQueue.main.async { self.recordingSince = Date(); self.status = "Recording · native camera and microphone" }
 }
 func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
 queue.async {
 let expectedAudio = self.wantsAudio; self.stopPending=false; self.target = nil; let effect = self.effectTake; self.effectTake = nil
 let success = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
 let asset = AVURLAsset(url:outputFileURL)
 let hasAudio = !asset.tracks(withMediaType:.audio).isEmpty
 DispatchQueue.main.async {
 self.recording = false; self.recordingSince = nil
 if !success { self.status = error?.localizedDescription ?? "Recording failed"; return }
 self.lastURL = outputFileURL
 if let effect = effect, #available(macOS 12.0, *) { self.effectsLock.lock(); self.exportInProgress=true; self.effectsLock.unlock(); self.effectPreview=nil; self.processingEffect=true; self.status="Rendering cinematic bokeh…"; let dest=outputFileURL.deletingPathExtension().appendingPathExtension("bokeh.mov"); self.effectsQueue.async { self.processor.export(source:outputFileURL,destination:dest,strength:effect.0,feather:effect.1) { error in DispatchQueue.main.async { self.effectsLock.lock(); self.exportInProgress=false; self.effectsLock.unlock(); self.processingEffect=false; if let error=error { try? FileManager.default.removeItem(at:dest); self.status="Bokeh export failed: "+error.localizedDescription+" · original retained" } else { let audioOK = !expectedAudio || !AVURLAsset(url:dest).tracks(withMediaType:.audio).isEmpty; let rendered = AVURLAsset(url:dest); let source = AVURLAsset(url:outputFileURL); let durationOK = rendered.duration.seconds.isFinite && rendered.duration.seconds > 0 && abs(rendered.duration.seconds-source.duration.seconds) < 0.25; if audioOK && durationOK && !rendered.tracks(withMediaType:.video).isEmpty { self.lastURL=dest; do { try FileManager.default.removeItem(at:outputFileURL); self.status="Saved cinematic take" } catch { self.status="Saved cinematic take · could not remove original: "+error.localizedDescription } } else { try? FileManager.default.removeItem(at:dest); self.status="Bokeh verification failed · original retained" } } } } }; return }
 self.status = expectedAudio && !hasAudio ? "WARNING: saved video has no audio track" : "Saved \(outputFileURL.lastPathComponent)" + (hasAudio ? " · audio verified" : " · video only")
 }
 }
 }
 func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
 if output === effectsOutput { effectsLock.lock(); let exporting=exportInProgress; effectsLock.unlock(); guard !exporting else { return }; let gen=generation(); let config=currentEffect(); if config.enabled, #available(macOS 12.0, *), Date().timeIntervalSince(lastEffectFrame)>0.025, let buffer=CMSampleBufferGetImageBuffer(sample) { lastEffectFrame=Date(); let image=processor.preview(buffer,strength:config.strength,feather:config.feather); DispatchQueue.main.async { if self.currentEffect().enabled && self.generation() == gen && !self.processingEffect { self.effectPreview=image } } }; return }
 // Metering is polled directly from the native recording connection.

 }
}
struct Preview: NSViewRepresentable { let session: AVCaptureSession; func makeNSView(context: Context) -> NSView { let view = NSView(); view.wantsLayer = true; let layer = AVCaptureVideoPreviewLayer(session: session); layer.videoGravity = .resizeAspect; view.layer = layer; return view }; func updateNSView(_ view: NSView, context: Context) {} }
struct ContentView: View {
 @ObservedObject var camera: Camera
 @AppStorage("frame.mirrorPreview") var mirrorPreview = false
 @AppStorage("frame.portrait") var portrait = true
 @AppStorage("frame.square") var square = false
 @AppStorage("frame.fourFive") var fourFive = false
 @AppStorage("frame.thirds") var thirds = true
 @AppStorage("frame.prompterSpeed") var speed = 35.0
 @AppStorage("frame.prompterSize") var fontSize = 30.0
 @AppStorage("frame.prompterMirror") var mirror = false
 @AppStorage("frame.autoNames") var autoNames = false
 @AppStorage("frame.projectName") var projectName = "Project"
 @AppStorage("frame.shotNumber") var shotNumber = 1
 @AppStorage("frame.countdown") var countdown = 0
 @AppStorage("frame.focusMode") var focusMode = false
 @State private var remaining = 0
 @State private var countdownTask: Task<Void,Never>?
 @State private var productionShots: [ProductionShot] = []
 @State private var productionRevision = Data()
 @State private var selectedShot = 0
 @State private var productionError = ""
 @State private var importMessage = ""
 @State var editing = false
 @State var bokeh = false
 @AppStorage("frame.bokehStrength") var bokehStrength = 18.0
 @AppStorage("frame.bokehFeather") var bokehFeather = 3.0
 @AppStorage("frame.showPrompter") var showPrompter = false
 @AppStorage("frame.prompterScript") var script = "Paste your talking-head script here."
 @State var playing = false
 @State var offset = 0.0
 @State private var scrollClock = Timer.publish(every: 0.03, on: .main, in: .common).autoconnect()
 @State private var lastScrollTick: Date?
 let accent = Color(red:0.68,green:0.40,blue:1)
 var body: some View {
 VStack(spacing:0) {
 HStack {
 Image(systemName:"viewfinder").font(.system(size:28,weight:.semibold)).foregroundStyle(accent)
 Text("frame.").font(.system(size:28,weight:.bold))
 Text("CREATOR STUDIO").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
 Spacer()
 Toggle("Focus mode",isOn:$focusMode).toggleStyle(.checkbox).help("Hide the settings sidebar and expand the preview. Uncheck to restore settings.")
 Label("Local recording",systemImage:"internaldrive").font(.caption).foregroundStyle(.secondary)
 Button("Review / Trim") { editing = true }.disabled(camera.lastURL == nil || camera.recording || camera.processingEffect)
 }.padding(16)
 Divider()
 HStack(spacing:0) {
 VStack(spacing:12) {
 ZStack(alignment:.topLeading) {
 Color.black
 Preview(session:camera.session).scaleEffect(x:mirrorPreview ? -1 : 1,y:1)
 if bokeh, let image=camera.effectPreview { Image(decorative:image,scale:1).resizable().aspectRatio(contentMode:.fit).scaleEffect(x:mirrorPreview ? -1 : 1,y:1) }
 GeometryReader { g in
 let w = g.size.width; let h = g.size.height
 if thirds { Path { p in for i in 1...2 { let x = w*CGFloat(i)/3; let y = h*CGFloat(i)/3; p.move(to:CGPoint(x:x,y:0)); p.addLine(to:CGPoint(x:x,y:h)); p.move(to:CGPoint(x:0,y:y)); p.addLine(to:CGPoint(x:w,y:y)) } }.stroke(.white.opacity(0.35),lineWidth:1) }
 if portrait { guide("9:16",ratio:9/16,color:.yellow,w:w,h:h) }
 if square { guide("1:1",ratio:1,color:.cyan,w:w,h:h) }
 if fourFive { guide("4:5",ratio:4/5,color:.green,w:w,h:h) }
 }.allowsHitTesting(false)
 if remaining > 0 { Text("\(remaining)").font(.system(size:96,weight:.bold,design:.rounded)).foregroundStyle(.white).shadow(radius:8).frame(maxWidth:.infinity,maxHeight:.infinity).allowsHitTesting(false) }
 if showPrompter { VStack { prompter; Spacer(minLength:0) }.frame(maxWidth:.infinity).padding(.top,30) }
 HStack {
 Text(camera.activeFormatLabel).font(.caption.monospaced())
 Spacer()
 TimelineView(.periodic(from:.now,by:1)) { context in
 let seconds = max(0,Int(camera.recordingSince.map { context.date.timeIntervalSince($0) } ?? 0))
 Text(String(format:"%02d:%02d:%02d",seconds/3600,(seconds/60)%60,seconds%60)).font(.system(.body,design:.monospaced)).foregroundStyle(camera.recording ? Color.red : Color.white)
 }
 }.padding(8).background(.black.opacity(0.65))
 }.aspectRatio(16/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:10))
 HStack {
 Toggle("Mirror",isOn:$mirrorPreview); Toggle("Thirds",isOn:$thirds); Toggle("9:16",isOn:$portrait); Toggle("1:1",isOn:$square); Toggle("4:5",isOn:$fourFive)
 }.toggleStyle(.checkbox)
 if showPrompter { prompterControls }
 Spacer(minLength:0)
 HStack(spacing:24) {
 Button { showPrompter.toggle() } label: { Label("Prompter",systemImage:"text.aligncenter") }
 Button { recordAction() } label: {
 HStack { Image(systemName:camera.recording ? "stop.circle.fill" : "record.circle").font(.system(size:34)); Text(camera.recording ? "Stop" : remaining > 0 ? "Cancel (\(remaining))" : "Record").font(.headline) }.padding(8)
 }.buttonStyle(.borderedProminent).tint(.red).keyboardShortcut("r",modifiers:[.command]).disabled((!camera.ready && !camera.recording) || camera.processingEffect)
 Button { if let url = camera.lastURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } } label: { Label("Reveal take",systemImage:"folder") }.disabled(camera.lastURL == nil || camera.recording)
 }.padding(.vertical,8)
 }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity)
 if !focusMode {
 Divider()
 ScrollView {
 VStack(alignment:.leading,spacing:16) {
 Text("CAMERA").font(.caption.weight(.bold)).foregroundStyle(accent)
 VStack(alignment:.leading,spacing:10) {
 Picker("Device",selection:$camera.video) { ForEach(camera.cameras,id:\.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }.onChange(of:camera.video) { _ in camera.refreshModes(); camera.configure() }
 Picker("Format",selection:$camera.mode) { ForEach(camera.modes) { Text($0.label).tag($0.id) } }.onChange(of:camera.mode) { _ in camera.configure() }
 HStack {
 Button("Reset to native") { camera.resetNativeFormat() }.disabled(camera.nativeModeID == nil || camera.recording || camera.processingEffect || remaining > 0).help("Restore the camera format and frame rate reported when first selected in this session.")
 Button("Reapply format") { camera.configure() }.disabled(camera.recording || camera.processingEffect || remaining > 0)
 }
 }.disabled(camera.recording)
 Divider()
 if camera.cameras.first(where: {$0.uniqueID == camera.video})?.localizedName.lowercased().contains("link 2c") == true { LinkInspector().disabled(camera.recording); Divider() }
 Text("BACKGROUND EFFECTS").font(.caption.weight(.bold)).foregroundStyle(accent)
 VStack(alignment:.leading,spacing:8) { Toggle("Cinematic bokeh",isOn:$bokeh); Text("Blur strength"); Slider(value:$bokehStrength,in:2...45); Text("Edge softness"); Slider(value:$bokehFeather,in:0...12); Text("Rendered after recording. Only the cinematic take is kept if export succeeds.").font(.caption2).foregroundStyle(.secondary) }.disabled(camera.recording || camera.processingEffect)
 Divider()
 Text("AUDIO").font(.caption.weight(.bold)).foregroundStyle(accent)
 Picker("Mic",selection:$camera.audio) { Text("None").tag(""); ForEach(camera.microphones,id:\.uniqueID) { Text($0.localizedName).tag($0.uniqueID) } }.onChange(of:camera.audio) { _ in camera.configure() }.disabled(camera.recording)
 if camera.audio.isEmpty { Text("Microphone off").font(.caption).foregroundStyle(.secondary) }
 else {
 meter(peak:camera.levels.max() ?? 0)
 if camera.levels.isEmpty { Text("Meter unavailable").font(.caption2).foregroundStyle(.secondary) }
 }

 Divider()
 Text("PRODUCTION").font(.caption.weight(.bold)).foregroundStyle(accent)
 Button("Import script (.txt or .md)") { importProduction() }.disabled(camera.recording || remaining > 0 || camera.processingEffect)
 Button("Paste script") { if let text = NSPasteboard.general.string(forType:.string) { importScript(text, name:"Pasted script") } else { productionError="Copy your script to the clipboard first." } }.disabled(camera.recording || remaining > 0 || camera.processingEffect)
 Text("No AI setup required. Use ## headings for optional scenes.").font(.caption2).foregroundStyle(.secondary)
 if !importMessage.isEmpty { Text(importMessage).font(.caption).foregroundStyle(.secondary) }
 DisclosureGroup("Optional AI / MCP integration") { Button("Reload MCP production") { refreshProduction(force: true) }.disabled(camera.recording || remaining > 0 || camera.processingEffect) }
 if !productionShots.isEmpty {
 Picker("Scene",selection:$selectedShot) { ForEach(productionShots.indices,id:\.self) { i in Text(productionShots[i].title).tag(i) } }.onChange(of:selectedShot) { _ in loadProductionShot(); persistProduction() }.disabled(camera.recording || remaining > 0)
 Text(productionShots[selectedShot].notes).font(.caption).foregroundStyle(.secondary)
 Button("Next scene") { selectedShot += 1 }.disabled(selectedShot+1 >= productionShots.count || camera.recording || remaining > 0)
 }
 if !productionError.isEmpty { Text(productionError).font(.caption).foregroundStyle(.orange) }
 Divider()
 Text("RECORDING").font(.caption.weight(.bold)).foregroundStyle(accent)
 Picker("Countdown (auto names)",selection:$countdown) { Text("Off").tag(0); Text("3 seconds").tag(3); Text("5 seconds").tag(5) }.disabled(camera.recording || remaining > 0)
 Toggle("Automatic take names",isOn:$autoNames).disabled(camera.recording || remaining > 0)
 if autoNames { TextField("Project",text:$projectName); Stepper("Shot \(shotNumber)",value:$shotNumber,in:1...9999); Button("Choose recording folder") { let p=NSOpenPanel(); p.canChooseDirectories=true; p.canChooseFiles=false; p.directoryURL=camera.saveFolder; if p.runModal() == .OK, let u=p.url { camera.saveFolder=u; UserDefaults.standard.set(u,forKey:"frame.saveFolder") } }.disabled(camera.recording || remaining > 0) }
 Divider()
 Text("STORAGE").font(.caption.weight(.bold)).foregroundStyle(accent)
 TimelineView(.periodic(from:.now,by:5)) { _ in
 let values = try? camera.saveFolder.resourceValues(forKeys:[.volumeAvailableCapacityKey])
 if let bytes = values?.volumeAvailableCapacity { Text(ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file)+" available").font(.caption.monospaced()) } else { Text("Capacity unavailable").font(.caption) }
 }
 Text(camera.saveFolder.path).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
 }.padding(16)
 }.frame(width:285).background(Color.white.opacity(0.035))
 }
 }
 Divider()
 HStack { Circle().fill(camera.recording ? Color.red : camera.ready ? Color.green : Color.orange).frame(width:8,height:8); Text(camera.status).font(.caption); Spacer(); Text("Native AVFoundation").font(.caption2).foregroundStyle(.secondary) }.padding(12)
 }.background(Color(red:0.075,green:0.075,blue:0.095)).preferredColorScheme(.dark)
 .sheet(isPresented:$editing) { if let url = camera.lastURL { Review(url:url) } }
 .onChange(of:bokeh) { _ in camera.setEffect(bokeh,bokehStrength,bokehFeather) }
 .onChange(of:bokehStrength) { _ in camera.setEffect(bokeh,bokehStrength,bokehFeather) }
 .onChange(of:bokehFeather) { _ in camera.setEffect(bokeh,bokehStrength,bokehFeather) }
 .onReceive(scrollClock) { now in
 let elapsed = lastScrollTick.map { min(0.1,max(0,now.timeIntervalSince($0))) } ?? 0.03
 lastScrollTick = now
 if playing && showPrompter { offset += speed*elapsed }
 }
 .onChange(of:camera.recording) { active in if showPrompter { if active { offset=0 }; playing = active } }
 .onDisappear { countdownTask?.cancel() }
 .onAppear { refreshProduction() }
 .onReceive(Timer.publish(every:2,on:.main,in:.common).autoconnect()) { _ in if !camera.recording && remaining == 0 && !camera.processingEffect { refreshProduction() } }
 }
 private struct ProductionShot: Codable {
 let title: String
 let dialogue: String
 let notes: String
 }
 private func importProduction() {
 let panel=NSOpenPanel(); panel.canChooseFiles=true; panel.canChooseDirectories=false; panel.allowedContentTypes=[.plainText,UTType(filenameExtension:"md") ?? .plainText]
 guard panel.runModal() == .OK, let url=panel.url else { return }
 do {
 let source=try String(contentsOf:url,encoding:.utf8)
 importScript(source,name:url.deletingPathExtension().lastPathComponent)
 } catch { productionError=error.localizedDescription }
 }
 private func importScript(_ source:String,name:String) {
 importMessage=""
 guard !source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { productionError="The script is empty."; return }
 var title=name
 var shots:[ProductionShot]=[]
 var heading:String?; var dialogue:[String]=[]; var notes:[String]=[]
 func flush() { let spoken=dialogue.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines); if heading != nil || !spoken.isEmpty { shots.append(ProductionShot(title:heading ?? "Introduction",dialogue:spoken,notes:notes.joined(separator:"\n"))) }; dialogue=[]; notes=[] }
 for line in source.components(separatedBy:.newlines) {
 if line.hasPrefix("# ") { title=String(line.dropFirst(2)) }
 else if line.hasPrefix("## ") { flush(); heading=String(line.dropFirst(3)) }
 else {
 let lower=line.trimmingCharacters(in:.whitespaces).lowercased()
 if heading != nil && ["duration:","framing:","source:","bokeh:","notes:","type:"].contains(where:{lower.hasPrefix($0)}) { notes.append(line) }
 else { dialogue.append(line) }
 }
 }
 flush()
 if shots.isEmpty { shots=[ProductionShot(title:"Script",dialogue:source,notes:"")] }
 productionShots=shots; selectedShot=0; projectName=title; autoNames=true; productionError=""; loadProductionShot(); persistProduction()
 importMessage="Loaded "+name+" · "+String(shots.count)+(shots.count == 1 ? " scene" : " scenes")
 }
 private struct ProductionManifest: Codable {
 let title: String
 let shots: [ProductionShot]
 let selected: Int
 }
 private var manifestURL: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Frame/production.json") }
 private func persistProduction() {
 do {
 let url=manifestURL
 try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
 let data=try JSONEncoder().encode(ProductionManifest(title:projectName,shots:productionShots,selected:selectedShot))
 try data.write(to:url,options:.atomic); productionRevision=data
 } catch { productionError=error.localizedDescription }
 }
 private func refreshProduction(force: Bool = false) {
    do {
      let data = try Data(contentsOf: manifestURL)
      guard force || data != productionRevision else { return }
      let manifest = try JSONDecoder().decode(ProductionManifest.self, from: data)
      guard !manifest.shots.isEmpty, manifest.shots.indices.contains(manifest.selected) else {
        productionError = "Invalid production selection."
        return
      }
      productionRevision = data
      productionShots = manifest.shots
      selectedShot = manifest.selected
      projectName = manifest.title
      autoNames = true
      loadProductionShot()
      productionError = ""
    } catch {
      if force || FileManager.default.fileExists(atPath: manifestURL.path) {
        productionError = "MCP production: " + error.localizedDescription + " (" + manifestURL.path + ")"
      }
    }
  }
  private func loadProductionShot() {
 guard productionShots.indices.contains(selectedShot) else { return }
 let shot=productionShots[selectedShot]; shotNumber=selectedShot+1; script=shot.dialogue; showPrompter = !shot.dialogue.isEmpty; offset=0; playing=false
 }
 private func recordAction() {
 if camera.recording { camera.toggle(); return }
 if remaining > 0 { countdownTask?.cancel(); remaining=0; return }
 guard camera.ready && !camera.processingEffect else { return }
 if countdown == 0 || !autoNames { beginTake(); return }
 remaining=countdown
 countdownTask=Task { @MainActor in
 while remaining > 0 {
 do { try await Task.sleep(nanoseconds:1_000_000_000) } catch { return }
 guard !Task.isCancelled else { return }
 remaining -= 1
 }
 beginTake()
 }
 }
 private func beginTake() {
 guard camera.ready && !camera.recording && !camera.processingEffect else { return }
 guard autoNames else { camera.toggle(); return }
 let safe = projectName.components(separatedBy:CharacterSet.alphanumerics.inverted).filter{ !$0.isEmpty }.joined(separator:"_")
 let prefix = (safe.isEmpty ? "Project" : String(safe.prefix(80))) + String(format:"_Shot_%02d",shotNumber)
 var take=1
 while take <= 99999 {
 let url=camera.saveFolder.appendingPathComponent(prefix+String(format:"_Take_%02d.mov",take))
 let rendered=url.deletingPathExtension().appendingPathExtension("bokeh.mov")
 if !FileManager.default.fileExists(atPath:url.path) && !FileManager.default.fileExists(atPath:rendered.path) { camera.toggle(destination:url); return }
 take += 1
 }
 camera.status="No available take filename"
 }
 func meter(peak:Float) -> some View {
 let db = max(-60.0,20*log10(Double(max(peak,0.000001))))
 return VStack(alignment:.leading,spacing:4) {
 HStack { Text("Input level"); Spacer(); Text(String(format:"%.1f dBFS",db)); if peak >= 0.999 { Text("CLIP").foregroundStyle(.red) } }.font(.caption.monospaced())
 GeometryReader { g in ZStack(alignment:.leading) { Capsule().fill(Color.white.opacity(0.09)); Capsule().fill(LinearGradient(colors:[.green,.yellow,.red],startPoint:.leading,endPoint:.trailing)).frame(width:g.size.width).mask(alignment:.leading) { Rectangle().frame(width:g.size.width*CGFloat(min(1,max(0,(db+60)/60)))) } } }.frame(height:8)
 }
 }
 var prompter: some View { GeometryReader { geo in Text(script).font(.system(size: fontSize, weight: .medium)).foregroundColor(.white).multilineTextAlignment(.center).frame(width: geo.size.width).fixedSize(horizontal: false, vertical: true).scaleEffect(x: mirror ? -1 : 1, y: 1).offset(y: 45 - offset) }.frame(width: 420, height: 150).background(.black.opacity(0.65)).clipped().allowsHitTesting(false) }
 var prompterControls: some View { VStack { TextEditor(text: $script).font(.body).frame(height: 80).onChange(of: script) { _ in offset = 0 }; HStack { Button(playing ? "Pause" : "Play") { playing.toggle() }; Button("Reset") { offset = 0; playing = false }; Text("Speed"); Slider(value: $speed, in: 10...120); Text("Size"); Slider(value: $fontSize, in: 18...54); Toggle("Mirror", isOn: $mirror) } } }
 func guide(_ name:String, ratio:CGFloat,color:Color,w:CGFloat,h:CGFloat) -> some View { let width = min(w,h*ratio); let height = min(h,w/ratio); return ZStack(alignment:.topLeading) { Rectangle().strokeBorder(color,lineWidth:2); Text(name).font(.caption.bold()).padding(4).background(.black.opacity(0.7)).foregroundColor(color) }.frame(width:width,height:height).position(x:w/2,y:h/2) }
}

struct NativeReviewPlayer: NSViewRepresentable {
 let player: AVPlayer
 func makeNSView(context: Context) -> AVPlayerView {
 let view = AVPlayerView()
 view.controlsStyle = .inline
 view.player = player
 return view
 }
 func updateNSView(_ view: AVPlayerView, context: Context) {
 if view.player !== player { view.player = player }
 }
}

struct Review: View {
 let url: URL; @Environment(\.dismiss) var dismiss; @State var player = AVPlayer(); @State var start = 0.0; @State var end = 1.0; @State var duration = 1.0; @State var status = ""; @State var exporting = false
 var body: some View { VStack { NativeReviewPlayer(player:player).frame(width:640,height:360); Text("In: \(start,specifier:"%.2f") s"); Slider(value:$start,in:0...duration); Text("Out: \(end,specifier:"%.2f") s"); Slider(value:$end,in:0...duration); HStack { Button("Preview in point") { player.seek(to:CMTime(seconds:start,preferredTimescale:600)) }; Button("Export trimmed copy") { export() }.disabled(exporting || end <= start); Button("Done") { dismiss() }.disabled(exporting) }; Text(status) }.padding().onAppear { let asset = AVURLAsset(url:url); player.replaceCurrentItem(with:AVPlayerItem(asset:asset)); let d = asset.duration.seconds; if d.isFinite && d > 0 { duration = d; end = d } }.onDisappear { player.pause() } }
 func export() { let panel = NSSavePanel(); panel.nameFieldStringValue = "Trimmed-"+url.lastPathComponent; panel.allowedContentTypes = [.quickTimeMovie]; guard panel.runModal() == .OK, let dest = panel.url, dest != url else { return }; guard let exporter = AVAssetExportSession(asset:AVURLAsset(url:url),presetName:AVAssetExportPresetPassthrough) else { status = "Cannot export"; return }; exporter.outputURL = dest; exporter.outputFileType = .mov; exporter.timeRange = CMTimeRange(start:CMTime(seconds:start,preferredTimescale:600),duration:CMTime(seconds:end-start,preferredTimescale:600)); exporting = true; exporter.exportAsynchronously { DispatchQueue.main.async { exporting = false; status = exporter.status == .completed ? "Saved trimmed copy" : exporter.error?.localizedDescription ?? "Export failed" } } }
}
