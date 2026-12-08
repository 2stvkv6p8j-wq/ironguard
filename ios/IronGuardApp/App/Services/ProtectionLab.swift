import Darwin
import Foundation
import NetworkExtension

/// Protection Lab: checks layers with SYNTHETIC test domains that the owner's pipeline adds to
/// every release (deny.<zone>, allow.<zone>). It never visits a real gambling site and never
/// shows one to the user. Each test pairs a "should block" probe with a "should work" control,
/// so a broken network is reported as inconclusive rather than as protection.
struct ProtectionLab: Sendable {
    let denyHosts: [String]
    let allowHosts: [String]

    struct Result: Identifiable, Sendable, Equatable {
        enum Test: String, Sendable { case dns, urlFilter, safariManual, appShieldManual }
        let test: Test
        let outcome: ProbeOutcome
        let at: Date
        var id: String { test.rawValue + "\(at.timeIntervalSince1970)" }
    }

    var isConfigured: Bool { !denyHosts.isEmpty && !allowHosts.isEmpty }

    // MARK: DNS - resolve through the system resolver (honours NEDNSSettingsManager/profile).

    func dnsProbe() async -> ProbeOutcome {
        guard let deny = denyHosts.first, let allow = allowHosts.first else { return .inconclusive }
        async let d = Self.resolve(deny)
        async let a = Self.resolve(allow)
        let (denyResult, allowResult) = await (d, a)
        guard allowResult == .resolved else { return .inconclusive }      // control failed: network problem
        switch denyResult {
        case .notFound, .sinkhole: return .blocked
        case .resolved: return .notBlocked
        case .error: return .inconclusive
        }
    }

    enum Resolution: Sendable, Equatable { case resolved, notFound, sinkhole, error }

    static func resolve(_ host: String) async -> Resolution {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var res: UnsafeMutablePointer<addrinfo>?
                let rc = getaddrinfo(host, "443", &hints, &res)
                defer { if res != nil { freeaddrinfo(res) } }
                if rc == EAI_NONAME { cont.resume(returning: .notFound); return }
                guard rc == 0, let first = res else { cont.resume(returning: .error); return }
                var sinkholed = true
                var p: UnsafeMutablePointer<addrinfo>? = first
                while let cur = p {
                    if cur.pointee.ai_family == AF_INET, let sa = cur.pointee.ai_addr {
                        let v4 = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                        if v4 != 0 { sinkholed = false }          // 0.0.0.0 = resolver sinkhole
                    } else if cur.pointee.ai_family == AF_INET6 {
                        sinkholed = false                          // "::" sinkholes are treated as resolved (conservative)
                    }
                    p = cur.pointee.ai_next
                }
                cont.resume(returning: sinkholed ? .sinkhole : .resolved)
            }
        }
    }

    // MARK: URL filter - ask the system for its verdict on the synthetic URL.

    func urlFilterProbe() async -> ProbeOutcome {
        guard let deny = denyHosts.first.flatMap({ URL(string: "https://\($0)/") }),
              let allow = allowHosts.first.flatMap({ URL(string: "https://\($0)/") }) else { return .inconclusive }
        let d = await NEURLFilter.verdict(for: deny)
        let a = await NEURLFilter.verdict(for: allow)
        switch (d, a) {
        case (.deny, .allow): return .blocked
        // (.allow, .allow) stays inconclusive: developers report verdict(for:) answering .allow even
        // while the filter blocks in Safari, so it is not proof of a failure.
        default: return .inconclusive
        }
    }

    /// URL the user opens in an in-app Safari view to see the content blocker / Screen Time
    /// web shield in action. The result is the user's own observation ("user confirmed").
    var manualTestURL: URL? { denyHosts.first.flatMap { URL(string: "https://\($0)/ironguard-test") } }
}
