// Silent, application-only recording. Launch this first, then start the
// ExperienceCheck test bundle. Redirect stdout to NAME.csv, stderr to NAME.rec.
// The output path must be new. No desktop, audio or unrelated apps are included.
import AppKit
import AVFoundation
import ScreenCaptureKit
final class Sink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label:"BiliSwift.validation")
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    var start = CMTime.invalid
    var count = 0
    var skipped = 0
    init(_ url: URL, _ w:Int, _ h:Int) throws {
        writer = try AVAssetWriter(outputURL:url,fileType:.mov)
        input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey: AVVideoCodecType.h264,AVVideoWidthKey:w,AVVideoHeightKey:h, AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:17000000, AVVideoExpectedSourceFrameRateKey:120,AVVideoAllowFrameReorderingKey:false]])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw CaptureError.unsupportedOutput }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CaptureError.unsupportedOutput }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, sample.imageBuffer != nil else {return}
        if let a = CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],let state=a.first?[.status] as? Int,state != SCFrameStatus.complete.rawValue {return}
        let t=sample.presentationTimeStamp
        if !start.isValid { start=t;writer.startSession(atSourceTime:t); FileHandle.standardError.write(Data("Epoch \(t.seconds)\n".utf8)) }
        if input.isReadyForMoreMediaData && input.append(sample) {print("\(count),\((t-start).seconds)");count += 1}
        else {skipped += 1}
    }
}
enum CaptureError: Error {
    case invalidArguments, fileExists, missingWindow, unsupportedOutput, incompleteCapture
}

@main struct Verify {
    static func main() async throws {
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool != true else {
            FileHandle.standardError.write(Data("Recording needs an awake, unlocked desktop.\n".utf8))
            exit(2)
        }
        _ = NSApplication.shared
        let args = CommandLine.arguments
        guard args.count == 3, let duration = Double(args[2]), duration.isFinite, duration > 0
            else { throw CaptureError.invalidArguments }
        guard !FileManager.default.fileExists(atPath: args[1]) else { throw CaptureError.fileExists }
        var app: SCRunningApplication?
        var display: SCDisplay?
        for _ in 0..<480 {
            let list=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            if let win=list.windows.first(where: { $0.owningApplication?.bundleIdentifier == "com.biliswift.experiencecheck" && $0.frame.width>460 && $0.windowLayer==0 }) {
                app=win.owningApplication
                display=list.displays.first { $0.frame.intersects(win.frame) }
                break
            }
            try await Task.sleep(for:.milliseconds(120))
        }
        guard let app, let display else { throw CaptureError.missingWindow }
        let c=SCStreamConfiguration()
        let w=Int(display.frame.width)/2*2,h=Int(display.frame.height)/2*2
        c.width=w;c.height=h;c.capturesAudio=false;c.showsCursor=false;c.queueDepth=7
        c.minimumFrameInterval=CMTime(value:1,timescale:120)
        c.pixelFormat=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let target=try Sink(URL(fileURLWithPath:args[1]),w,h)
        let filter=SCContentFilter(display:display,including:[app],exceptingWindows:[])
        let stream=SCStream(filter:filter,configuration:c,delegate:target)
        try stream.addStreamOutput(target,type:.screen,sampleHandlerQueue:target.queue)
        try await stream.startCapture()
        FileHandle.standardError.write(Data("Recording \(app.processID) \(w)x\(h)\n".utf8))
        try await Task.sleep(for:.seconds(duration))
        try? await stream.stopCapture()
        target.queue.sync {target.input.markAsFinished()}
        await target.writer.finishWriting()
        FileHandle.standardError.write(Data("Frames \(target.count) skips \(target.skipped) \(String(describing:target.writer.error))\n".utf8))
        guard target.writer.status == .completed, target.count > 0, target.skipped == 0
            else { throw CaptureError.incompleteCapture }
    }
}
