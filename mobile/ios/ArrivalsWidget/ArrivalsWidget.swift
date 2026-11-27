import ActivityKit
import SwiftUI
import WidgetKit

private let appGroup = "group.ru.smarttransit.smartTransit"

/// Виджет читает последний текст из приложения и сам перезапрашивает прибытия.
/// Timeline просит систему повторить это примерно через 15 минут, даже если приложение закрыто.
struct ArrivalsWidget: Widget {
    let kind = "ArrivalsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ArrivalProvider()) { entry in
            ArrivalView(entry: entry)
        }
        .configurationDisplayName("Прибытия SmartTransit")
        .description("Ближайшие прибытия избранных остановок.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ArrivalEntry: TimelineEntry {
    let date: Date
    let title: String
    let body: String
}

struct ArrivalProvider: TimelineProvider {
    func placeholder(in context: Context) -> ArrivalEntry {
        ArrivalEntry(date: Date(), title: "SmartTransit", body: "Ближайшие прибытия появятся здесь")
    }

    func getSnapshot(in context: Context, completion: @escaping (ArrivalEntry) -> Void) {
        let stored = BoardStore.read()
        completion(ArrivalEntry(date: Date(), title: stored.title, body: stored.body))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ArrivalEntry>) -> Void) {
        Task {
            let loaded = await BoardStore.refresh()
            let entry = ArrivalEntry(date: Date(), title: loaded.title, body: loaded.body)
            let next = Date().addingTimeInterval(15 * 60)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

struct ArrivalView: View {
    var entry: ArrivalEntry

    var body: some View {
        ZStack {
            Color(red: 0.11, green: 0.14, blue: 0.19)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(entry.body)
                    .font(.body)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(12)
            .foregroundStyle(Color(red: 0.96, green: 0.97, blue: 0.98))
        }
    }
}

private struct BoardText {
    var title: String
    var body: String
}

private struct StopRef: Decodable {
    let id: Int
    let name: String
}

private struct ArrivalPayload: Decodable {
    let route_short_name: String?
    let eta_seconds: Int?
}

enum BoardStore {
    static func read() -> BoardText {
        let defaults = UserDefaults(suiteName: appGroup)
        return BoardText(
            title: defaults?.string(forKey: "widget_title") ?? "SmartTransit",
            body: defaults?.string(forKey: "widget_body") ?? "Откройте приложение, чтобы увидеть прибытия"
        )
    }

    static func refresh() async -> BoardText {
        let fallback = read()
        let defaults = UserDefaults(suiteName: appGroup)
        guard
            let base = defaults?.string(forKey: "widget_api_base"),
            let raw = defaults?.string(forKey: "widget_stops"),
            let data = raw.data(using: .utf8),
            let stops = try? JSONDecoder().decode([StopRef].self, from: data),
            !stops.isEmpty
        else {
            return fallback
        }
        let city = defaults?.string(forKey: "widget_city") ?? "spb"
        var lines: [String] = []
        for stop in stops.prefix(3) {
            lines.append(await line(base: base, city: city, stop: stop) ?? stop.name)
        }
        let body = lines.isEmpty ? fallback.body : lines.joined(separator: "\n")
        return BoardText(title: "Ближайшие прибытия", body: body)
    }

    private static func line(base: String, city: String, stop: StopRef) async -> String? {
        guard let url = URL(string: "\(base)/api/v1/stops/\(stop.id)/arrivals?mode=mixed") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue(city, forHTTPHeaderField: "X-City")
        request.timeoutInterval = 8
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return "\(stop.name): нет связи"
            }
            let arrivals = try JSONDecoder().decode([ArrivalPayload].self, from: data)
            let preview = arrivals.filter { $0.eta_seconds != nil }.prefix(2)
            if preview.isEmpty { return stop.name }
            let times = preview.map { "\($0.route_short_name ?? "") \(minutes($0.eta_seconds))" }.joined(separator: ", ")
            return "\(stop.name): \(times)"
        } catch {
            return "\(stop.name): нет связи"
        }
    }

    private static func minutes(_ seconds: Int?) -> String {
        guard let seconds else { return "нет прогноза" }
        if seconds < 60 { return "менее минуты" }
        return "\(Int((Double(seconds) / 60).rounded())) мин"
    }
}

struct TripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TripActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 4) {
                Text(context.state.title).font(.headline)
                Text(context.state.detail).font(.subheadline)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.12, green: 0.16, blue: 0.22))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(context.state.title).font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.detail)
                }
            } compactLeading: {
                Text("ST")
            } compactTrailing: {
                Text(context.state.title).lineLimit(1)
            } minimal: {
                Text("ST")
            }
        }
    }
}

@main
struct ArrivalsWidgetBundle: WidgetBundle {
    var body: some Widget {
        ArrivalsWidget()
        TripLiveActivity()
    }
}
