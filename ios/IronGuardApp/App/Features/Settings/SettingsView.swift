import BackupCore
import DesignSystem
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { BackupView() } label: { row(.backup, "settings.backup", detail: backupDetail) }
                    NavigationLink { ContinuityView() } label: { row(.unlockClock, "settings.continuity", detail: profileDetail) }
                    NavigationLink { RenewalTutorialView() } label: { row(.wrench, "settings.renewal", detail: nil) }
                }
                Section {
                    NavigationLink { GuardianView() } label: { row(.people, "settings.guardian", detail: model.data.guardianPaired ? Text("guardian.paired") : nil) }
                    NavigationLink { RemindersView() } label: { row(.bell, "settings.reminders", detail: nil) }
                    Picker(selection: Binding(get: { model.currency }, set: { c in model.updateSettings { $0.currency = c } })) {
                        ForEach(supportedCurrencies, id: \.self) { Text($0) }
                    } label: { row(.card, "settings.currency", detail: nil) }
                    Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
                        row(.globe, "settings.language", detail: Text(Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? ""))
                    }
                }
                Section {
                    NavigationLink { PrivacyView() } label: { row(.key, "settings.privacy", detail: nil) }
                    NavigationLink { LimitationsView() } label: { row(.question, "settings.limits", detail: nil) }
                }
                Section { Text("settings.about \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(IG.Font.caption) }
            }
            .navigationTitle(Text("tab.settings"))
        }
    }

    private var backupDetail: Text? {
        guard let d = model.data.lastBackupAt ?? model.data.lastICloudBackupAt else { return Text("backup.never") }
        return Text(d, style: .relative)
    }

    private var profileDetail: Text? {
        guard let p = model.provisioning else { return nil }
        switch p.urgency(now: model.now) {
        case .fine: return nil
        case .soon(let d): return Text("profile.days_left \(d)")
        case .urgent(let h): return Text("profile.hours_left \(h)")
        case .expired: return Text("profile.expired")
        }
    }

    private func row(_ icon: IGIcon, _ key: LocalizedStringKey, detail: Text?) -> some View {
        HStack(spacing: IG.Space.m) {
            icon.view(size: 22, color: IG.Palette.guardTeal)
            Text(key)
            Spacer()
            if let detail { detail.font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted) }
        }
    }
}

// MARK: - Backup & restore

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var code: RecoveryCode?
    @State private var revealed = false
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var importedData: Data?
    @State private var codeInput = ""
    @State private var confirmNewCode = false
    @State private var restoredOK = false

    var body: some View {
        List {
            Section {
                SpeechBubble(mood: .protected, text: "backup.ferro")
            } footer: { Text("backup.lock_note") }

            Section("backup.code") {
                if let code {
                    Text(revealed ? code.formatted : String(repeating: "•", count: 20))
                        .font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                        .accessibilityLabel(Text(revealed ? LocalizedStringKey(code.formatted) : "backup.code.hidden"))
                    HStack {
                        Button(revealed ? "backup.hide" : "backup.reveal") { revealed.toggle() }
                        Spacer()
                        Button("backup.copy") { UIPasteboard.general.setItems([[UTType.plainText.identifier: code.formatted]], options: [.expirationDate: Date().addingTimeInterval(120)]) }
                    }
                    Text("backup.code.explain").font(IG.Font.caption)
                    Button("backup.new_code", role: .destructive) { confirmNewCode = true }
                } else {
                    Button("backup.create_code") { code = BackupService.recoveryCode(createIfMissing: true, sync: model.data.settings.autoBackupToICloud) }
                }
            }

            Section("backup.now") {
                Button { exportURL = try? model.createBackupFile() } label: { Label { Text("backup.export") } icon: { IGIcon.backup.view(size: 18, color: IG.Palette.guardTeal) } }
                if let exportURL { ShareLink(item: exportURL) { Label { Text("backup.share_file") } icon: { Image(systemName: "square.and.arrow.up") } } }
                Toggle("backup.icloud_auto", isOn: Binding(get: { model.data.settings.autoBackupToICloud },
                                                         set: { v in model.updateSettings { $0.autoBackupToICloud = v } }))
                if let t = model.data.lastICloudBackupAt { Text("backup.icloud_last \(t, style: .relative)").font(IG.Font.caption) }
                Button("backup.icloud_now") { Task { await model.autoBackupIfDue(force: true) } }
            }

            Section("backup.restore") {
                Button("backup.restore_file") { importing = true }
                Button("backup.restore_icloud") { Task { importedData = await BackupService.readICloudLatest() } }
                if importedData != nil {
                    TextField("backup.enter_code", text: $codeInput).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    Button("backup.restore_go") {
                        Task { if let d = importedData { restoredOK = await model.restore(from: d, code: codeInput) } }
                    }
                }
                Text("backup.restore.rules").font(IG.Font.caption)
            }
            if restoredOK || !model.restoreNotes.isEmpty {
                Section("backup.restore.result") {
                    if restoredOK { Text("backup.restore.done") }
                    ForEach(model.restoreNotes, id: \.self) { Text(LocalizedStringKey($0)).font(IG.Font.caption) }
                }
            }
        }
        .navigationTitle(Text("settings.backup"))
        .onAppear { code = BackupService.recoveryCode(createIfMissing: false, sync: false) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result, url.startAccessingSecurityScopedResource() {
                defer { url.stopAccessingSecurityScopedResource() }
                importedData = try? Data(contentsOf: url)
            }
        }
        .confirmationDialog(Text("backup.new_code.confirm"), isPresented: $confirmNewCode, titleVisibility: .visible) {
            Button("backup.new_code", role: .destructive) {
                code = BackupService.replaceRecoveryCode(sync: model.data.settings.autoBackupToICloud)
                Task { await model.autoBackupIfDue(force: true) }
            }
        } message: { Text("backup.new_code.warning") }
    }
}

