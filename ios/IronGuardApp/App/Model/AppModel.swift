import ActivityKit
import BackupCore
import DesignSystem
import FamilyControls
import Foundation
import IGCore
import Observation
import ProtectionCore
import RecoveryCore
import SavingsCore
import UIKit
import WidgetKit

/// The app's single source of truth. Views read derived values; every mutation goes through
/// a method here, which persists, recomputes and refreshes the shield/widget snapshots, so
/// savings and journey numbers are recalculated after ANY change.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()
    var data: AppData
    var lock: LockStateMachine
    var online = true
    var busy = false
    var errorKey: String?
    var labResults: [ProtectionLab.Result] = []
    var restoreNotes: [String] = []
    var provisioning: ProvisioningInfo?
    var reinstallRecovered: LockSession?
    var newAchievements: [Achievement] = []
    var availability: [ProtectionLayer: LayerAvailability] = [:]
    var route: String?
    var now = Date()

    @ObservationIgnored private var api: APIClient?
    @ObservationIgnored private var orchestrator: ProtectionOrchestrator?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    static let consentVersion = "2026-12-commitment-v1"

    init() {
        let d = Persistence.load() ?? AppData()
        data = d
        lock = LockStateMachine(phase: Self.phase(for: d))
    }

    private static func phase(for d: AppData) -> LockPhase {
        guard let s = d.lockSession, s.state.isLocked else { return d.onboarded ? .ready : .unconfigured }
        if s.state == .recoveryPending { return .recoveryPending(effectiveAt: s.recovery?.effectiveAt.map { Date(timeIntervalSince1970: $0) }) }
        let failing = Set(d.layerStates.filter { s.layers.contains($0.layer.rawValue) && ($0.health == .failed || $0.health == .requiresAction) }.map(\.layer))
        return failing.isEmpty ? .active : .activeWithGaps(failing)
    }

    // MARK: - Derived values

    var today: CalendarDay { CalendarDay(date: now, timeZone: .current) }
    var currency: String { data.settings.currency }
    var selected: Set<ProtectionLayer> { Set(data.selectedLayers.compactMap(ProtectionLayer.init(rawValue:))) }
    var overall: OverallStatus { StatusRollup.overall(data.layerStates, selected: selected, online: online) }
    var isLocked: Bool { lock.isLocked }
    var activeGoals: [SavingsGoal] { data.goals.filter { !$0.archived } }
    var primaryGoal: SavingsGoal? { activeGoals.first { !SavingsEngine.summary($0, today: today).completed } ?? activeGoals.first }
    var serverKeys: [TrustedKey] { api?.serverKeys ?? [] }

    var gamblingFree: GamblingFreeSummary? { RecoveryEngine.summary(data.journal, now: now) }

    /// "Verified protection" = days with a server-signed receipt where every programmatic
    /// layer of the lock was independently verified. Kept separate from the gambling-free
    /// streak on purpose: a blocked attempt or an interruption never resets the latter.
    var verifiedDays: Set<Int> {
        let required = Set(data.selectedLayers.filter { ["dns", "url_filter"].contains($0) })
        guard !required.isEmpty else { return [] }
        return ProtectionStats.verifiedDays(data.receipts, keys: serverKeys, required: required)
    }
    var protectionStreak: ProtectionStats.Streak { ProtectionStats.streak(verifiedDays, today: CalendarDay.utc(now).index) }

    var lockedUTCDays: [Int] {
        guard let s = data.lockSession else { return [] }
        let a = Int(s.startsAt / 86_400), b = Int(min(s.endsAt, now.timeIntervalSince1970) / 86_400)
        return a <= b ? Array(a...b) : []
    }
    var uptime: ProtectionStats.Uptime { ProtectionStats.uptime(verified: verifiedDays, sessionDays: lockedUTCDays) }

    var shieldEvents: ShieldEvents { IGShared.read(ShieldEvents.self, .shieldEvents) ?? ShieldEvents() }

    var mascot: (MascotMessage.Mood, String) {
        let healthy = overall == .protected || !isLocked
        let goalP = primaryGoal.map { SavingsEngine.summary($0, today: today).percentX100 }
        return MascotMessage.pick(gamblingFreeDays: gamblingFree?.days, protectionHealthy: healthy,
                                  justReachedMilestone: !newAchievements.isEmpty, goalProgressX100: goalP,
                                  hourOfDay: Calendar.current.component(.hour, from: now))
    }

    // MARK: - Lifecycle

    func bootstrap() async {
        startTicker()
        provisioning = ContinuityService.provisioning()
        let hadLocalData = Persistence.load() != nil
        let reinstall = ContinuityService.isReinstall(hasLocalData: hadLocalData)

        do {
            let identity = try DeviceIdentity.loadOrCreate()
            let api = APIClient(identity: identity, deviceID: data.deviceID ?? Keychain.get(.deviceID).flatMap { String(data: $0, encoding: .utf8) })
            self.api = api
            self.orchestrator = makeOrchestrator(api: api)
        } catch {
            errorKey = "error.no_secure_enclave"
        }

        if reinstall { await recoverAfterReinstall() }
        if let gap = ContinuityService.detectGap(lastAlive: data.lastAliveAt, now: .now, locked: isLocked, provisioning: provisioning) {
            data.interruptions.append(gap)
        }
        await syncWithServer()
        await refreshAvailability()
        if isLocked { await verifyAll() }
        await endLockIfDue()
        afterChange()
        await autoBackupIfDue()
    }

    func onForeground() async {
        now = .now
        await syncWithServer()
        if isLocked { await verifyAll() }
        await endLockIfDue()
        afterChange()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.now = .now
            }
        }
    }

    private func makeOrchestrator(api: APIClient) -> ProtectionOrchestrator {
        let probeLab = ProtectionLab(denyHosts: data.policy?.denyProbes ?? [], allowHosts: data.policy?.allowProbes ?? [])
        let financialDone = data.financialChecklist.values.filter { $0 }.count >= 3
        let guardian = data.guardianPaired
        let adapters: [any LayerAdapter] = [
            DNSAdapter(config: { try await api.dnsConfig() }, probe: { await probeLab.dnsProbe() }),
            URLFilterAdapter(pir: Self.pirConfig(), probe: { await probeLab.urlFilterProbe() }),
            SafariAdapter(),
            ScreenTimeAdapter(layer: .screenTimeApps),
            ScreenTimeAdapter(layer: .screenTimeWeb),
            ScreenTimeAdapter(layer: .installRestriction),
            ScreenTimeAdapter(layer: .removalRestriction),
            ChecklistAdapter(layer: .guardian, isConfirmed: { guardian }),
            ChecklistAdapter(layer: .financialChecklist, isConfirmed: { financialDone }),
        ]
        return ProtectionOrchestrator(adapters: adapters)
    }

    /// PIR deployment details come from Info.plist when the owner has deployed infra/pir.
    private static func pirConfig() -> URLFilterAdapter.PIRConfig? {
        let i = Bundle.main.infoDictionary ?? [:]
        guard let s = i["IGPIRServerURL"] as? String, let server = URL(string: s),
              let t = i["IGPIRIssuerURL"] as? String, let issuer = URL(string: t),
              let tok = i["IGPIRToken"] as? String, !tok.isEmpty else { return nil }
        return .init(serverURL: server, issuerURL: issuer, authToken: tok,
                     controlProviderBundleID: (Bundle.main.bundleIdentifier ?? "") + ".urlfilter")
    }

    // MARK: - Server sync

    private var bootID: String {
        var size = 0
        sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0)
        return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    func timeReading() -> TimeAuthority.Reading {
        data.time.read(wall: Date().timeIntervalSince1970, uptime: ProcessInfo.processInfo.systemUptime, boot: bootID)
    }

    func syncWithServer() async {
        guard let api, await api.isConfigured else { online = false; return }
        do {
            let t = try await api.serverTime()
            data.time.recordServerTime(t, uptime: ProcessInfo.processInfo.systemUptime, boot: bootID)
            if data.deviceID == nil {
                let id = try await api.register(locale: Locale.current.identifier)
                data.deviceID = id
                try? Keychain.set(Data(id.utf8), .deviceID)
            }
            let (p, env) = try await api.currentSession()
            // Server is authoritative, but merging can only make the local lock stricter.
            let merged = LockMerge.merge(local: data.lockSession?.reconciled(at: .now), backup: nil, server: p.session)
            if let s = p.session, merged?.id == s.id { data.lockEnvelope = env }
            data.lockSession = merged ?? p.session
            online = true
            await syncPolicy()
        } catch APIError.offline {
            online = false
        } catch {
            online = true
        }
        writeMirror()
        ContinuityService.storeAnchors(envelope: data.lockEnvelope, local: data.lockSession)
    }

    func syncPolicy() async {
        guard let api else { return }
        if let s = try? await PolicySync(api: api).run(current: data.policy) {
            data.policy = s
            orchestrator = makeOrchestrator(api: api)
        }
    }

    // MARK: - Availability & lock

    func refreshAvailability() async {
        var out: [ProtectionLayer: LayerAvailability] = [:]
        let probe = makeAvailabilityAdapters()
        for a in probe { out[a.layer] = await a.availability() }
        availability = out
        if !data.onboarded { return }
        if case .unconfigured = lock.phase { lock.send(.setupComplete) }
    }

    private func makeAvailabilityAdapters() -> [any LayerAdapter] {
        let lab = ProtectionLab(denyHosts: [], allowHosts: [])
        return [DNSAdapter(config: { throw LayerError.notDeployed }, probe: { await lab.dnsProbe() }),
                URLFilterAdapter(pir: Self.pirConfig(), probe: { .inconclusive }),
                SafariAdapter(), ScreenTimeAdapter(layer: .screenTimeApps), ScreenTimeAdapter(layer: .screenTimeWeb),
                ScreenTimeAdapter(layer: .installRestriction), ScreenTimeAdapter(layer: .removalRestriction)]
    }

    func requestScreenTimeAuthorization() async -> Bool {
        do { try await AuthorizationCenter.shared.requestAuthorization(for: .individual); await refreshAvailability(); return true }
        catch { errorKey = "error.screentime_denied"; return false }
    }

    func saveSelection(_ sel: FamilyActivitySelection) {
        IGShared.write(sel, .screenTimeSelection)
        if isLocked, let m = IGShared.read(LockMirror.self, .lockMirror) {
            // During a lock the picker may only ADD: union with what is already shielded.
            var merged = ShieldPolicy.loadSelection() ?? FamilyActivitySelection()
            merged.applicationTokens.formUnion(sel.applicationTokens)
            merged.categoryTokens.formUnion(sel.categoryTokens)
            merged.webDomainTokens.formUnion(sel.webDomainTokens)
            IGShared.write(merged, .screenTimeSelection)
            ShieldPolicy.apply(m, selection: merged, domains: ShieldPolicy.loadDomains())
        }
    }

    struct LockRequest {
        var duration: TimeInterval
        var layers: Set<ProtectionLayer>
        var commitment: LockSession.Commitment
    }

    func startLock(_ r: LockRequest) async {
        guard let api, let orchestrator, await api.isConfigured else {
            lock.send(.lockRequested(total: r.layers.count)); lock.send(.offline); return
        }
        lock.send(.lockRequested(total: r.layers.count))
        Haptics.press()
        let reading = timeReading()
        let endsAt = Date(timeIntervalSince1970: reading.estimate + r.duration)
        let layerNames = r.layers.map(\.rawValue).sorted()
        let selData = IGShared.url(.screenTimeSelection).flatMap { try? Data(contentsOf: $0) }
        let policyVersion = data.policy?.version ?? "none"
        do {
            // 1. Record the commitment server-side FIRST, so it exists even if the phone dies mid-activation.
            let (p, env) = try await api.createSession(
                endsAt: endsAt, layers: layerNames, commitment: r.commitment, policyVersion: policyVersion,
                configHash: PolicySync.configHash(layers: layerNames, policyVersion: policyVersion, selectionData: selData),
                timezone: TimeZone.current.identifier, consentVersion: Self.consentVersion)
            guard let s = p.session else { lock.send(.serverRejected("no_session")); return }
            data.lockSession = s; data.lockEnvelope = env; data.selectedLayers = layerNames
            writeMirror()
            ContinuityService.storeAnchors(envelope: env, local: s)
            save()

            // 2. Apply layers in order, verifying each.
            let plan = ActivationPlan(sessionID: s.id, layers: r.layers, endsAt: s.endDate, policyVersion: policyVersion)
            let report = await orchestrator.activate(plan) { layer, i in
                Task { @MainActor in self.lock.send(.layerStarted(layer, index: i)); Haptics.layerLocked() }
            }
            data.layerStates = report.states
            lock.send(.activationFinished(failed: report.failed, succeeded: report.succeeded))
            if report.failed.isEmpty { Haptics.success() } else { Haptics.warning() }
            await sendHealthReport()
            startLiveActivity(endsAt: s.endDate)
            afterChange()
            await autoBackupIfDue(force: true)
        } catch APIError.offline {
            lock.send(.offline)
        } catch APIError.http(_, let code) {
            lock.send(.serverRejected(code))
        } catch {
            lock.send(.serverRejected("unexpected"))
        }
    }

    func acknowledgeFailure() { lock.send(.acknowledgeFailure) }

    func extend(to newEnd: Date) async { await mutateSession("extend", ["ends_at": newEnd.timeIntervalSince1970]) }

    func addLayers(_ extra: Set<ProtectionLayer>) async {
        guard let s = data.lockSession else { return }
        let all = Set(s.layers).union(extra.map(\.rawValue))
        await mutateSession("layers", ["layers": all.sorted()])
        data.selectedLayers = all.sorted()
        if let orchestrator, let s2 = data.lockSession {
            let plan = ActivationPlan(sessionID: s2.id, layers: extra, endsAt: s2.endDate, policyVersion: s2.policyVersion)
            let report = await orchestrator.activate(plan) { _, _ in }
            mergeStates(report.states)
        }
        afterChange()
    }

    func requestRecovery(reason: String) async {
        await mutateSession("recovery", ["reason": reason])
        if let s = data.lockSession, s.state == .recoveryPending {
            lock.send(.recoveryRequested(effectiveAt: s.recovery?.effectiveAt.map { Date(timeIntervalSince1970: $0) }))
        }
    }

    func cancelRecovery() async {
        await mutateSession("recovery/cancel", [:])
        if data.lockSession?.state == .active { lock.send(.recoveryCancelled) }
    }

    /// Re-applies one failing layer (no server permission needed: repairing only adds protection).
    func repair(_ layer: ProtectionLayer) async {
        guard let orchestrator, let s = data.lockSession, s.state.isLocked else { return }
        lock.send(.repairStarted(layer))
        let plan = ActivationPlan(sessionID: s.id, layers: [layer], endsAt: s.endDate, policyVersion: s.policyVersion)
        let report = await orchestrator.activate(plan) { _, _ in }
        mergeStates(report.states)
        lock.send(.repairEnded)
        await verifyAll()
    }

    private func mutateSession(_ action: String, _ body: [String: Any]) async {
        guard let api, let s = data.lockSession else { return }
        busy = true; defer { busy = false }
        do {
            let bodyData = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            let (p, env) = try await api.mutate(s.id, action, jsonBody: bodyData)
            if let ns = p.session { data.lockSession = ns; data.lockEnvelope = env }
            writeMirror()
            ContinuityService.storeAnchors(envelope: data.lockEnvelope, local: data.lockSession)
            afterChange()
        } catch APIError.http(_, let code) { errorKey = "server.\(code)" }
        catch { errorKey = "error.offline" }
    }

    private func mergeStates(_ states: [LayerState]) {
        for st in states {
            if let i = data.layerStates.firstIndex(where: { $0.layer == st.layer }) { data.layerStates[i] = st } else { data.layerStates.append(st) }
        }
    }

    func verifyAll() async {
        guard let orchestrator, let s = data.lockSession, s.state.isLocked else { return }
        let plan = ActivationPlan(sessionID: s.id, layers: selected, endsAt: s.endDate, policyVersion: s.policyVersion)
        let states = await orchestrator.verifyAll(plan)
        mergeStates(states)
        let failing = Set(states.filter { $0.health == .failed || $0.health == .requiresAction }.map(\.layer))
        lock.send(.healthChanged(failing: failing))
        trackLayerInterruptions(failing: failing)
        await sendHealthReport()
    }

    private func trackLayerInterruptions(failing: Set<ProtectionLayer>) {
        let open = data.interruptions.indices.filter { data.interruptions[$0].kind == .layerFailed && data.interruptions[$0].to == nil }
        for i in open where !failing.contains(where: { $0.rawValue == data.interruptions[i].layer }) { data.interruptions[i].to = .now }
        for l in failing where !open.contains(where: { data.interruptions[$0].layer == l.rawValue }) {
            data.interruptions.append(Interruption(kind: .layerFailed, from: .now, to: nil, layer: l.rawValue))
        }
    }

    private func sendHealthReport() async {
        guard let api, data.deviceID != nil else { return }
        var layers: [String: String] = [:]
        for st in data.layerStates where selected.contains(st.layer) { layers[st.layer.rawValue] = st.health.rawValue }
        guard !layers.isEmpty, let receipt = try? await api.healthReport(layers) else { return }
        data.receipts.append(receipt)
        // keep the best receipt per UTC day (fewer bytes in backups; days are what count)
        var byDay: [Int: SignedEnvelope] = [:]
        for r in data.receipts {
            guard let p = try? r.verified(ProtectionReceiptPayload.self, keys: serverKeys) else { continue }
            let verifiedCount = p.layers.values.filter { $0 == "verified" }.count
            if let old = byDay[p.utc_day], let op = try? old.verified(ProtectionReceiptPayload.self, keys: serverKeys),
               op.layers.values.filter({ $0 == "verified" }).count >= verifiedCount { continue }
            byDay[p.utc_day] = r
        }
        data.receipts = byDay.keys.sorted().compactMap { byDay[$0] }
    }

    /// Ends the lock only when the server-anchored clock (or a long offline grace) says so.
    func endLockIfDue() async {
        guard let s = data.lockSession, data.cleanedSessionID != s.id else { return }
        let reading = timeReading()
        var reconciled = s
        if s.state.isLocked {
            // Not ended by the server yet: decide from the server-anchored clock only.
            let r = s.reconciled(at: Date(timeIntervalSince1970: reading.estimate))
            let clockEnded = TimeAuthority.verdict(endsAt: s.endsAt, reading: reading) == .ended
            let recoveryEnded = r.state == .endedRecovery && reading.confidence == .serverAnchored
            guard clockEnded || recoveryEnded else { return }
            reconciled = r
        }
        if let orchestrator { _ = await orchestrator.cleanup(sessionID: s.id, layers: Set(s.layers.compactMap(ProtectionLayer.init(rawValue:)))) }
        ShieldPolicy.clear()
        data.locksCompleted += 1
        data.longestLockDays = max(data.longestLockDays, Int((s.endsAt - s.startsAt) / 86_400))
        data.lockSession = reconciled
        data.cleanedSessionID = s.id
        lock.send(.sessionEnded)
        lock.send(.setupComplete)
        writeMirror()
        ContinuityService.clearAnchors()
        endLiveActivity()
        afterChange()
    }

    // MARK: - Reinstall / continuity

    private func recoverAfterReinstall() async {
        let (anchored, env) = ContinuityService.recoverAnchoredLock(serverKeys: serverKeys, now: .now)
        data.interruptions.append(Interruption(kind: .reinstall, from: data.lastAliveAt ?? .now, to: .now))
        // Automatic full restore when both the iCloud backup and the (iCloud Keychain) code exist.
        if let code = BackupService.recoveryCode(createIfMissing: false, sync: false),
           let blob = await BackupService.readICloudLatest(),
           let payload = try? BackupService.open(blob, codeText: code.formatted) {
            await restore(payload)
        }
        if let anchored, anchored.state.isLocked {
            data.lockSession = LockMerge.merge(local: data.lockSession, backup: nil, server: anchored)
            if data.lockEnvelope == nil { data.lockEnvelope = env }
            data.selectedLayers = Array(Set(data.selectedLayers).union(anchored.layers)).sorted()
            data.onboarded = true
            reinstallRecovered = data.lockSession
            lock = LockStateMachine(phase: Self.phase(for: data))
        }
        save()
    }

    /// After reinstall, device-bound layers (Screen Time authorization, NE configurations)
    /// must be re-applied by the user; the lock's original deadline is already restored.
    func reapplyAfterRestore() async {
        _ = await requestScreenTimeAuthorization()
        guard let orchestrator, let s = data.lockSession, s.state.isLocked else { return }
        let plan = ActivationPlan(sessionID: s.id, layers: selected, endsAt: s.endDate, policyVersion: s.policyVersion)
        let report = await orchestrator.activate(plan) { _, _ in }
        mergeStates(report.states)
        lock = LockStateMachine(phase: Self.phase(for: data))
        reinstallRecovered = nil
        afterChange()
    }

    // MARK: - Backup & restore

    func createBackupFile() throws -> URL {
        guard let code = BackupService.recoveryCode(createIfMissing: true, sync: data.settings.autoBackupToICloud) else { throw BackupService.RestoreError.wrongCode }
        let blob = try BackupService.seal(data, code: code)
        data.lastBackupAt = .now; data.backupCreated = true
        afterChange()
        return try BackupService.exportFile(blob)
    }

    func autoBackupIfDue(force: Bool = false) async {
        guard data.settings.autoBackupToICloud, data.onboarded else { return }
        if !force, let last = data.lastICloudBackupAt, Date().timeIntervalSince(last) < 20 * 3600 { return }
        guard let code = BackupService.recoveryCode(createIfMissing: true, sync: true),
              let blob = try? BackupService.seal(data, code: code) else { return }
        if await BackupService.writeICloud(blob) {
            data.lastICloudBackupAt = .now; data.backupCreated = true; save()
        }
    }

    func restore(from blob: Data, code: String) async -> Bool {
        do { await restore(try BackupService.open(blob, codeText: code)); return true }
        catch let e as BackupService.RestoreError { errorKey = "restore.error.\(e)"; return false }
        catch { errorKey = "restore.error.corrupted"; return false }
    }

    private func restore(_ payload: BackupPayload) async {
        var serverLock: LockSession?
        if let api, await api.isConfigured, let r = try? await api.currentSession() { serverLock = r.0.session }
        let plan = RestorePlanner.plan(backup: payload, localLock: data.lockSession, localLayers: data.selectedLayers,
                                       localGoals: data.goals, localJournal: data.journal, serverLock: serverLock,
                                       serverKeys: serverKeys, now: .now)
        restoreNotes = BackupService.apply(payload, plan: plan, to: &data, now: .now)
        lock = LockStateMachine(phase: Self.phase(for: data))
        if plan.lock?.state.isLocked == true { reinstallRecovered = plan.lock }
        writeMirror()
        ContinuityService.storeAnchors(envelope: data.lockEnvelope, local: data.lockSession)
        afterChange()
    }

    // MARK: - Savings

    func upsertGoal(_ g: SavingsGoal, image: UIImage?) throws {
        try g.validate()
        var g = g
        if let image {
            let name = "goal-\(g.id.uuidString.prefix(8)).jpg"
            if let jpg = image.ig_downscaled(maxSide: 768).jpegData(compressionQuality: 0.8), let u = IGShared.imageURL(name) {
                IGShared.writeData(jpg, to: u); g.imageFileName = name
            }
        }
        g.updatedAt = .now
        if let i = data.goals.firstIndex(where: { $0.id == g.id }) { data.goals[i] = g } else { data.goals.append(g) }
        afterChange()
    }

    func archiveGoal(_ id: UUID) { if let i = data.goals.firstIndex(where: { $0.id == id }) { data.goals[i].archived = true; afterChange() } }
    func deleteGoal(_ id: UUID) { data.goals.removeAll { $0.id == id }; afterChange() }

    enum TxError: Error { case insufficient, zero, tooLarge }

    func addTransaction(goal id: UUID, amount: Int, day: CalendarDay, note: String?) throws {
        guard let i = data.goals.firstIndex(where: { $0.id == id }) else { return }
        guard amount != 0 else { throw TxError.zero }
        guard abs(amount) <= Money.maxMinorUnits else { throw TxError.tooLarge }
        if amount < 0, !data.goals[i].canWithdraw(-amount, on: max(day, today)) { throw TxError.insufficient }
        data.goals[i].transactions.append(SavingsTransaction(day: day, amount: amount, note: note?.isEmpty == true ? nil : note))
        data.goals[i].updatedAt = .now
        afterChange()
    }

    func deleteTransaction(goal id: UUID, tx: UUID) {
        guard let i = data.goals.firstIndex(where: { $0.id == id }) else { return }
        data.goals[i].transactions.removeAll { $0.id == tx }
        afterChange()
    }

    func upsertIncome(goal id: UUID, _ inc: ExpectedIncome) {
        guard let i = data.goals.firstIndex(where: { $0.id == id }) else { return }
        if let j = data.goals[i].incomes.firstIndex(where: { $0.id == inc.id }) { data.goals[i].incomes[j] = inc } else { data.goals[i].incomes.append(inc) }
        afterChange()
    }

    func deleteIncome(goal id: UUID, income: UUID) {
        guard let i = data.goals.firstIndex(where: { $0.id == id }) else { return }
        data.goals[i].incomes.removeAll { $0.id == income }
        afterChange()
    }

    func toggleChecklist(_ key: String) { data.financialChecklist[key] = !(data.financialChecklist[key] ?? false); afterChange() }

    // MARK: - Journey

    func setGamblingFreeStart(_ d: Date) { data.journal.gamblingFreeSince = min(d, .now); afterChange() }
    func recordEpisode(at: Date, note: String?) {
        data.journal.episodes.append(.init(at: min(at, .now), note: note)); afterChange()
    }
    func setPreviousWeeklySpend(_ m: Money?) { data.journal.previousWeeklySpend = m; afterChange() }
    func addJournalEntry(mood: Int, text: String) { data.journalEntries.append(JournalEntry(at: .now, mood: mood, text: text)); afterChange() }
    func deleteJournalEntry(_ id: UUID) { data.journalEntries.removeAll { $0.id == id }; afterChange() }
    func breathingCompleted() { data.breathingSessions += 1; afterChange() }
    func labPassed() { data.labTestsPassed += 1; afterChange() }

    func runLab() async {
        let lab = ProtectionLab(denyHosts: data.policy?.denyProbes ?? [], allowHosts: data.policy?.allowProbes ?? [])
        guard lab.isConfigured else { errorKey = "lab.not_configured"; return }
        busy = true; defer { busy = false }
        var r: [ProtectionLab.Result] = []
        if selected.contains(.dns) || !isLocked { r.append(.init(test: .dns, outcome: await lab.dnsProbe(), at: .now)) }
        if selected.contains(.urlFilter) || !isLocked { r.append(.init(test: .urlFilter, outcome: await lab.urlFilterProbe(), at: .now)) }
        labResults = r
        if r.contains(where: { $0.outcome == .blocked }) { labPassed() }
    }

    // MARK: - Settings

    func updateSettings(_ f: (inout AppSettingsSnapshot) -> Void) { f(&data.settings); afterChange() }
    func finishOnboarding() { data.onboarded = true; lock.send(.setupComplete); afterChange() }

    func pairGuardian() async -> (String, Date)? {
        guard let api else { return nil }
        return try? await api.pairingCode()
    }

    func exportServerData() async -> Data? { try? await api?.exportMyData() }

    /// GDPR erasure of everything the server holds. The on-device lock keeps running until
    /// its end date (it then relies on the device clock plus the offline grace period).
    func deleteServerData() async {
        guard let api else { return }
        do {
            try await api.deleteMe()
            data.deviceID = nil
            data.receipts = []
            Keychain.delete(.deviceID)
            afterChange()
        } catch { errorKey = "error.offline" }
    }

    // MARK: - After every change

    func afterChange() {
        now = .now
        data.lastAliveAt = .now
        updateAchievements()
        save()
        writeShieldSnapshot()
        writeWidgetSnapshot()
        let reminders = provisioning?.reminderDates(now: .now) ?? []
        let (settings, goals, today, end, last) = (data.settings, data.goals, today, isLocked ? data.lockSession?.endDate : nil, data.lastBackupAt)
        Task { await NotificationService.reschedule(settings: settings, goals: goals, today: today, lockEndsAt: end,
                                                     profileReminders: reminders, lastBackupAt: last) }
    }

    func save() { Persistence.save(data) }

    private func updateAchievements() {
        let gf = gamblingFree
        let goalSums = data.goals.map { SavingsEngine.summary($0, today: today) }
        let milestones = data.goals.reduce(0) { acc, g in acc + SavingsEngine.milestones(g).values.compactMap { $0 }.count }
        let streak = data.goals.map { SavingsEngine.streak($0.transactions, today: today).longestWeeks }.max() ?? 0
        let inputs = AchievementInputs(
            gamblingFreeDays: gf?.days ?? 0, longestGamblingFreeDays: (gf?.longestSeconds ?? 0) / 86_400,
            verifiedProtectionLongest: protectionStreak.longestDays, completedLabTests: data.labTestsPassed,
            locksCompleted: data.locksCompleted + (isLocked ? 1 : 0), longestLockDays: max(data.longestLockDays, currentLockDays),
            goalsCreated: data.goals.count, goalsCompleted: goalSums.filter(\.completed).count,
            savingStreakLongestWeeks: streak, savingsMilestonesReached: milestones,
            financialChecklistDone: data.financialChecklist.values.filter { $0 }.count,
            breathingSessions: data.breathingSessions, backupCreated: data.backupCreated)
        for a in AchievementCatalog.earned(inputs) where data.achievementsEarned[a.id] == nil {
            data.achievementsEarned[a.id] = .now
            if !data.settings.reduceCelebrations { newAchievements.append(a) }
        }
    }

    private var currentLockDays: Int {
        guard let s = data.lockSession, s.state.isLocked else { return 0 }
        return Int((min(now.timeIntervalSince1970, s.endsAt) - s.startsAt) / 86_400)
    }

    private func writeMirror() {
        guard let s = data.lockSession else { return }
        IGShared.write(LockMirror(sessionID: s.id, endsAt: s.endsAt, layers: s.layers, state: s.state.rawValue,
                                  updatedAt: Date().timeIntervalSince1970), .lockMirror)
    }

    private func writeShieldSnapshot() {
        var title = String(localized: "shield.title")
        var subtitle = String(localized: "shield.subtitle.generic")
        var image: String?
        if let g = primaryGoal {
            let sum = SavingsEngine.summary(g, today: today)
            title = String(format: String(localized: "shield.title.goal"), g.name)
            subtitle = String(format: String(localized: "shield.subtitle.goal"), sum.percentX100 / 100,
                              Money(minorUnits: sum.balance, currency: g.currency).formatted(),
                              Money(minorUnits: g.target, currency: g.currency).formatted())
            image = g.imageFileName
        }
        if let d = gamblingFree?.days, d > 0 { subtitle += "\n" + String(format: String(localized: "shield.days_free"), d) }
        IGShared.write(ShieldSnapshot(title: title, subtitle: subtitle, goalImageFile: image,
                                      primaryButton: String(localized: "shield.button.close"),
                                      secondaryButton: String(localized: "shield.button.support"),
                                      hideDetails: data.hideGoalOnShield), .shieldSnapshot)
    }

    private func writeWidgetSnapshot() {
        let g = primaryGoal
        IGShared.write(WidgetSnapshot(
            lockEndsAt: isLocked ? data.lockSession?.endsAt : nil, statusKey: "status.\(overall.rawValue)",
            gamblingFreeSince: gamblingFree?.currentStart.timeIntervalSince1970, goalName: g?.name,
            goalPercentX100: g.map { SavingsEngine.summary($0, today: today).percentX100 }, goalImageFile: g?.imageFileName,
            updatedAt: Date().timeIntervalSince1970), .widgetSnapshot)
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Live Activity

    private func startLiveActivity(endsAt: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = LockActivityAttributes.ContentState(endsAt: endsAt, statusKey: "status.\(overall.rawValue)")
        _ = try? Activity.request(attributes: LockActivityAttributes(startedAt: .now), content: .init(state: state, staleDate: endsAt))
    }

    private func endLiveActivity() {
        Task { for a in Activity<LockActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
    }
}

extension UIImage {
    func ig_downscaled(maxSide: CGFloat) -> UIImage {
        let s = max(size.width, size.height)
        guard s > maxSide else { return self }
        let k = maxSide / s
        let target = CGSize(width: size.width * k, height: size.height * k)
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
