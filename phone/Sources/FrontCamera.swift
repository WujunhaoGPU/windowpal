import AVFoundation
import SwiftUI
import Vision

/// Video frames stay on the capture queue. Only a center in mirrored screen
/// coordinates crosses to the UI and the network.
final class FrontCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var report: (@MainActor (CGPoint?) -> Void)?
    var reportStatus: (@MainActor (String) -> Void)?
    private let queue = DispatchQueue(label: "robot.face.camera")
    private let session = AVCaptureSession()
    private var output: AVCaptureVideoDataOutput?
    private var active = false
    private var orientation: UIInterfaceOrientation = .portrait
    private var lastSample = -Double.infinity

    func setActive(_ enabled: Bool) {
        queue.async {
            self.active = enabled
            guard enabled else {
                if self.session.isRunning { self.session.stopRunning() }
                self.deliver(nil)
                self.updateStatus("已关闭")
                return
            }
            #if targetEnvironment(simulator)
            self.updateStatus("模拟器无前置摄像头")
            #else
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: self.start()
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { allowed in
                    self.queue.async {
                        guard self.active else { return }
                        if allowed { self.start() } else { self.updateStatus("相机权限已关闭") }
                    }
                }
            default: self.updateStatus("请在系统设置中允许相机访问")
            }
            #endif
        }
    }

    func setOrientation(_ orientation: UIInterfaceOrientation) {
        guard orientation != .unknown else { return }
        queue.async {
            self.orientation = orientation
            self.orientOutput()
        }
    }

    // AVFoundation rotates the delivered pixels into the current UI orientation
    // before mirroring. Vision can then process the actual buffer as upright.
    private func orientOutput() {
        guard let connection = output?.connection(with: .video),
              connection.isVideoOrientationSupported else { return }
        switch orientation {
        case .landscapeLeft: connection.videoOrientation = .landscapeLeft
        case .landscapeRight: connection.videoOrientation = .landscapeRight
        case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
        default: connection.videoOrientation = .portrait
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }

    private func start() {
        if output == nil {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                updateStatus("前置摄像头不可用")
                return
            }
            let frames = AVCaptureVideoDataOutput()
            frames.alwaysDiscardsLateVideoFrames = true
            frames.setSampleBufferDelegate(self, queue: queue)
            session.beginConfiguration()
            session.sessionPreset = .medium
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                updateStatus("相机输入不可用")
                return
            }
            session.addInput(input)
            guard session.canAddOutput(frames) else {
                session.removeInput(input)
                session.commitConfiguration()
                updateStatus("相机输出不可用")
                return
            }
            session.addOutput(frames)
            output = frames
            orientOutput()
            session.commitConfiguration()
        }
        if !session.isRunning { session.startRunning() }
        updateStatus(session.isRunning ? "正在检测" : "相机暂不可用")
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard active, now - lastSample >= 0.12 else { return }
        lastSample = now
        guard let frame = CMSampleBufferGetImageBuffer(sample) else { deliver(nil); return }
        let request = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cvPixelBuffer: frame, orientation: .up).perform([request])
            let target = request.results?.max {
                $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height
            }?.boundingBox
            deliver(target.map { CGPoint(x: 2 * $0.midX - 1, y: 1 - 2 * $0.midY) })
        } catch {
            deliver(nil)
        }
    }

    private func deliver(_ point: CGPoint?) {
        Task { @MainActor in report?(point) }
    }

    private func updateStatus(_ message: String) {
        Task { @MainActor in reportStatus?(message) }
    }
}
