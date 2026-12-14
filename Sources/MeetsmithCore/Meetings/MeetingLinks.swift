import Foundation

public enum MeetingLinkExtractor {
    /// Conference data first, then the description, then the location.
    public static func extract(conference: String, notes: String, location: String, account: String? = nil) -> MeetingLink? {
        for text in [conference, notes, location] {
            for url in urls(in: text) { if let link = classify(url, account: account) { return link } }
        }
        return nil
    }

    public static func urls(in text: String) -> [URL] {
        guard !text.isEmpty else { return [] }
        let decoded = text.replacingOccurrences(of: "&amp;", with: "&")
        guard let expression = try? NSRegularExpression(pattern: #"https?://[^\s<>"'\\\]\)]+"#, options: .caseInsensitive) else { return [] }
        return expression.matches(in: decoded, range: NSRange(decoded.startIndex..., in: decoded)).compactMap { match in
            guard let range = Range(match.range, in: decoded) else { return nil }
            return URL(string: decoded[range].trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?")))
        }
    }

    /// Outlook safe links and Google redirect links hide the real address in a query parameter.
    public static func unwrap(_ url: URL, depth: Int = 0) -> URL {
        guard depth < 4, let host = url.host?.lowercased(), let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return url }
        let wrapped = host.hasSuffix(".safelinks.protection.outlook.com") ? items.first { $0.name == "url" }?.value
            : (host == "www.google.com" && url.path == "/url") ? items.first { $0.name == "q" || $0.name == "url" }?.value : nil
        guard let wrapped, let inner = URL(string: wrapped), inner.scheme?.hasPrefix("http") == true else { return url }
        return unwrap(inner, depth: depth + 1)
    }

    public static func classify(_ raw: URL, account: String? = nil) -> MeetingLink? {
        let url = unwrap(raw)
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path
        let parts = path.split(separator: "/").map(String.init)
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func query(_ name: String) -> String? { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name.lowercased() == name }?.value }
        func link(_ platform: Platform, _ id: String, personal: Bool = false, clean: String? = nil) -> MeetingLink {
            MeetingLink(url: clean ?? url.absoluteString, platform: platform, meetingID: id, isPersonalRoom: personal)
        }

        if on("zoom.us") || on("zoomgov.com") {
            if let marker = parts.firstIndex(where: { ["j", "w", "s", "join"].contains($0) }), let id = parts.dropFirst(marker + 1).first(where: { $0.allSatisfy(\.isNumber) && $0.count >= 9 }) { return link(.zoom, id) }
            if parts.first == "my", parts.count >= 2 { return link(.zoom, parts[1].lowercased(), personal: true) }
            return nil
        }
        if on("teams.microsoft.com") || on("teams.live.com") || on("teams.cloud.microsoft") {
            if let index = parts.firstIndex(of: "meetup-join"), parts.count > index + 1 { return link(.teams, parts[index + 1].removingPercentEncoding ?? parts[index + 1]) }
            if let index = parts.firstIndex(of: "meet"), parts.count > index + 1 { return link(.teams, parts[index + 1]) }
            return nil
        }
        if host == "meet.google.com" {
            guard let code = parts.first(where: { $0.range(of: #"^[a-z]{3}-[a-z]{4}-[a-z]{3}$"#, options: .regularExpression) != nil }) else { return nil }
            let user = account.flatMap { $0.isEmpty ? nil : $0.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) }
            return link(.meet, code, clean: "https://meet.google.com/\(code)" + (user.map { "?authuser=\($0)" } ?? ""))
        }
        if on("webex.com") {
            if let mtid = query("mtid") { return link(.webex, mtid) }
            if parts.count >= 2, ["meet", "join"].contains(parts[0]) { return link(.webex, parts[1].lowercased(), personal: true) }
            if path.contains("j.php") || path.contains("wbxmjs"), let last = parts.last { return link(.webex, query("meetingkey") ?? last) }
            return nil
        }
        if host.contains("pexip") || parts.first == "webapp", let room = query("conference") ?? (host.contains("pexip") ? parts.last : nil) { return link(.pexip, room.lowercased()) }
        if on("riverside.fm") || on("riverside.com"), parts.count >= 2, parts[0] == "studio" { return link(.riverside, parts[1]) }
        if on("calendly.com") {
            if parts.first == "events", parts.count >= 2 { return link(.calendly, parts[1]) }
            return nil
        }
        if on("cal.com") {
            if parts.first == "video", parts.count >= 2 { return link(.calcom, parts[1]) }
            if parts.first == "booking", parts.count >= 2 { return link(.calcom, parts[1]) }
            return nil
        }
        return nil
    }
}
