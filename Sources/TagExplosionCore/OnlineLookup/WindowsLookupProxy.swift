import Foundation

/// Löst Windows-Systemproxys (WinHTTP / IE-Proxy-Einstellungen inkl. PAC/WPAD)
/// auf und überführt das Windows-Proxy-Format (`host:port`, `http=...;https=...`,
/// `socks=...`) in `CurlLookupProxy`-Routen. Die reine Parser-Logik ist
/// plattformneutral testbar.
enum WindowsLookupProxy {
    static func parseProxyList(_ raw: String, for scheme: String) -> [CurlLookupProxy] {
        let targetScheme = scheme.lowercased()
        let entries = raw
            .split(whereSeparator: { $0 == ";" || $0 == " " || $0 == "\t" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var schemeSpecific: [CurlLookupProxy] = []
        var socksFallbacks: [CurlLookupProxy] = []
        var generic: [CurlLookupProxy] = []

        for entry in entries {
            if let eq = entry.firstIndex(of: "="), !entry[..<eq].contains("://") {
                let key = entry[..<eq].lowercased()
                let value = String(entry[entry.index(after: eq)...])
                guard !value.isEmpty else { continue }
                if key == targetScheme {
                    schemeSpecific.append(CurlLookupProxy(address: normalizedAddress(value, defaultScheme: "http")))
                } else if key == "socks" {
                    socksFallbacks.append(CurlLookupProxy(address: normalizedAddress(value, defaultScheme: "socks5h")))
                }
            } else {
                generic.append(CurlLookupProxy(address: normalizedAddress(entry, defaultScheme: "http")))
            }
        }

        if !schemeSpecific.isEmpty { return schemeSpecific + socksFallbacks }
        if !generic.isEmpty { return generic + socksFallbacks }
        if !socksFallbacks.isEmpty { return socksFallbacks }
        return [CurlLookupProxy(address: "")]
    }

    private static func normalizedAddress(_ value: String, defaultScheme: String) -> String {
        if value.contains("://") { return value }
        return "\(defaultScheme)://\(value)"
    }

    static func hasExplicitEnvironmentProxy(for scheme: String, in environment: [String: String]) -> Bool {
        let lower = scheme.lowercased()
        var keys = ["ALL_PROXY"]
        if lower == "https" {
            keys.append("HTTPS_PROXY")
        } else if lower == "http" {
            keys.append("HTTP_PROXY")
        }
        return environment.contains { key, value in
            !value.isEmpty && keys.contains(key.uppercased())
        }
    }

    // WinHTTP kann PAC/WPAD synchron blockieren. Höchstens zwei solcher
    // Aufrufe dürfen nach Abbruch noch bis zum System-Timeout weiterlaufen.
    private static let slots = DispatchSemaphore(value: 2)
    private final class Pending<Value: Sendable>: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var result: Result<Value, Error>?
    }

    static func resolve<Value: Sendable>(isCancelled: @Sendable () -> Bool,
                                         operation: @escaping @Sendable () throws -> Value) throws -> Value {
        let pending = Pending<Value>()
        while slots.wait(timeout: .now() + .milliseconds(20)) == .timedOut {
            if isCancelled() { throw URLError(.cancelled) }
        }
        if isCancelled() {
            slots.signal()
            throw URLError(.cancelled)
        }
        DispatchQueue.global(qos: .utility).async {
            defer { slots.signal() }
            pending.result = Result { try operation() }
            pending.ready.signal()
        }
        while pending.ready.wait(timeout: .now() + .milliseconds(20)) == .timedOut {
            if isCancelled() { throw URLError(.cancelled) }
        }
        if isCancelled() { throw URLError(.cancelled) }
        return try pending.result!.get()
    }

    #if os(Windows)
    static func systemRoutes(for url: URL, isCancelled: @Sendable () -> Bool) throws -> [CurlLookupProxy] {
        if isCancelled() { throw URLError(.cancelled) }
        let scheme = url.scheme ?? "https"
        // Explizite Proxy-Umgebungsvariablen fuer das jeweilige Schema haben
        // Vorrang (libcurl wertet sie selbst aus).
        if hasExplicitEnvironmentProxy(for: scheme, in: ProcessInfo.processInfo.environment) {
            return [CurlLookupProxy(address: nil)]
        }
        let resolved = try resolve(isCancelled: isCancelled) { try WindowsPlatform.resolveSystemProxyRaw(for: url) }
        if resolved.isDirect || resolved.proxyList.isEmpty {
            return [CurlLookupProxy(address: "")]
        }
        return parseProxyList(resolved.proxyList, for: scheme)
    }
    #endif
}
