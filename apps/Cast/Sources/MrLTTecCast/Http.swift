import Foundation

enum Http {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForResource = 20
        return URLSession(configuration: c)
    }()

    struct Answer {
        let status: Int
        let text: String
        var headers: [AnyHashable: Any] = [:]
        func header(_ name: String) -> String? {
            headers.first { ($0.key as? String)?.caseInsensitiveCompare(name) == .orderedSame }?.value as? String
        }
    }

    /// Returns whatever the device answers, error statuses included. Throws only when it can't be reached.
    static func call(_ url: String, method: String = "GET", body: String? = nil, headers: [String: String] = [:], timeout: Double = 5) async throws -> Answer {
        guard let u = URL(string: url) else { throw AppError("Bad address.") }
        var r = URLRequest(url: u, timeoutInterval: timeout)
        r.httpMethod = method
        r.httpBody = body.map { Data($0.utf8) }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        do {
            let (data, resp) = try await session.data(for: r)
            let h = resp as? HTTPURLResponse
            return Answer(status: h?.statusCode ?? 0, text: String(decoding: data, as: UTF8.self), headers: h?.allHeaderFields ?? [:])
        } catch let e as URLError where e.code == .timedOut {
            throw AppError("The TV didn't answer in time.")
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AppError("Couldn't reach the TV (\(error.localizedDescription)).")
        }
    }
}
