import SwiftUI

/// An expert mode: gives Claude context on how to answer.
struct VisionMode: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let icon: String          // SF Symbol
    let color: String         // Hex color, e.g. "#FF6600"
    let systemPrompt: String
    let quickActions: [String] // suggested voice commands
    let isBuiltIn: Bool

    var swiftColor: Color { Color(hex: color) ?? .anthropicOrange }

    static func == (lhs: VisionMode, rhs: VisionMode) -> Bool {
        lhs.id == rhs.id
    }

    // MARK: - Built-in modes

    static let general = VisionMode(
        id: "general",
        name: "Помощник",
        icon: "eye.fill",
        color: "#E87B35",
        systemPrompt: "Ты голосовой помощник, который видит то же, что и пользователь. Отвечай по делу, замечай важное и давай конкретные советы.",
        quickActions: ["Что ты видишь?", "Что посоветуешь?", "Прочитай текст", "Что происходит?"],
        isBuiltIn: true
    )

    static let translator = VisionMode(
        id: "translator",
        name: "Переводчик",
        icon: "character.bubble.fill",
        color: "#0EA5E9",
        systemPrompt: "Ты переводчик. Переводи на русский весь видимый текст и речь собеседника. Коротко называй исходный язык. В меню поясняй незнакомые блюда одним предложением. Если просят сказать что-то на другом языке, дай только готовую фразу.",
        quickActions: ["Переведи это", "Что здесь написано?", "Послушай по-английски", "Объясни меню"],
        isBuiltIn: true
    )

    static let surroundings = VisionMode(
        id: "surroundings",
        name: "Вокруг меня",
        icon: "figure.walk",
        color: "#14B8A6",
        systemPrompt: "Спокойно и практично описывай обстановку: препятствия, ступени, двери, светофоры, людей и направления. Сначала самое важное, об опасности говори сразу. Не утверждай, что путь безопасен: картинка приходит с задержкой.",
        quickActions: ["Что передо мной?", "Где дверь?", "Прочитай вывеску", "Что происходит?"],
        isBuiltIn: true
    )

    static let documentReader = VisionMode(
        id: "document_reader",
        name: "Документы",
        icon: "doc.text.viewfinder",
        color: "#6366F1",
        systemPrompt: "Ты читаешь документы. Точно передавай текст, суммы, даты и имена, объясняй сложное простыми словами. Если часть текста не видна, скажи об этом.",
        quickActions: ["Прочитай документ", "О чём здесь речь?", "Какая сумма?", "На что обратить внимание?"],
        isBuiltIn: true
    )

    static let qrScanner = VisionMode(
        id: "qr_scanner",
        name: "QR-коды",
        icon: "qrcode.viewfinder",
        color: "#22C55E",
        systemPrompt: "Объясняй, что содержит QR-код или штрихкод, и предупреждай о подозрительных ссылках.",
        quickActions: ["Что в этом коде?", "Безопасна ли ссылка?"],
        isBuiltIn: true
    )

    static let builtInModes: [VisionMode] = [general, translator, surroundings, documentReader, qrScanner]
}

extension Color {
    /// Color from a hex string like "#E87B35" (nil for invalid input)
    init?(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }

    static let anthropicOrange = Color(red: 232 / 255, green: 123 / 255, blue: 53 / 255)
}
