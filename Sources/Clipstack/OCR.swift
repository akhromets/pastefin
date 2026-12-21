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
        guard item.kind == .image, item.ocrText == nil, pending.insert(item.id).inserted else { return }
        jobs.append((item, store))
        if jobs.count == 1 { next() }
    }

    // Keep only references waiting on the main thread. Load the next image after Vision finishes.
    private static var jobs: [(ClipItem, HistoryStore)] = []
    private static var pending = Set<UUID>()

    private static func next() {
        while let (item, store) = jobs.first {
            if store.items.contains(where: { $0 === item }), let data = store.imageData(item) {
                recognize(data) { text in
                    store.setOCR(item, ClipItem.sensitiveText(text) ? "" : text)
                    pending.remove(item.id)
                    jobs.removeFirst()
                    next()
                }
                return
            }
            pending.remove(item.id)
            jobs.removeFirst()
        }
    }
}