// MARK: - Continuity (certificate / provisioning expiry)

struct ContinuityView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            if let p = model.provisioning {
                Section("profile.status") {
                    LabeledContent { Text(p.expirationDate, format: .dateTime.day().month(.wide).year().hour().minute()) } label: { Text("profile.expires") }
                    switch p.urgency(now: model.now) {
                    case .fine: StatusPill(.verified, "profile.fine")
                    case .soon(let d): StatusPill(.action, "profile.days_left \(d)")
                    case .urgent(let h): StatusPill(.failed, "profile.hours_left \(h)")
                    case .expired: StatusPill(.failed, "profile.expired")
                    }
                    if p.isFreeTeamLikely { Text("profile.free_team").font(IG.Font.caption) }
                    NavigationLink("settings.renewal") { RenewalTutorialView() }
                }
            } else {
                Section { Text("profile.none") }
            }
            Section("continuity.survives") {
                ForEach(["continuity.dns_profile", "continuity.server_lock", "continuity.backups", "continuity.financial"], id: \.self) { key in
                    Label { Text(LocalizedStringKey(key)) } icon: { IGIcon.checkShield.view(size: 16, color: IG.Palette.guardTeal) }
                }
            }
            Section("continuity.stops") {
                ForEach(["continuity.app_layers", "continuity.url_filter", "continuity.screen_time", "continuity.safari"], id: \.self) { key in
                    Label { Text(LocalizedStringKey(key)) } icon: { IGIcon.alert.view(size: 16, color: IG.Palette.amber) }
                }
            }
            Section { Text("continuity.honest") .font(IG.Font.caption) }
        }
        .navigationTitle(Text("settings.continuity"))
    }
}

struct RenewalTutorialView: View {
    var body: some View {
        List {
            Section { SpeechBubble(mood: .preparing, text: "renew.ferro") }
            Section("renew.steps") {
                ForEach(1...7, id: \.self) { i in
                    HStack(alignment: .top, spacing: IG.Space.m) {
                        Text("\(i)").font(IG.Font.headline).frame(width: 28, height: 28)
                            .background(Circle().fill(IG.Palette.mint))
                        Text(LocalizedStringKey("renew.step.\(i)"))
                    }
                }
            }
            Section("renew.after") { Text("renew.after.body") }
            Section { Text("renew.no_secrets").font(IG.Font.caption) }
        }
        .navigationTitle(Text("settings.renewal"))
    }
}

// MARK: - Guardian, reminders, privacy, limits

