import ActivityKit
import AVFoundation
import CoreMotion
import UIKit

/// Notices the phone being turned onto its face.
@MainActor final class FaceDownMonitor {
    private let manager = CMMotionManager(); private var flip = FlipDetector()
    func start(when on: Bool, _ action: @escaping @MainActor () -> Void) {
        guard on, manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 0.1
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            MainActor.assumeIsolated { if let self, let m, self.flip.turned(z: m.gravity.z, at: m.timestamp) { action() } }
        }
    }
    func stop() { manager.stopDeviceMotionUpdates(); flip = FlipDetector() }
}

/// Takes one front-camera picture after a wrong PIN, if the owner turned that on and allowed the camera.
enum AttemptCamera {
    /// The photo, or why there isn't one.
    static func capture() async -> (Data?, String?) {
        #if DEBUG
        // The simulator has no front camera, so the walkthrough asks for a stand-in picture.
        if ProcessInfo.processInfo.arguments.contains("-attemptphoto") { return (UIGraphicsImageRenderer(size: .init(width: 900, height: 1200)).jpegData(withCompressionQuality: 0.8) { c in UIColor.systemTeal.setFill(); c.fill(.init(x: 0, y: 0, width: 900, height: 1200)); UIColor.white.setFill(); c.cgContext.fillEllipse(in: .init(x: 250, y: 300, width: 400, height: 500)) }, nil) }
        #endif
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined: return (nil, "No photo: Foldlatch hasn’t been allowed to use the camera yet.")
        default: return (nil, "No photo: the camera is turned off for Foldlatch in the iPhone’s Settings.")
        }
        guard let cam = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front), let input = try? AVCaptureDeviceInput(device: cam) else { return (nil, "No photo: the front camera wasn’t available.") }
        let s = AVCaptureSession(), out = AVCapturePhotoOutput(); s.sessionPreset = .photo
        guard s.canAddInput(input), s.canAddOutput(out) else { return (nil, "No photo: the camera was in use.") }
        s.addInput(input); s.addOutput(out)
        let shot = Shot()
        return await Task.detached {
            s.startRunning(); defer { s.stopRunning() }
            // A camera that has just started sees a dark, blurred frame. Wait for the light to settle, a second and a half at most.
            for _ in 0..<15 { try? await Task.sleep(for: .milliseconds(100)); if s.isRunning, out.connection(with: .video)?.isActive == true, !cam.isAdjustingExposure, !cam.isAdjustingFocus { break } }
            guard s.isRunning else { return (nil, "No photo: the camera was in use.") }
            var d = await shot.take(out); if d == nil { try? await Task.sleep(for: .milliseconds(300)); d = await shot.take(out) }
            guard let d, let p = await MediaTools.work({ MediaTools.downsample(d, max: 1600).flatMap { MediaTools.encode($0, quality: 0.8) } }) else { return (nil, "No photo: the camera didn’t answer in time.") }
            return (p, nil)
        }.value
    }
    private final class Shot: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
        private var done: CheckedContinuation<Data?, Never>?
        private let lock = NSLock()
        func take(_ o: AVCapturePhotoOutput) async -> Data? {
            await withCheckedContinuation { k in
                lock.withLock { done = k }; o.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
                // Never wait for ever: the attempt is logged with or without a photo.
                DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [weak self] in self?.finish(nil) }
            }
        }
        private func finish(_ d: Data?) { lock.withLock { let k = done; done = nil; return k }?.resume(returning: d) }
        func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto p: AVCapturePhoto, error: Error?) { finish(error == nil ? p.fileDataRepresentation() : nil) }
    }
}

/// The Dynamic Island shows only that the vault is open, closing, or busy. Never names, counts of items held, or pictures.
@MainActor enum LiveStatus {
    private static var current: Activity<VaultActivity>?
    static func start(_ s: VaultActivity.State) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if current != nil { update(s); return }
        current = try? Activity.request(attributes: VaultActivity(), content: .init(state: .init(state: s), staleDate: nil))
    }
    static func update(_ s: VaultActivity.State) { guard let a = current else { return }; Task { await a.update(.init(state: .init(state: s), staleDate: nil)) } }
    static func end() {
        current = nil
        Task { for a in Activity<VaultActivity>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}

/// Covers the app in the app switcher and during screen recording, above any sheet or picker.
@MainActor final class PrivacyShield {
    static let shared = PrivacyShield(); private var window: UIWindow?
    func set(_ on: Bool) {
        guard on else { window?.isHidden = true; window = nil; return }
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let w = UIWindow(windowScene: scene); w.windowLevel = .alert + 1
        let c = UIHostingControllerFactory.shield(); w.rootViewController = c; w.isHidden = false; window = w
    }
}
