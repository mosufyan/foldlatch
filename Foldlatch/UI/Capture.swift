import SwiftUI
import UniformTypeIdentifiers
import VisionKit

struct CameraView: UIViewControllerRepresentable {
    let done: (Result<URL, Error>) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController(); c.sourceType = .camera; c.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]; c.videoQuality = .typeHigh; c.delegate = context.coordinator
        #if DEBUG
        TestSupport.aim(c)
        #endif
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let p: CameraView; init(_ p: CameraView) { self.p = p }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let u = info[.mediaURL] as? URL { p.done(Result { try TemporaryCopy.make(u) }); try? FileManager.default.removeItem(at: u) }
            else if let i = info[.originalImage] as? UIImage, let d = i.heicData() ?? i.jpegData(compressionQuality: 0.95), case let ext = i.heicData() == nil ? "jpg" : "heic" { p.done(Result { try TemporaryCopy.write(d, "Photo.\(ext)") }) }
            p.dismiss()
        }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { p.dismiss() }
    }
}

struct ScannerView: UIViewControllerRepresentable {
    static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }
    let done: (Result<URL, Error>) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UIViewController { guard Self.isAvailable else { return UIViewController() }; let c = VNDocumentCameraViewController(); c.delegate = context.coordinator; return c }
    func updateUIViewController(_ c: UIViewController, context: Context) {}
    func makeCoordinator() -> C { C(self) }
    final class C: NSObject, VNDocumentCameraViewControllerDelegate {
        let p: ScannerView; init(_ p: ScannerView) { self.p = p }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let pdf = UIGraphicsPDFRenderer(bounds: .zero).pdfData { r in for i in 0..<scan.pageCount { autoreleasepool { let m = scan.imageOfPage(at: i), s = 1240 / max(m.size.width, 1), b = CGRect(x: 0, y: 0, width: 1240, height: m.size.height * s); r.beginPage(withBounds: b, pageInfo: [:]); m.draw(in: b) } } }
            if scan.pageCount > 0 { p.done(Result { try TemporaryCopy.write(pdf, "Scan.pdf") }) }
            p.dismiss()
        }
        func documentCameraViewControllerDidCancel(_ c: VNDocumentCameraViewController) { p.dismiss() }
        func documentCameraViewController(_ c: VNDocumentCameraViewController, didFailWithError e: Error) { p.done(.failure(e)); p.dismiss() }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]; let finished: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController { let c = UIActivityViewController(activityItems: urls, applicationActivities: nil); c.completionWithItemsHandler = { _, _, _, _ in finished() }; return c }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}
