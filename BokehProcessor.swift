import AVFoundation
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

@available(macOS 12.0, *)
final class BokehProcessor {
 private let lock = NSLock()
 private let request = VNGeneratePersonSegmentationRequest()
 private let context: CIContext
 private let previewRequest = VNGeneratePersonSegmentationRequest()
 private var previewMask: CIImage?
 private var previewFrame = 0
 private var previewSize = CGSize.zero
 init() {
 previewRequest.qualityLevel = .fast
 previewRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8
 request.qualityLevel = .balanced
 request.outputPixelFormat = kCVPixelFormatType_OneComponent8
 if let gpu = MTLCreateSystemDefaultDevice() { context = CIContext(mtlDevice:gpu) } else { context = CIContext() }
 }
 func image(_ input: CIImage, strength: Double, feather: Double) throws -> CIImage {
 lock.lock(); defer { lock.unlock() }
 let extent = input.extent
 let handler = VNImageRequestHandler(ciImage:input,options:[:])
 try handler.perform([request])
 guard let result = request.results?.first else { throw NSError(domain:"Frame Bokeh",code:1,userInfo:[NSLocalizedDescriptionKey:"Person mask unavailable"]) }
 let mask = CIImage(cvPixelBuffer:result.pixelBuffer)
 let scaled = mask.transformed(by:CGAffineTransform(scaleX:extent.width/mask.extent.width,y:extent.height/mask.extent.height)).transformed(by:CGAffineTransform(translationX:extent.minX,y:extent.minY))
 let soft = scaled.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:feather*extent.width/1920]).cropped(to:extent)
 let background = input.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:strength*extent.width/1920]).cropped(to:extent)
 let blend = CIFilter.blendWithMask()
 blend.inputImage=input; blend.backgroundImage=background; blend.maskImage=soft
 guard let output=blend.outputImage else { throw NSError(domain:"Frame Bokeh",code:2,userInfo:[NSLocalizedDescriptionKey:"Background blend failed"]) }
 return output.cropped(to:extent)
 }
 func preview(_ buffer:CVPixelBuffer,strength:Double,feather:Double) -> CGImage? {
 let original = CIImage(cvPixelBuffer:buffer)
 let scale = min(1.0,1280.0/original.extent.width)
 let input = original.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
 let extent = input.extent
 previewFrame += 1
 if previewMask == nil || previewSize != extent.size || previewFrame % 3 == 0 {
 let handler = VNImageRequestHandler(ciImage:input,options:[:])
 if (try? handler.perform([previewRequest])) != nil, let result = previewRequest.results?.first {
 let mask = CIImage(cvPixelBuffer:result.pixelBuffer)
 let scaled = mask.transformed(by:CGAffineTransform(scaleX:extent.width/mask.extent.width,y:extent.height/mask.extent.height))
 // Materialize the mask before the next Vision request can reuse its buffer.
 if let rendered = context.createCGImage(scaled,from:extent) { previewMask = CIImage(cgImage:rendered); previewSize = extent.size }
 }
 }
 guard let mask = previewMask, previewSize == extent.size else { return nil }
 let soft = mask.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:feather*extent.width/1920]).cropped(to:extent)
 let background = input.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:strength*extent.width/1920]).cropped(to:extent)
 let blend = CIFilter.blendWithMask()
 blend.inputImage=input; blend.backgroundImage=background; blend.maskImage=soft
 guard let output=blend.outputImage else { return nil }
 return context.createCGImage(output,from:extent)
 }
 func export(source:URL,destination:URL,strength:Double,feather:Double,completion:@escaping (Error?)->Void) {
 let asset=AVURLAsset(url:source)
 let composition=AVVideoComposition(asset:asset,applyingCIFiltersWithHandler:{ frame in
 do { let output=try self.image(frame.sourceImage,strength:strength,feather:feather); frame.finish(with:output,context:self.context) }
 catch { frame.finish(with:error) }
 })
 guard let exporter=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetHighestQuality) else { completion(NSError(domain:"Frame Bokeh",code:3,userInfo:[NSLocalizedDescriptionKey:"Cannot create export session"])); return }
 exporter.videoComposition=composition
 exporter.outputURL=destination; exporter.outputFileType = .mov
 exporter.exportAsynchronously {
 if exporter.status == .completed { completion(nil) }
 else { completion(exporter.error ?? NSError(domain:"Frame Bokeh",code:4,userInfo:[NSLocalizedDescriptionKey:"Background export failed"])) }
 }
 }
}
