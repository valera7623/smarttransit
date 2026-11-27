import ActivityKit
import Foundation

/// Общие поля Live Activity. Файл собирается и в приложение, и в расширение виджета.
@available(iOS 16.2, *)
struct TripActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
    }

    var name: String
}
