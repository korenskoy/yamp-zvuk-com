import Foundation
import Observation
import ZvukMusic

@Observable
@MainActor
final class LogStore {
    enum APISource: String {
        case zvuk = "Zvuk"
        case lastfm = "Last.fm"
    }

    struct Entry: Identifiable {
        let id = UUID()
        let timestamp: Date
        let method: String
        let url: String
        let statusCode: Int?
        let duration: TimeInterval
        let error: String?
        let bytesSent: Int
        let bytesReceived: Int
        let requestBody: String?
        let responseBody: String?
        let apiSource: APISource

        var isError: Bool { error != nil }
        var hasDetails: Bool { requestBody != nil || responseBody != nil }

        var operationName: String? {
            guard let body = requestBody,
                  let data = body.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let name = json["operationName"] as? String else { return nil }
            return name
        }

        var preview: String? {
            guard let body = responseBody, !body.isEmpty else { return nil }
            let clean = body.prefix(128).replacingOccurrences(of: "\n", with: " ")
            return body.count > 128 ? clean + "…" : String(clean)
        }

        var shortURL: String {
            if url.contains("graphql"), let op = operationName {
                return "GraphQL: \(op)"
            }
            if url.contains("graphql") {
                return "GraphQL"
            }
            return URL(string: url)?.lastPathComponent ?? url
        }
    }

    private(set) var entries: [Entry] = []
    var isVisible = false

    #if DEBUG
    var logsBodies = false {
        didSet { client?.logsBodies = logsBodies }
    }

    @ObservationIgnored private weak var client: ZvukClient?
    #endif

    private static let maxEntries = 500
    private let formatter: DateFormatter = {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "HH:mm:ss.SSS"
        return dateFormatter
    }()

    func attach(to client: ZvukClient?) {
        #if DEBUG
        if self.client !== client {
            self.client?.logsBodies = false
        }

        self.client = client
        client?.logsBodies = logsBodies
        #endif

        client?.onNetworkLog = { [weak self] log in
            Task { @MainActor in
                self?.append(log)
            }
        }
    }

    func clear() {
        entries.removeAll()
    }

    func formattedTime(_ date: Date) -> String {
        formatter.string(from: date)
    }

    func appendLocal(operation: String, error: any Error) {
        guard let appError = AppError.from(error) else { return }
        appendLocal(operation: operation, error: appError.userMessage)
    }

    /// Логирует локальную (не сетевую) ошибку сервиса — чтобы ошибки, не проходящие
    /// через транспорт zvuk-swift, не терялись молча (требование проекта).
    func appendLocal(source: APISource = .zvuk, operation: String, error: String) {
        let entry = Entry(
            timestamp: Date(),
            method: "LOCAL",
            url: operation,
            statusCode: nil,
            duration: 0,
            error: error,
            bytesSent: 0,
            bytesReceived: 0,
            requestBody: nil,
            responseBody: nil,
            apiSource: source
        )
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    func appendLastFM(method: String, url: String, statusCode: Int?, duration: TimeInterval, error: String?, requestBody: String? = nil) {
        let entry = Entry(
            timestamp: Date(),
            method: method,
            url: url,
            statusCode: statusCode,
            duration: duration,
            error: error,
            bytesSent: 0,
            bytesReceived: 0,
            requestBody: requestBody,
            responseBody: nil,
            apiSource: .lastfm
        )
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    private func append(_ log: NetworkLogEntry) {
        let entry = Entry(
            timestamp: log.timestamp,
            method: log.method,
            url: log.url,
            statusCode: log.statusCode,
            duration: log.duration,
            error: log.error.map { Self.networkErrorSummary($0, statusCode: log.statusCode) },
            bytesSent: log.bytesSent,
            bytesReceived: log.bytesReceived,
            requestBody: log.requestBody,
            responseBody: log.responseBody,
            apiSource: .zvuk
        )
        entries.append(entry)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    static func networkErrorSummary(_ error: String, statusCode: Int?) -> String {
        // Server error messages can contain user input or credentials.
        if statusCode == nil,
           let match = error.range(
               of: #"^GraphQL (?:[_A-Za-z][_0-9A-Za-z]*|<anonymous>) returned errors:"#,
               options: .regularExpression
           ) {
            return String(error[match].dropLast())
        }

        if let statusCode {
            let blocked = "Request blocked by Zvuk anti-bot protection (HTTP \(statusCode))"
            if error == blocked {
                return blocked
            }

            if error.hasPrefix(blocked),
               let match = error.range(of: #" \[x-sp-crid=[A-Za-z0-9_.:-]{1,128}\]$"#, options: .regularExpression) {
                return blocked + error[match]
            }

            return "HTTP \(statusCode)"
        }

        return "Network request failed"
    }
}
