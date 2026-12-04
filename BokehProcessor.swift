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
 init() {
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
 let input=CIImage(cvPixelBuffer:buffer)
 guard let output=try? image(input,strength:strength,feather:feather) else { return nil }
 return context.createCGImage(output,from:output.extent)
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
