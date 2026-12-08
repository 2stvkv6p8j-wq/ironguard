import CryptoKit
import Foundation
import Testing
@testable import BackupCore
@testable import IGCore
@testable import ProtectionCore
@testable import RecoveryCore
@testable import SavingsCore

private func session(_ end: Double, _ state: LockSession.ServerState = .active, layers: [String] = ["dns"]) -> LockSession {
    LockSession(id: "ses_x", state: state, startsAt: 0, endsAt: end, timezone: "Europe/Riga", layers: layers,
                commitment: .init(kind: "cooldown", cooldownHours: 72), policyVersion: "v1", configHash: String(repeating: "a", count: 64))
}

@Suite struct LockStateMachineTests {
    @Test func happyPathAndDuplicateTaps() {
        var m = LockStateMachine(phase: .ready)
        m.send(.lockRequested(total: 3))
        #expect(m.send(.lockRequested(total: 3)) == .activating(step: nil, completed: 0, total: 3))
        m.send(.layerStarted(.dns, index: 0))
        #expect(m.send(.activationFinished(failed: [], succeeded: [.dns, .urlFilter])) == .active)
        #expect(m.isLocked)
    }

    @Test func partialAndTotalFailure() {
        var m = LockStateMachine(phase: .ready)
        m.send(.lockRequested(total: 2))
        #expect(m.send(.activationFinished(failed: [.urlFilter], succeeded: [.dns])) == .activeWithGaps([.urlFilter]))
        var n = LockStateMachine(phase: .ready)
        n.send(.lockRequested(total: 2))
        #expect(n.send(.activationFinished(failed: [.dns], succeeded: [])) == .failed(.noLayerActivated))
        #expect(!n.isLocked)
    }

    @Test func noUserTransitionOutOfLock() {
        var m = LockStateMachine(phase: .active)
        for e: LockEvent in [.setupIncomplete, .setupComplete, .acknowledgeFailure, .lockRequested(total: 1), .repairEnded] {
            m.send(e)
            #expect(m.isLocked, "\(e) must not unlock")
        }
        #expect(m.send(.sessionEnded) == .expired)
    }

    @Test func offlineCannotCreate() {
        var m = LockStateMachine(phase: .ready)
        m.send(.lockRequested(total: 1))
        #expect(m.send(.offline) == .failed(.offlineCannotCreate))
    }
}

@Suite struct TimeAuthorityTests {
    @Test func serverAnchoredIgnoresWallClockJumps() {
        var t = TimeAuthority()
        t.recordServerTime(1_000, uptime: 50, boot: "b1")
        let r = t.read(wall: 999_999, uptime: 150, boot: "b1")
        #expect(r.estimate == 1_100 && r.confidence == .serverAnchored && r.clockAnomaly)
        #expect(TimeAuthority.verdict(endsAt: 2_000, reading: r) == .running)
    }

    @Test func forwardWoundClockAfterRebootNeedsConfirmationButIsBounded() {
        var t = TimeAuthority()
        t.recordServerTime(1_000, uptime: 50, boot: "b1")
        let r = t.read(wall: 3_000, uptime: 10, boot: "b2")
        #expect(TimeAuthority.verdict(endsAt: 2_000, reading: r) == .endedPendingConfirmation)
        let late = t.read(wall: 2_000 + TimeAuthority.offlineConfirmationGrace + 1, uptime: 20, boot: "b2")
        #expect(TimeAuthority.verdict(endsAt: 2_000, reading: late) == .ended)
    }

    @Test func backwardsClockIsAnomaly() {
        var t = TimeAuthority()
        _ = t.read(wall: 10_000, uptime: 1, boot: "b")
        #expect(t.read(wall: 5_000, uptime: 2, boot: "c").clockAnomaly)
    }
}

@Suite struct LockMergeTests {
    @Test func restoreOnlyStrengthens() {
        let local = session(1_000, layers: ["dns"])
        let backup = session(500, layers: ["dns", "url_filter"])
        let m = LockMerge.merge(local: local, backup: backup, server: nil)!
        #expect(m.endsAt == 1_000 && m.layers == ["dns", "url_filter"])
        #expect(LockMerge.merge(local: local, backup: session(10, .endedRecovery), server: nil)!.endsAt == 1_000)
        #expect(LockMerge.merge(local: nil, backup: backup, server: nil)!.endsAt == 500)
        #expect(LockMerge.merge(local: local, backup: backup, server: session(900, .endedExpired))!.state == .endedExpired)
    }
}

@Suite struct RestorePlannerTests {
    let serverKey = Curve25519.Signing.PrivateKey()

    func trusted() throws -> [TrustedKey] {
        [try TrustedKey(kid: "k", rawBase64: serverKey.publicKey.rawRepresentation.base64EncodedString())]
    }

    func receipt(day: Int, ok: Bool) throws -> SignedEnvelope {
        let json = #"{"device_id":"d","issued_at":1,"kind":"health_receipt","layers":{"dns":"\#(ok ? "verified" : "failed")"},"session_id":null,"utc_day":\#(day)}"#
        let sig = try serverKey.signature(for: Data(json.utf8))
        return SignedEnvelope(payloadJSON: json, sigB64: sig.base64EncodedString())
    }

