// Kestrel - run LLMs locally on Intel Macs with AMD GPUs
// Copyright (C) 2026 Northlatch Labs <opensource@northlatchlabs.com>
// SPDX-License-Identifier: GPL-3.0-or-later

import Darwin
import Foundation
import os

enum ChatWebTools {
    static let maxCallsPerMinute = 20
    static let fetchMaxBytes = 1_048_576 // 1 MiB
    static let defaultFetchMaxChars = 12_000
    static let requestTimeoutSeconds: TimeInterval = 15

    private static let rateWindow = OSAllocatedUnfairLock<[Date]>(initialState: [])

    static func checkAndRecordRateLimit(now: Date = Date()) -> String? {
        rateWindow.withLock { timestamps in
            let cutoff = now.addingTimeInterval(-60)
            timestamps.removeAll { $0 < cutoff }
            if timestamps.count >= maxCallsPerMinute {
                return "Web tool rate limit reached (\(maxCallsPerMinute) calls per minute). Wait briefly and try again."
            }
            timestamps.append(now)
            return nil
        }
    }

    // MARK: - SSRF & URL Validation

    /// Validates that `url` is a public `http`/`https` endpoint and does not
    /// target loopback, private, link-local, metadata, or internal hosts.
    static func validatePublicHTTPURL(
        _ url: URL,
        resolveHost: ((String) -> [String])? = nil
    ) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "Only http:// and https:// URLs are allowed."
        }
        guard let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            return "URL must include a valid host."
        }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal") {
            return "Blocked private or local host: \(rawHost)"
        }
        if isDisallowedIPAddress(host) {
            return "Blocked non-public IP address: \(rawHost)"
        }
        let resolver = resolveHost ?? defaultResolveHost
        let resolved = resolver(host)
        for addr in resolved where isDisallowedIPAddress(addr) {
            return "Blocked host resolving to non-public IP (\(addr)): \(rawHost)"
        }
        return nil
    }

    static func defaultResolveHost(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let head = result else {
            return []
        }
        defer { freeaddrinfo(head) }

        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let node = cursor {
            if let sa = node.pointee.ai_addr {
                if sa.pointee.sa_family == sa_family_t(AF_INET) {
                    var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                    var buf = [UInt8](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        addresses.append(String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self))
                    }
                } else if sa.pointee.sa_family == sa_family_t(AF_INET6) {
                    var addr = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                    var buf = [UInt8](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    if inet_ntop(AF_INET6, &addr, &buf, socklen_t(INET6_ADDRSTRLEN)) != nil {
                        addresses.append(String(decoding: buf.prefix(while: { $0 != 0 }), as: UTF8.self))
                    }
                }
            }
            cursor = node.pointee.ai_next
        }
        return addresses
    }

    static func isDisallowedIPAddress(_ raw: String) -> Bool {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        if let zoneIndex = trimmed.firstIndex(of: "%") {
            let zoneHost = String(trimmed[..<zoneIndex])
            var v6 = in6_addr()
            if inet_pton(AF_INET6, zoneHost, &v6) == 1 {
                return true
            }
        }
        var v4 = in_addr()
        if inet_pton(AF_INET, trimmed, &v4) == 1 {
            let ip = UInt32(bigEndian: v4.s_addr)
            return isDisallowedIPv4(ip)
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, trimmed, &v6) == 1 {
            return isDisallowedIPv6(v6)
        }
        return false
    }

    private static func isDisallowedIPv4(_ ip: UInt32) -> Bool {
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF
        let b2 = (ip >> 8) & 0xFF
        if b0 == 0 { return true }                          // 0.0.0.0/8
        if b0 == 10 { return true }                         // 10.0.0.0/8
        if b0 == 100 && (b1 & 0xC0) == 64 { return true }   // 100.64.0.0/10 (CGNAT)
        if b0 == 127 { return true }                        // 127.0.0.0/8
        if b0 == 169 && b1 == 254 { return true }           // 169.254.0.0/16 (link-local / metadata)
        if b0 == 172 && (b1 & 0xF0) == 16 { return true }   // 172.16.0.0/12
        if b0 == 192 && b1 == 0 && b2 == 0 { return true }  // 192.0.0.0/24
        if b0 == 192 && b1 == 0 && b2 == 2 { return true }  // 192.0.2.0/24 (TEST-NET-1)
        if b0 == 192 && b1 == 168 { return true }           // 192.168.0.0/16
        if b0 == 198 && (b1 & 0xFE) == 18 { return true }   // 198.18.0.0/15 (benchmark)
        if b0 >= 224 { return true }                        // multicast & reserved
        return false
    }

    private static func isDisallowedIPv6(_ addr: in6_addr) -> Bool {
        let bytes = withUnsafeBytes(of: addr) { Array($0) }
        guard bytes.count == 16 else { return true }
        if bytes.allSatisfy({ $0 == 0 }) { return true } // ::
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true } // ::1
        if bytes[0] == 0xFF { return true } // ff00::/8 multicast
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true } // fe80::/10 link-local
        if (bytes[0] & 0xFE) == 0xFC { return true } // fc00::/7 unique local
        // ::ffff:0:0/96 IPv4-mapped
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isDisallowedIPv4(v4)
        }
        // ::/96 IPv4-compatible
        if bytes[0..<12].allSatisfy({ $0 == 0 }) {
            let v4 = (UInt32(bytes[12]) << 24) | (UInt32(bytes[13]) << 16) | (UInt32(bytes[14]) << 8) | UInt32(bytes[15])
            return isDisallowedIPv4(v4)
        }
        // 2002::/16 6to4
        if bytes[0] == 0x20 && bytes[1] == 0x02 {
            let v4 = (UInt32(bytes[2]) << 24) | (UInt32(bytes[3]) << 16) | (UInt32(bytes[4]) << 8) | UInt32(bytes[5])
            return isDisallowedIPv4(v4)
        }
        return false
    }

    // MARK: - HTTP Fetching with Redirect Guard

    private final class RedirectGuardDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock<String?>(initialState: nil)

        var blockedReason: String? { lock.withLock { $0 } }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let target = request.url else {
                lock.withLock { $0 = "Redirect had an empty URL." }
                completionHandler(nil)
                return
            }
            if let reason = ChatWebTools.validatePublicHTTPURL(target) {
                lock.withLock { $0 = reason }
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }

    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static func performGET(url: URL, accept: String) async throws -> (data: Data, response: HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeoutSeconds
        config.timeoutIntervalForResource = requestTimeoutSeconds * 2
        config.httpCookieStorage = nil
        config.urlCache = nil

        let delegate = RedirectGuardDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = requestTimeoutSeconds
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (bytes, response) = try await session.bytes(for: request)
        if let blocked = delegate.blockedReason {
            throw NSError(domain: "ChatWebTools", code: 403,
                          userInfo: [NSLocalizedDescriptionKey: blocked])
        }
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "ChatWebTools", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Invalid HTTP response."])
        }
        var data = Data()
        data.reserveCapacity(min(fetchMaxBytes, 65_536))
        for try await byte in bytes {
            data.append(byte)
            if data.count >= fetchMaxBytes { break }
        }
        return (data, http)
    }

    // MARK: - Search

    struct SearchHit: Equatable {
        let title: String
        let url: String
        let snippet: String
    }

    static func executeSearch(arguments: [String: Any]) async -> ToolExecutionResult {
        guard let rawQuery = (arguments["query"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawQuery.isEmpty else {
            return ToolExecutionResult(content: "Missing required 'query' string.", isError: true)
        }
        if let limitError = checkAndRecordRateLimit() {
            return ToolExecutionResult(content: limitError, isError: true)
        }
        let maxResults = min(10, max(1, (arguments["max_results"] as? NSNumber)?.intValue ?? 5))
        let domain = (arguments["domain"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuery: String
        if let domain, !domain.isEmpty {
            effectiveQuery = rawQuery.localizedCaseInsensitiveContains("site:")
                ? rawQuery
                : "\(rawQuery) site:\(domain)"
        } else {
            effectiveQuery = rawQuery
        }

        var hits: [SearchHit] = []
        var lastError: String?

        if var comps = URLComponents(string: "https://html.duckduckgo.com/html/") {
            comps.queryItems = [URLQueryItem(name: "q", value: effectiveQuery)]
            if let url = comps.url {
                do {
                    let (data, http) = try await performGET(url: url, accept: "text/html,application/xhtml+xml")
                    let html = decodeText(data: data, response: http)
                    if (200..<300).contains(http.statusCode), !looksLikeBotChallenge(html) {
                        hits = parseDuckDuckGoHTML(html, maxResults: maxResults)
                    } else {
                        lastError = "Search endpoint returned HTTP \(http.statusCode)."
                    }
                } catch {
                    lastError = error.localizedDescription
                }
            }
        }

        if hits.isEmpty, var comps = URLComponents(string: "https://lite.duckduckgo.com/lite/") {
            comps.queryItems = [URLQueryItem(name: "q", value: effectiveQuery)]
            if let url = comps.url {
                do {
                    let (data, http) = try await performGET(url: url, accept: "text/html,application/xhtml+xml")
                    let html = decodeText(data: data, response: http)
                    if (200..<300).contains(http.statusCode), !looksLikeBotChallenge(html) {
                        hits = parseDuckDuckGoLiteHTML(html, maxResults: maxResults)
                    } else if lastError == nil {
                        lastError = "Search fallback returned HTTP \(http.statusCode)."
                    }
                } catch {
                    if lastError == nil { lastError = error.localizedDescription }
                }
            }
        }

        if hits.isEmpty, var comps = URLComponents(string: "https://en.wikipedia.org/w/api.php") {
            comps.queryItems = [
                URLQueryItem(name: "action", value: "query"),
                URLQueryItem(name: "list", value: "search"),
                URLQueryItem(name: "srsearch", value: effectiveQuery),
                URLQueryItem(name: "srlimit", value: String(maxResults)),
                URLQueryItem(name: "format", value: "json"),
            ]
            if let url = comps.url {
                do {
                    let (data, http) = try await performGET(url: url, accept: "application/json")
                    if (200..<300).contains(http.statusCode) {
                        hits = parseWikipediaSearchJSON(data, maxResults: maxResults)
                    }
                } catch {
                    if lastError == nil { lastError = error.localizedDescription }
                }
            }
        }

        if hits.isEmpty, let lastError {
            return ToolExecutionResult(content: "Web search failed: \(lastError)", isError: true)
        }

        let payload: [String: Any] = [
            "query": effectiveQuery,
            "count": hits.count,
            "results": hits.map { hit in
                ["title": hit.title, "url": hit.url, "snippet": hit.snippet]
            },
        ]
        return encodeJSONResult(payload)
    }

    static func parseDuckDuckGoHTML(_ html: String, maxResults: Int = 5) -> [SearchHit] {
        guard let anchorRegex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*class="[^"]*\bresult__a\b[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ),
        let snippetRegex = try? NSRegularExpression(
            pattern: #"class="[^"]*\bresult__snippet\b[^"]*"[^>]*>(.*?)</(?:a|div|span)>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return [] }

        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)
        let anchors = anchorRegex.matches(in: html, range: fullRange)
        let snippets = snippetRegex.matches(in: html, range: fullRange)

        var hits: [SearchHit] = []
        for (idx, match) in anchors.enumerated() {
            if hits.count >= maxResults { break }
            let rawHref = decodeHTMLEntities(nsHTML.substring(with: match.range(at: 1)))
            let url = unwrapDuckDuckGoURL(rawHref)
            guard !url.isEmpty else { continue }
            let title = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(nsHTML.substring(with: match.range(at: 2)))))
            let nextAnchorLoc = idx + 1 < anchors.count ? anchors[idx + 1].range.location : nsHTML.length
            let snippetMatch = snippets.first {
                $0.range.location > match.range.location && $0.range.location < nextAnchorLoc
            }
            let snippet = snippetMatch.map {
                collapseWhitespace(stripHTMLTags(decodeHTMLEntities(nsHTML.substring(with: $0.range(at: 1)))))
            } ?? ""
            hits.append(SearchHit(title: title, url: url, snippet: snippet))
        }
        return hits
    }

    static func parseDuckDuckGoLiteHTML(_ html: String, maxResults: Int = 5) -> [SearchHit] {
        guard let anchorRegex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*class=['"][^'"]*\bresult-link\b[^'"]*['"][^>]*href=['"]([^'"]+)['"][^>]*>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ),
        let snippetRegex = try? NSRegularExpression(
            pattern: #"<td\b[^>]*class=['"][^'"]*\bresult-snippet\b[^'"]*['"][^>]*>(.*?)</td>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return [] }

        let nsHTML = html as NSString
        let fullRange = NSRange(location: 0, length: nsHTML.length)
        let anchors = anchorRegex.matches(in: html, range: fullRange)
        let snippets = snippetRegex.matches(in: html, range: fullRange)

        var hits: [SearchHit] = []
        for (idx, match) in anchors.enumerated() {
            if hits.count >= maxResults { break }
            let rawHref = decodeHTMLEntities(nsHTML.substring(with: match.range(at: 1)))
            let url = unwrapDuckDuckGoURL(rawHref)
            guard !url.isEmpty else { continue }
            let title = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(nsHTML.substring(with: match.range(at: 2)))))
            let nextAnchorLoc = idx + 1 < anchors.count ? anchors[idx + 1].range.location : nsHTML.length
            let snippetMatch = snippets.first {
                $0.range.location > match.range.location && $0.range.location < nextAnchorLoc
            }
            let snippet = snippetMatch.map {
                collapseWhitespace(stripHTMLTags(decodeHTMLEntities(nsHTML.substring(with: $0.range(at: 1)))))
            } ?? ""
            hits.append(SearchHit(title: title, url: url, snippet: snippet))
        }
        return hits
    }

    private static func parseWikipediaSearchJSON(_ data: Data, maxResults: Int) -> [SearchHit] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = root["query"] as? [String: Any],
              let rows = query["search"] as? [[String: Any]] else { return [] }
        return rows.prefix(maxResults).compactMap { row in
            guard let title = row["title"] as? String, !title.isEmpty else { return nil }
            let slug = title.replacingOccurrences(of: " ", with: "_")
            let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
            let rawSnippet = (row["snippet"] as? String) ?? ""
            let snippet = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(rawSnippet)))
            return SearchHit(title: title, url: "https://en.wikipedia.org/wiki/\(encoded)", snippet: snippet)
        }
    }

    static func unwrapDuckDuckGoURL(_ href: String) -> String {
        let normalized = href.hasPrefix("//") ? "https:" + href : href
        if let comps = URLComponents(string: normalized),
           let uddg = comps.queryItems?.first(where: { $0.name == "uddg" })?.value,
           !uddg.isEmpty {
            return uddg
        }
        return normalized
    }

    private static func looksLikeBotChallenge(_ html: String) -> Bool {
        let lower = html.lowercased()
        return lower.contains("anomaly.js")
            || lower.contains("please complete the following challenge")
            || lower.contains("cf-turnstile")
            || lower.contains("g-recaptcha")
    }

    // MARK: - Fetch

    static func executeFetch(arguments: [String: Any]) async -> ToolExecutionResult {
        guard let rawURL = (arguments["url"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: rawURL) else {
            return ToolExecutionResult(content: "Invalid or missing 'url' parameter.", isError: true)
        }
        if let blocked = validatePublicHTTPURL(url) {
            return ToolExecutionResult(content: blocked, isError: true)
        }
        if let limitError = checkAndRecordRateLimit() {
            return ToolExecutionResult(content: limitError, isError: true)
        }
        let maxChars = min(40_000, max(500, (arguments["max_chars"] as? NSNumber)?.intValue ?? defaultFetchMaxChars))

        do {
            let (data, http) = try await performGET(
                url: url,
                accept: "text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.1"
            )
            let finalURL = http.url ?? url
            if let blocked = validatePublicHTTPURL(finalURL) {
                return ToolExecutionResult(content: blocked, isError: true)
            }
            guard (200..<300).contains(http.statusCode) else {
                return ToolExecutionResult(content: "HTTP \(http.statusCode) while fetching \(finalURL.absoluteString)", isError: true)
            }

            let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "text/plain")
                .split(separator: ";").first.map(String.init)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "text/plain"

            if contentType.hasPrefix("image/")
                || contentType.hasPrefix("video/")
                || contentType.hasPrefix("audio/")
                || contentType == "application/pdf"
                || contentType == "application/octet-stream"
                || contentType == "application/zip" {
                return ToolExecutionResult(
                    content: "Unsupported binary content type '\(contentType)' for web_fetch.",
                    isError: true
                )
            }

            let rawText = decodeText(data: data, response: http)
            var title: String?
            var extracted: String

            if contentType.contains("html") || contentType == "application/xhtml+xml" {
                let parsed = htmlToMarkdown(rawText)
                title = parsed.title
                extracted = parsed.markdown
            } else if contentType.contains("json"),
                      let obj = try? JSONSerialization.jsonObject(with: data),
                      let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) {
                extracted = String(decoding: pretty, as: UTF8.self)
            } else {
                extracted = rawText
            }

            let truncated = extracted.count > maxChars
            if truncated {
                extracted = String(extracted.prefix(maxChars)) + "\n\n[truncated]"
            }

            var payload: [String: Any] = [
                "url": finalURL.absoluteString,
                "contentType": contentType,
                "truncated": truncated,
                "content": extracted,
            ]
            if let title, !title.isEmpty {
                payload["title"] = title
            }
            return encodeJSONResult(payload)
        } catch {
            return ToolExecutionResult(content: "Failed to fetch URL: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - HTML to Markdown

    static func htmlToMarkdown(_ html: String) -> (title: String?, markdown: String) {
        var title: String?
        if let titleRegex = try? NSRegularExpression(
            pattern: #"<title\b[^>]*>(.*?)</title>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            let ns = html as NSString
            if let m = titleRegex.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
                let raw = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(ns.substring(with: m.range(at: 1)))))
                if !raw.isEmpty { title = raw }
            }
        }

        // Remove HTML comments and non-content elements with a linear scanner
        // (avoids regex tag-filter edge cases like </script > or </SCRIPT\t>).
        var text = removeHTMLNonContentBlocks(html)

        // Convert headings <h1>..<h6>
        for level in 1...6 {
            let prefix = String(repeating: "#", count: level)
            if let regex = try? NSRegularExpression(
                pattern: "<h\(level)\\b[^>]*>(.*?)</h\(level)>",
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) {
                let ns = text as NSString
                let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                for m in matches.reversed() {
                    let inner = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(ns.substring(with: m.range(at: 1)))))
                    let replacement = inner.isEmpty ? "" : "\n\n\(prefix) \(inner)\n\n"
                    text = (text as NSString).replacingCharacters(in: m.range, with: replacement)
                }
            }
        }

        // Convert <a href="...">text</a>
        if let linkRegex = try? NSRegularExpression(
            pattern: #"<a\b[^>]*href=["']([^"']+)["'][^>]*>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            let ns = text as NSString
            let matches = linkRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let href = decodeHTMLEntities(ns.substring(with: m.range(at: 1)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let label = collapseWhitespace(stripHTMLTags(decodeHTMLEntities(ns.substring(with: m.range(at: 2)))))
                let replacement: String
                if label.isEmpty || href.hasPrefix("javascript:") {
                    replacement = label
                } else {
                    replacement = "[\(label)](\(href))"
                }
                text = (text as NSString).replacingCharacters(in: m.range, with: replacement)
            }
        }

        // Convert <pre> blocks before stripping remaining tags
        if let preRegex = try? NSRegularExpression(
            pattern: #"<pre\b[^>]*>(.*?)</pre>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            let ns = text as NSString
            let matches = preRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let inner = decodeHTMLEntities(stripHTMLTags(ns.substring(with: m.range(at: 1))))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let replacement = inner.isEmpty ? "" : "\n\n```\n\(inner)\n```\n\n"
                text = (text as NSString).replacingCharacters(in: m.range, with: replacement)
            }
        }

        text = replacingRegex(#"<code\b[^>]*>(.*?)</code>"#, in: text, with: "`$1`")
        text = replacingRegex(#"<br\s*/?>"#, in: text, with: "\n")
        text = replacingRegex(#"<li\b[^>]*>"#, in: text, with: "\n- ")
        text = replacingRegex(#"</(p|div|section|article|blockquote|tr|li|ul|ol)>"#, in: text, with: "\n\n")
        text = replacingRegex(#"<(p|div|section|article|blockquote|tr)\b[^>]*>"#, in: text, with: "\n")
        text = replacingRegex(#"</(td|th)>"#, in: text, with: " | ")

        text = stripHTMLTags(text)
        text = decodeHTMLEntities(text)

        let lines = text.components(separatedBy: .newlines).map { line in
            line.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        var collapsed: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                blankRun += 1
                if blankRun <= 1 && !collapsed.isEmpty {
                    collapsed.append("")
                }
            } else {
                blankRun = 0
                collapsed.append(line)
            }
        }
        let markdown = collapsed.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title, markdown)
    }

    /// Linear O(n) stripper for HTML comments (`<!-- ... -->` / `--!>`) and non-content
    /// elements (`script`, `style`, `noscript`, `svg`, `template`), handling malformed closing
    /// tags such as `</script >`, `</SCRIPT\n\t>`, attributes containing `>`, self-closing
    /// openings, and unclosed tags at EOF.
    static func removeHTMLNonContentBlocks(_ html: String) -> String {
        let scalars = Array(html.unicodeScalars)
        let n = scalars.count
        var out: [UnicodeScalar] = []
        out.reserveCapacity(n)

        func isHTMLSpace(_ s: UnicodeScalar) -> Bool {
            s == " " || s == "\t" || s == "\n" || s == "\r" || s == "\u{000C}"
        }
        func isTagBoundary(_ idx: Int) -> Bool {
            guard idx < n else { return true }
            let s = scalars[idx]
            return isHTMLSpace(s) || s == ">" || s == "/"
        }
        func matchASCIILower(_ start: Int, _ lower: [UnicodeScalar]) -> Bool {
            guard start + lower.count <= n else { return false }
            for k in 0..<lower.count {
                var c = scalars[start + k].value
                if c >= 65 && c <= 90 { c += 32 } // A-Z -> a-z
                if c != lower[k].value { return false }
            }
            return true
        }

        let commentOpen = Array("<!--".unicodeScalars)
        let blockedTags: [[UnicodeScalar]] = [
            Array("script".unicodeScalars),
            Array("style".unicodeScalars),
            Array("noscript".unicodeScalars),
            Array("svg".unicodeScalars),
            Array("template".unicodeScalars),
        ]

        var i = 0
        while i < n {
            if scalars[i] != "<" {
                out.append(scalars[i])
                i += 1
                continue
            }

            // 1. HTML comment: <!-- ... --> or WHATWG --!>
            if matchASCIILower(i, commentOpen) {
                var j = i + commentOpen.count
                while j < n {
                    if j + 2 < n && scalars[j] == "-" && scalars[j + 1] == "-" && scalars[j + 2] == ">" {
                        j += 3
                        break
                    }
                    if j + 3 < n && scalars[j] == "-" && scalars[j + 1] == "-" && scalars[j + 2] == "!" && scalars[j + 3] == ">" {
                        j += 4
                        break
                    }
                    j += 1
                }
                out.append(" ")
                i = j
                continue
            }

            // 2. Blocked element <script|style|noscript|svg|template ...> ... </tag...>
            var matchedTag: [UnicodeScalar]?
            for tag in blockedTags {
                if matchASCIILower(i + 1, tag) && isTagBoundary(i + 1 + tag.count) {
                    matchedTag = tag
                    break
                }
            }

            guard let tag = matchedTag else {
                out.append(scalars[i])
                i += 1
                continue
            }

            // Advance through opening tag (respecting quoted attributes), stopping at '>' or EOF.
            var j = i + 1 + tag.count
            var quote: UnicodeScalar?
            var closedOpening = false
            var prevNonSpace: UnicodeScalar = " "
            while j < n {
                let s = scalars[j]
                if let q = quote {
                    if s == q { quote = nil }
                } else {
                    if s == "\"" || s == "'" {
                        quote = s
                    } else if s == ">" {
                        closedOpening = true
                        break
                    } else if !isHTMLSpace(s) {
                        prevNonSpace = s
                    }
                }
                j += 1
            }

            out.append(" ")
            if !closedOpening {
                i = n
                continue
            }
            let bodyStart = j + 1
            if prevNonSpace == "/" {
                i = bodyStart
                continue
            }

            // Scan forward for </tag followed by whitespace, '>', or '/' and consume through '>'.
            var k = bodyStart
            var nextPos = n
            while k + 1 + tag.count < n {
                if scalars[k] == "<" && scalars[k + 1] == "/" &&
                    matchASCIILower(k + 2, tag) && isTagBoundary(k + 2 + tag.count) {
                    var end = k + 2 + tag.count
                    while end < n && scalars[end] != ">" {
                        end += 1
                    }
                    nextPos = end < n ? end + 1 : n
                    break
                }
                k += 1
            }
            i = nextPos
        }

        return String(String.UnicodeScalarView(out))
    }

    private static func replacingRegex(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: pattern,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    private static func stripHTMLTags(_ text: String) -> String {
        replacingRegex(#"<[^>]+>"#, in: text, with: "")
    }

    private static func collapseWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&mdash;", with: "—")
        if let decRegex = try? NSRegularExpression(pattern: #"&#(\d+);"#) {
            let ns = result as NSString
            for m in decRegex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed() {
                if let code = UInt32(ns.substring(with: m.range(at: 1))),
                   let scalar = UnicodeScalar(code) {
                    result = (result as NSString).replacingCharacters(in: m.range, with: String(scalar))
                }
            }
        }
        if let hexRegex = try? NSRegularExpression(pattern: #"&#[xX]([0-9A-Fa-f]+);"#) {
            let ns = result as NSString
            for m in hexRegex.matches(in: result, range: NSRange(location: 0, length: ns.length)).reversed() {
                if let code = UInt32(ns.substring(with: m.range(at: 1)), radix: 16),
                   let scalar = UnicodeScalar(code) {
                    result = (result as NSString).replacingCharacters(in: m.range, with: String(scalar))
                }
            }
        }
        // Decode &amp; last so double-encoded sequences like &amp;lt;script&amp;gt;
        // are unescaped once instead of turning into raw markup.
        return result.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func decodeText(data: Data, response: HTTPURLResponse) -> String {
        if let encodingName = response.textEncodingName {
            let cfEnc = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if cfEnc != kCFStringEncodingInvalidId {
                let nsEnc = CFStringConvertEncodingToNSStringEncoding(cfEnc)
                if let decoded = String(data: data, encoding: String.Encoding(rawValue: nsEnc)) {
                    return decoded
                }
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func encodeJSONResult(_ payload: [String: Any]) -> ToolExecutionResult {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return ToolExecutionResult(content: "Failed to encode JSON tool result.", isError: true)
        }
        return ToolExecutionResult(content: String(decoding: data, as: UTF8.self), isError: false)
    }
}

extension ChatToolsService {
    static let webSearchToolName = "web_search"
    static let webFetchToolName = "web_fetch"

    static let builtinWebSearchTool = BuiltinToolInfo(
        displayName: "Web Search",
        name: webSearchToolName,
        writesData: false,
        definition: [
            "type": "function",
            "function": [
                "name": webSearchToolName,
                "description": "Search the public web for up-to-date information, documentation, prices, or facts, returning titles, URLs, and snippets.",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "query": [
                            "type": "string",
                            "description": "Search query string.",
                        ],
                        "domain": [
                            "type": "string",
                            "description": "Optional domain to restrict results to (for example 'developer.apple.com').",
                        ],
                        "max_results": [
                            "type": "integer",
                            "description": "Maximum number of results to return (default 5, max 10).",
                        ],
                    ],
                    "required": ["query"],
                    "additionalProperties": false,
                ],
            ],
        ]
    )

    static let builtinWebFetchTool = BuiltinToolInfo(
        displayName: "Fetch Web Page",
        name: webFetchToolName,
        writesData: false,
        definition: [
            "type": "function",
            "function": [
                "name": webFetchToolName,
                "description": "Fetch a public http/https URL and return its readable text or Markdown content (blocks localhost and private networks).",
                "parameters": [
                    "type": "object",
                    "properties": [
                        "url": [
                            "type": "string",
                            "description": "Public http:// or https:// URL to fetch.",
                        ],
                        "max_chars": [
                            "type": "integer",
                            "description": "Maximum characters of extracted text to return (default 12000, max 40000).",
                        ],
                    ],
                    "required": ["url"],
                    "additionalProperties": false,
                ],
            ],
        ]
    )

    static func executeWebSearch(arguments: [String: Any]) async -> ToolExecutionResult {
        await ChatWebTools.executeSearch(arguments: arguments)
    }

    static func executeWebFetch(arguments: [String: Any]) async -> ToolExecutionResult {
        await ChatWebTools.executeFetch(arguments: arguments)
    }
}