struct GuardianView: View {
    @Environment(AppModel.self) private var model
    @State private var code: (String, Date)?
    var body: some View {
        List {
            Section { Text("guardian.explain") }
            Section {
                if let code {
                    Text(code.0).font(.system(.title, design: .monospaced)).textSelection(.enabled)
                    Text("guardian.expires \(code.1, style: .relative)").font(IG.Font.caption)
                } else {
                    Button("guardian.make_code") { Task { code = await model.pairGuardian() } }
                }
            } footer: { Text("guardian.consent") }
        }
        .navigationTitle(Text("settings.guardian"))
    }
}

struct RemindersView: View {
    @Environment(AppModel.self) private var model
    private let weekdays = Calendar.current.weekdaySymbols
    var body: some View {
        Form {
            Section("reminders.savings") {
                Toggle("reminders.savings_on", isOn: Binding(get: { model.data.settings.savingsReminderHour != nil },
                    set: { v in model.updateSettings { $0.savingsReminderHour = v ? 19 : nil } }))
                if let h = model.data.settings.savingsReminderHour {
                    Stepper(value: Binding(get: { h }, set: { v in model.updateSettings { $0.savingsReminderHour = v } }), in: 6...22) {
                        Text("reminders.hour \(h)")
                    }
                    ForEach(1...7, id: \.self) { wd in
                        Toggle(weekdays[wd - 1], isOn: Binding(get: { model.data.settings.savingsReminderWeekdays.contains(wd) },
                            set: { v in model.updateSettings { s in if v { s.savingsReminderWeekdays.append(wd) } else { s.savingsReminderWeekdays.removeAll { $0 == wd } } } }))
                    }
                }
                Toggle("reminders.behind", isOn: Binding(get: { model.data.settings.behindScheduleAlerts }, set: { v in model.updateSettings { $0.behindScheduleAlerts = v } }))
            }
            Section("reminders.journey") {
                Toggle("reminders.checkin", isOn: Binding(get: { model.data.settings.checkInReminder }, set: { v in model.updateSettings { $0.checkInReminder = v } }))
            }
            Section("reminders.privacy") {
                Toggle("reminders.hide_details", isOn: Binding(get: { model.data.settings.hideDetailsOnLockScreen }, set: { v in model.updateSettings { $0.hideDetailsOnLockScreen = v } }))
                Toggle("reminders.hide_goal_shield", isOn: Binding(get: { model.data.hideGoalOnShield }, set: { v in model.data.hideGoalOnShield = v; model.afterChange() }))
                Toggle("reminders.reduce_celebrations", isOn: Binding(get: { model.data.settings.reduceCelebrations }, set: { v in model.updateSettings { $0.reduceCelebrations = v } }))
            }
        }
        .navigationTitle(Text("settings.reminders"))
    }
}

struct PrivacyView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?
    @State private var confirmDelete = false
    var body: some View {
        List {
            Section { Text("privacy.summary") }
            Section("privacy.on_device") { Text("privacy.on_device.body") }
            Section("privacy.server") {
                Text("privacy.server.body")
                Button("privacy.export") {
                    Task {
                        if let d = await model.exportServerData() {
                            let u = FileManager.default.temporaryDirectory.appendingPathComponent("ironguard-server-data.json")
                            try? d.write(to: u); exportURL = u
                        }
                    }
                }
                if let exportURL { ShareLink(item: exportURL) { Text("privacy.share_export") } }
                Button("privacy.delete", role: .destructive) { confirmDelete = true }
                Text("privacy.delete.note").font(IG.Font.caption)
            }
            Section("privacy.telemetry") {
                Toggle("privacy.telemetry_on", isOn: Binding(get: { model.data.settings.telemetryOptIn }, set: { v in model.updateSettings { $0.telemetryOptIn = v } }))
                Text("privacy.telemetry.body").font(IG.Font.caption)
            }
        }
        .navigationTitle(Text("settings.privacy"))
        .confirmationDialog(Text("privacy.delete.confirm"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("privacy.delete", role: .destructive) { Task { await model.deleteServerData() } }
        } message: { Text("privacy.delete.note") }
    }
}

struct LimitationsView: View {
    var body: some View {
        List {
            ForEach(["limits.no_total", "limits.vpn", "limits.other_browsers", "limits.offline_land", "limits.expiry", "limits.screen_time_off", "limits.counts"], id: \.self) {
                Text(LocalizedStringKey($0))
            }
        }
        .navigationTitle(Text("settings.limits"))
    }
}
