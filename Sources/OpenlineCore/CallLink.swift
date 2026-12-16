// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Reads a `tel:`, `sip:` or `sips:` link clicked in another app. The result
/// only fills the dialer; a link never places a call, because any web page can
/// open one.
public enum CallLink {
    public static let schemes: Set<String> = ["tel", "sip", "sips"]

    /// Longer links are rejected before any parsing.
    static let maxLinkLength = 512
    /// Dialable characters in a number, after visual separators are removed.
    static let maxNumberLength = 32
    static let maxUserLength = 64
    static let maxHostLength = 253

    private static let asciiDigits = CharacterSet(charactersIn: "0123456789")
    /// RFC 3966 visual separators, plus spaces that links carry as `%20`.
    private static let telSeparators = CharacterSet(charactersIn: "-.() \u{00A0}")
    /// RFC 3261 unreserved and user-unreserved characters, minus `;` and `?`,
    /// which would start parameters or headers once the link is dialled.
    private static let sipUserCharacters = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()&=+$,/#")
    private static let hostCharacters = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-.")
    private static let ipv6Characters = CharacterSet(charactersIn: "0123456789abcdefABCDEF:.")

    public static func dialTarget(for url: URL) -> String? { dialTarget(for: url.absoluteString) }

    /// What to put in the dialer, or nil when the link is malformed.
    public static func dialTarget(for link: String) -> String? {
        guard link.count <= maxLinkLength, let colon = link.firstIndex(of: ":") else { return nil }
        let scheme = link[..<colon].lowercased()
        guard schemes.contains(scheme) else { return nil }
        var rest = link[link.index(after: colon)...]
        // `tel://` and `sip://` are wrong but common.
        if rest.hasPrefix("//") { rest = rest.dropFirst(2) }
        return scheme == "tel" ? telNumber(rest) : sipAddress(rest, scheme: scheme)
    }

    // MARK: tel

    private static func telNumber(_ body: Substring) -> String? {
        // `;phone-context`, `;ext` and `;isub` follow the number. The dialled
        // string is what the PBX expects, so none of them are appended.
        let encoded = body.prefix { $0 != ";" && $0 != "?" }
        guard let number = encoded.removingPercentEncoding?.trimmingCharacters(in: .whitespaces) else { return nil }
        var dialable = ""
        for (offset, scalar) in number.unicodeScalars.enumerated() {
            if telSeparators.contains(scalar) { continue }
            if asciiDigits.contains(scalar) || scalar == "*" || scalar == "#" {
                dialable.unicodeScalars.append(scalar)
            } else if scalar == "+", offset == 0 {
                dialable.unicodeScalars.append(scalar)
            } else {
                return nil
            }
        }
        guard dialable.count <= maxNumberLength, dialable.unicodeScalars.contains(where: asciiDigits.contains) else { return nil }
        return DialTarget.sanitized(dialable)
    }

    // MARK: sip and sips

    private static func sipAddress(_ body: Substring, scheme: String) -> String? {
        // Parameters and headers can carry a transport, a Route or a body, so they
        // are dropped rather than passed to the engine.
        let address = body.prefix { $0 != ";" && $0 != "?" }
        guard let at = address.lastIndex(of: "@") else { return nil }
        var encodedUser = address[..<at]
        // A password in the link is never kept.
        if let colon = encodedUser.firstIndex(of: ":") { encodedUser = encodedUser[..<colon] }
        guard let user = encodedUser.removingPercentEncoding, !user.isEmpty, user.count <= maxUserLength,
              user.unicodeScalars.allSatisfy(sipUserCharacters.contains),
              let host = hostPort(address[address.index(after: at)...]) else { return nil }
        return "\(scheme):\(DialTarget.escapeUser(user))@\(host)"
    }

    private static func hostPort(_ value: Substring) -> String? {
        var host: Substring
        var port: Substring?
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else { return nil }
            host = value[...close]
            let inner = value[value.index(after: value.startIndex)..<close]
            guard inner.contains(":"), inner.unicodeScalars.allSatisfy(ipv6Characters.contains) else { return nil }
            let after = value[value.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return nil }
                port = after.dropFirst()
            }
        } else {
            let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            host = parts[0]
            if parts.count == 2 { port = parts[1] }
            guard !host.isEmpty, host.count <= maxHostLength, host.unicodeScalars.allSatisfy(hostCharacters.contains),
                  !host.hasPrefix("-"), !host.hasPrefix("."), !host.contains("..") else { return nil }
        }
        if let port {
            guard !port.isEmpty, port.count <= 5, port.unicodeScalars.allSatisfy(asciiDigits.contains),
                  let number = Int(port), (1...65535).contains(number) else { return nil }
            return "\(host.lowercased()):\(number)"
        }
        return host.lowercased()
    }
}
