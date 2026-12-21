import Foundation
import Vision

/// Recognises text on copied images (on this Mac, with Apple's Vision), so screenshots are searchable.
enum OCR {
    private static let queue = DispatchQueue(label: "dev.local.clipstack.ocr", qos: .utility)

    static func recognize(_ data: Data, completion: @escaping (String) -> Void) {
        queue.async {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.recognitionLanguages = ["ru-RU", "en-US"]
            let handler = VNImageRequestHandler(data: data, options: [:])
            try? handler.perform([req])
            let text = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Recognises one item and stores the result.
    static func process(_ item: ClipItem, store: HistoryStore) {
        guard item.kind == .image, item.ocrText == nil, let d = store.imageData(item) else { return }
        recognize(d) { store.setOCR(item, $0) }
    }
}