    func payload(_ receipts: [SignedEnvelope], lock: LockSession?, start: Date) -> BackupPayload {
        BackupPayload(createdAt: .now, appVersion: "1", deviceID: nil, goals: [], goalImages: [:],
                      journal: RecoveryJournal(gamblingFreeSince: start), protectionReceipts: receipts,
                      lockSessionEnvelope: nil, lockSessionLocal: lock, selectedLayers: ["dns", "url_filter"],
                      settings: .init(), achievementsEarned: [:], policyVersion: nil, journalEntries: [])
    }

    @Test func forgedReceiptsDroppedAndVerifiedDaysOnlyFromSigned() throws {
        let good = try receipt(day: 100, ok: true)
        let forged = SignedEnvelope(payloadJSON: good.payloadJSON.replacingOccurrences(of: "100", with: "101"), sigB64: good.sigB64)
        let plan = RestorePlanner.plan(backup: payload([good, forged], lock: nil, start: .now), localLock: nil, localLayers: [],
                                       localGoals: [], localJournal: .init(), serverLock: nil, serverKeys: try trusted(), now: .now)
        #expect(plan.validReceipts.count == 1 && plan.droppedReceipts == 1)
        #expect(ProtectionStats.verifiedDays(plan.validReceipts, keys: try trusted(), required: ["dns"]) == [100])
    }

    @Test func reinstallRestoresDeadlineAndNeverShortens() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let backupLock = session(9_000, layers: ["dns", "url_filter"])
        let afterReinstall = RestorePlanner.plan(backup: payload([], lock: backupLock, start: now), localLock: nil, localLayers: [],
                                                 localGoals: [], localJournal: .init(), serverLock: nil, serverKeys: try trusted(), now: now)
        #expect(afterReinstall.lock?.endsAt == 9_000 && afterReinstall.lock?.state == .active)
        #expect(Set(afterReinstall.needsReauthorization) == [.dns, .urlFilter])
        let stale = RestorePlanner.plan(backup: payload([], lock: session(2_000), start: now), localLock: backupLock,
                                        localLayers: ["dns", "url_filter"], localGoals: [], localJournal: .init(),
                                        serverLock: nil, serverKeys: try trusted(), now: now)
        #expect(stale.lock?.endsAt == 9_000)
    }

    @Test func journeyKeepsEarlierStart() throws {
        let early = Date(timeIntervalSince1970: 100), late = Date(timeIntervalSince1970: 900)
        let plan = RestorePlanner.plan(backup: payload([], lock: nil, start: early), localLock: nil, localLayers: [],
                                       localGoals: [], localJournal: .init(gamblingFreeSince: late), serverLock: nil,
                                       serverKeys: try trusted(), now: .now)
        #expect(plan.journal.gamblingFreeSince == early && plan.journal.restoredFromBackupAt != nil)
    }
}

@Suite struct CalendarAndMoneyTests {
    @Test func civilRoundTrip() {
        for i in stride(from: -800_000, through: 800_000, by: 997) {
            let d = CalendarDay(index: i)
            #expect(CalendarDay(iso: d.iso) == d || d.civil.year < 0)
        }
        #expect(CalendarDay(iso: "2026-02-30") == nil)
        #expect(CalendarDay(iso: "1970-01-01")?.index == 0)
        #expect(CalendarDay.daysInMonth(year: 2028, month: 2) == 29)
    }

    @Test func moneyParsing() {
        #expect(Money.parse("12,50", locale: Locale(identifier: "lv_LV"))?.minorUnits == 1_250)
        #expect(Money.parse("12.5", locale: Locale(identifier: "en_IE"))?.minorUnits == 1_250)
        #expect(Money.parse("-3") == nil)
        #expect(Money.parse("1000", currency: "JPY")?.minorUnits == 1_000)
        #expect(Money.parse("999999999999") == nil)
    }

    @Test func provisioningParse() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Name</key><string>IG Dev</string><key>CreationDate</key><date>2026-12-01T00:00:00Z</date>
        <key>ExpirationDate</key><date>2026-12-08T00:00:00Z</date><key>TeamIdentifier</key><array><string>ABCDE12345</string></array>
        <key>Entitlements</key><dict><key>get-task-allow</key><true/></dict></dict></plist>
        """
        let wrapped = Data([0x30, 0x80, 0x06]) + Data(plist.utf8) + Data([0x00, 0x00])  // CMS-like wrapper
        let info = try #require(ProvisioningProfileReader.parse(wrapped))
        #expect(info.teamID == "ABCDE12345" && info.isDevelopment && info.isFreeTeamLikely)
        let now = ISO8601DateFormatter().date(from: "2026-12-07T12:00:00Z")!
        #expect(info.urgency(now: now) == .urgent(hours: 12))
        #expect(info.reminderDates(now: now).count == 1)
    }
}
