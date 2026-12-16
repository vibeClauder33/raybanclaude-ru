import Foundation
import UIKit

/// Spoken switches for the live modes – the PC has the same list for speech recognized by Whisper (lib/hear.ts).
enum LiveCommand: Equatable {
    case together
    case translate(ListenLanguage?)
    case stop

    private static let maxWords = 10
    private static let stopStems = ["хватит", "стоп", "перестань", "прекрати", "останови", "выключи", "закончи"]
    private static let startWords: Set<String> = ["слушай", "послушай", "слушаем", "включи", "начни", "начинай"]

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е")
            .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    static func parse(_ text: String, isLive: Bool) -> LiveCommand? {
        let words = words(text)
        guard !words.isEmpty, words.count <= maxWords else { return nil }
        func has(_ stems: [String]) -> Bool {
            words.contains { word in stems.contains { word.hasPrefix($0) } }
        }
        // "переводи" (keep going) starts interpretation, "переведи это" is a single question
        let translating = has(["перевод"])
        if has(stopStems) {
            let meant = translating || has(["смотре", "слуша"]) || words.count <= 2
            return isLive && meant ? .stop : nil
        }
        if has(["смотр"]), words.contains("вместе") { return .together }
        if translating, words.first == "переводи" || words.contains(where: { startWords.contains($0) }) {
            let language = ListenLanguage.all.first { language in words.contains { $0.hasPrefix(language.stem) } }
            return .translate(language)
        }
        return nil
    }
}

/// Requests that are clear without "Эй, Клод": "Что это?", "Объясни, что передо мной", "Посмотри туда".
/// Only at the beginning of an utterance – in the middle of a conversation they mean somebody else.
enum NaturalRequest {
    private static let maxWords = 14
    private static let fillers: Set<String> = ["а", "ну", "так", "и", "вот", "слушай", "смотри", "пожалуйста", "окей", "хорошо"]
    private static let openings: [[String]] = [
        ["что", "это"], ["кто", "это"], ["что", "за"], ["что", "ты", "видишь"], ["ты", "видишь"], ["что", "передо"],
        ["что", "здесь"], ["что", "тут"], ["что", "там"], ["что", "написано"], ["что", "происходит"], ["где", "я"],
        ["как", "это", "работает"], ["сколько", "это"], ["сколько", "стоит"], ["объясни"], ["опиши"], ["посмотри"],
        ["глянь"], ["взгляни"], ["прочитай"], ["прочти"], ["переведи"], ["подскажи"], ["расскажи"], ["скажи", "что"],
        ["скажи", "мне"],
    ]

    static func matches(_ text: String) -> Bool {
        let words = Array(LiveCommand.words(text).drop { fillers.contains($0) })
        guard !words.isEmpty, words.count <= maxWords else { return false }
        return openings.contains { words.starts(with: $0) }
    }
}

/// Decides when a picture is worth sending: small version for Claude and a rough fingerprint to notice changes.
enum LiveFrame {
    private static let side = 16
    private static let maxEdge: CGFloat = 768
    /// Average difference (0–255) from which the scene counts as changed
    private static let changeThreshold = 12

    static func fingerprint(_ jpeg: Data) -> [Int]? {
        guard let image = UIImage(data: jpeg)?.cgImage else { return nil }
        let side = side
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        // Without the overall brightness: auto exposure is not a new scene
        let mean = pixels.reduce(0) { $0 + Int($1) } / pixels.count
        return pixels.map { Int($0) - mean }
    }

    static func hasChanged(_ new: [Int], from old: [Int]) -> Bool {
        guard new.count == old.count, !new.isEmpty else { return true }
        var total = 0
        for (a, b) in zip(new, old) { total += abs(a - b) }
        return total / new.count >= changeThreshold
    }

    static func shrink(_ jpeg: Data) -> Data? {
        guard let image = UIImage(data: jpeg) else { return nil }
        let scale = min(1, maxEdge / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.65) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
