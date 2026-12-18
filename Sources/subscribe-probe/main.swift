import Foundation
import SubScribeCore

// ⏱️ 📊 🔊 🎨 SubScribe probe — fetches real usage from all providers and prints it.

let green = "\u{1B}[32m", red = "\u{1B}[31m", blue = "\u{1B}[34m", dim = "\u{1B}[2m", bold = "\u{1B}[1m", reset = "\u{1B}[0m"
let clock: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
}()

func beep(_ count: Int) {
    for _ in 0..<count {
        print("\u{07}", terminator: "")
        fflush(stdout)
        usleep(280_000)
    }
}

func say(_ text: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    process.arguments = [text]
    try? process.run()
}

let args = Set(CommandLine.arguments.dropFirst())

if args.contains("codex-accounts") {
    let snapshots = CodexAccountStore.list()
    if snapshots.isEmpty {
        print("no stored GPT accounts — use 'codex-capture' while the CLI is signed in")
    }
    for snap in snapshots {
        print("\(snap.accountID.prefix(12))… · \(snap.label) · live=\(CodexAccountStore.isLiveAccount(snap.accountID))")
    }
    exit(0)
}
if args.contains("codex-capture") {
    if let snap = CodexAccountStore.capture() {
        print("✓ captured \(snap.label)")
    } else {
        print("✗ nothing to capture — Codex CLI not signed in")
        exit(1)
    }
    exit(0)
}

var providers: [(String, any ProviderSource)] = [
    ("claude", ClaudeUsageSource()),
    ("codex", CodexUsageSource()),
    ("zai", ZaiUsageSource()),
    ("openrouter", OpenRouterUsageSource()),
    ("dataforseo", DataForSEOUsageSource()),
]
for base in ["openrouter", "dataforseo"] {
    for instance in APIKeyStore.instances(of: base) {
        let source = base == "openrouter"
            ? OpenRouterUsageSource(instance: instance) as any ProviderSource
            : DataForSEOUsageSource(instance: instance) as any ProviderSource
        providers.append(("\(base).\(instance)", source))
    }
}
for snapshot in CodexAccountStore.list() {
    providers.append(("codex.\(snapshot.accountID)", CodexSnapshotUsageSource(snapshot: snapshot)))
}
if args.contains("shape") {
    // Structure-only dump of a Keychain item; never prints values.
    let service = CommandLine.arguments.dropFirst().filter { $0 != "shape" }.joined(separator: " ")
    let target = service.isEmpty ? "Claude Code-credentials" : service
    print(ClaudeCredentialInspector.keychainShape(service: target) ?? "no keychain item or unreadable: \(target)")
    exit(0)
}
if args.contains("usage-test") {
    // Tests the OAuth usage endpoint with the login-managed key. Prints status + shape, never the key.
    print(await ClaudeDiagnostics.usageTest())
    exit(0)
}
if args.contains("license-state") {
    await MainActor.run {
        let licensing = LicensingService()
        switch licensing.state {
        case .trial(let days): print("trial · \(days) days left")
        case .trialExpired: print("trialExpired")
        case .licensed: print("licensed")
        }
    }
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "set-trial-start"), CommandLine.arguments.count > idx + 1,
   let days = Int(CommandLine.arguments[idx + 1]) {
    await MainActor.run {
        LicensingService().setTrialStart(daysAgo: days)
    }
    print("trial start set to \(days) days ago")
    exit(0)
}
if args.contains("claude-raw") {
    // Raw OAuth usage payload — shows resets_at values, never the token.
    print(await ClaudeDiagnostics.oauthUsageRaw())
    exit(0)
}
if args.contains("zai-raw") {
    // Dumps the Z.ai quota response structure; never prints the key.
    print(await ZaiDiagnostics.quotaShape())
    exit(0)
}
if args.contains("unified-test") {
    // 1-token messages ping; prints rate-limit headers to see if unified windows exist for API-key auth.
    print(await ClaudeDiagnostics.unifiedHeaderTest())
    exit(0)
}
if args.contains("web-scan") {
    // Which browsers hold a claude.ai cookie jar (file existence only).
    let names = ClaudeWebSession.detectedNames()
    print(names.isEmpty ? "no claude.ai cookie jars found" : names.joined(separator: ", "))
    exit(0)
}
if args.contains("web-debug") {
    print(await ClaudeWebSession.debugDescription())
    exit(0)
}
if args.contains("web-authorize") {
    // Interactive: macOS prompts once per browser for its Safe Storage key.
    print(ClaudeWebSession.authorize() ? "✓ browser sign-in authorized" : "✗ no usable claude.ai browser sign-in found")
    exit(0)
}
if args.contains("web-claude") {
    // Reads the browser sessionKey and fetches claude.ai usage; never prints cookie values.
    do {
        let usage = try await ClaudeWebSession.fetch()
        print("source: browser · \(usage.identity.label ?? "unknown account")")
        for window in usage.windows {
            print("   \(window.kind.displayName): \(String(format: "%.1f", window.utilization))% used · resets \(window.resetsAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown")")
        }
    } catch let error as ProviderError {
        print("✗ web session: \(error.displayMessage)")
        exit(1)
    }
    exit(0)
}
if args.contains("discover") {
    // Prompt-free scan of which tools are signed in on this Mac.
    for finding in Discovery.scan() {
        print("\(finding.id): \(finding.present ? "✓ found" : "✗ missing") (\(finding.hint))")
    }
    print("claude keychain items: \(Discovery.claudeServices())")
    exit(0)
}
let selected = providers.filter { args.isEmpty || args.contains($0.0) }

let started = Date()
print("\(bold)⏱️ SubScribe probe\(reset) — start \(clock.string(from: started))")

var failures = 0
for (_, source) in selected {
    print("\(blue)📊 fetching \(source.name)…\(reset)")
    let t0 = Date()
    do {
        if let credits = try await source.fetchCredits() {
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            print("\(green)✓ \(source.name)\(reset) \(dim)(\(ms)ms)\(reset)")
            let line = credits.total != nil
                ? String(format: "$%.2f of $%.2f used", credits.used, credits.total ?? 0)
                : String(format: "Balance $%.2f", credits.used)
            print("   credits: \(line)")
            continue
        }
        let windows = try await source.fetch()
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        print("\(green)✓ \(source.name)\(reset) \(dim)(\(ms)ms)\(reset)")
        if let label = await source.accountIdentity()?.label {
            print("   account: \(label)")
        }
        let ordered = windows.sorted { ($0.kind == .session ? 0 : 1) < ($1.kind == .session ? 0 : 1) }
        for window in ordered {
            let resetText = window.resetsAt.map {
                ISO8601DateFormatter().string(from: $0)
            } ?? "unknown"
            let windowText = window.windowSeconds.map { " · window \(Int($0) / 3600)h" } ?? ""
            print("   \(window.kind.displayName): \(String(format: "%.1f", window.utilization))% used · resets \(resetText)\(windowText)")
        }
    } catch let error as ProviderError {
        failures += 1
        print("\(red)✗ \(source.name)\(reset): \(error.displayMessage)")
    } catch {
        failures += 1
        print("\(red)✗ \(source.name)\(reset): \(error)")
    }
}

let ended = Date()
let duration = String(format: "%.1f", ended.timeIntervalSince(started))
print("⏱️ end \(clock.string(from: ended)) — duration \(duration)s")
if failures == 0 {
    beep(3)
    say("probe complete")
    print("\(green)🔊 all providers OK\(reset)")
    exit(0)
} else {
    beep(1)
    say("probe failed")
    print("\(red)🔊 \(failures) provider(s) failed\(reset)")
    exit(1)
}
