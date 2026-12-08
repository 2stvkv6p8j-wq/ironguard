import DesignSystem
import SwiftUI

/// Financial Shield: walls outside the phone. IronGuard never connects to a bank and never
/// asks for banking credentials; these are steps the user completes with their bank or the
/// state register, then ticks off here ("user confirmed").
struct FinancialShieldView: View {
    @Environment(AppModel.self) private var model
    @State private var showLetter = false

    struct Item: Identifiable { let id: String; let icon: IGIcon; let link: URL? }
    static let items: [Item] = [
        Item(id: "lv_register", icon: .flag, link: URL(string: "https://registrs.iaui.gov.lv/")),
        Item(id: "bank_block", icon: .card, link: nil),
        Item(id: "app_toggle", icon: .appGrid, link: nil),
        Item(id: "saved_cards", icon: .key, link: nil),
        Item(id: "crypto", icon: .slash, link: nil),
        Item(id: "trusted_person", icon: .people, link: nil),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: IG.Space.l) {
                SpeechBubble(mood: .protected, text: "fin.ferro")
                ForEach(Self.items) { item in
                    let done = model.data.financialChecklist[item.id] ?? false
                    IGCard(tint: done ? IG.Palette.mint : nil) {
                        VStack(alignment: .leading, spacing: IG.Space.s) {
                            HStack(alignment: .top, spacing: IG.Space.m) {
                                item.icon.view(size: 24, color: done ? IG.Palette.guardTeal : IG.Palette.amber)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(LocalizedStringKey("fin.\(item.id).title")).font(IG.Font.headline)
                                    Text(LocalizedStringKey("fin.\(item.id).body")).font(IG.Font.callout).foregroundStyle(IG.Palette.inkMuted)
                                }
                                Spacer()
                                Button { model.toggleChecklist(item.id) } label: {
                                    Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.title2)
                                        .foregroundStyle(done ? IG.Palette.guardTeal : IG.Palette.inkMuted)
                                }
                                .accessibilityLabel(Text(done ? "fin.mark_undone" : "fin.mark_done"))
                            }
                            if item.id == "bank_block" {
                                Button("fin.letter.open") { showLetter = true }.font(IG.Font.callout.weight(.semibold))
                            }
                            if let link = item.link {
                                Link(destination: link) { Text("fin.open_official") }.font(IG.Font.callout.weight(.semibold))
                            }
                        }
                    }
                }
                Text("fin.disclaimer").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
            }
            .padding()
        }
        .igBackground()
        .navigationTitle(Text("fin.title"))
        .sheet(isPresented: $showLetter) { BankLetterView() }
    }
}

/// Generates a polite request to the user's bank. Text only: copied or shared by the user
/// through their own banking channel. Nothing is sent by IronGuard.
struct BankLetterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var bank = ""
    @State private var accountHint = ""
    @State private var askDelay = true

    var letter: String {
        var parts = [String(format: String(localized: "letter.greeting"), bank.isEmpty ? String(localized: "letter.bank_placeholder") : bank),
                     String(localized: "letter.request")]
        if !accountHint.isEmpty { parts.append(String(format: String(localized: "letter.account"), accountHint)) }
        if askDelay { parts.append(String(localized: "letter.delay")) }
        parts.append(String(localized: "letter.confirm"))
        parts.append(String(format: String(localized: "letter.signoff"), name.isEmpty ? String(localized: "letter.name_placeholder") : name))
        return parts.joined(separator: "\n\n")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("letter.your_name", text: $name).textContentType(.name)
                    TextField("letter.bank_name", text: $bank)
                    TextField("letter.account_hint", text: $accountHint)
                    Toggle("letter.ask_delay", isOn: $askDelay)
                }
                Section { Text("letter.privacy").font(IG.Font.caption) }
                Section { Text(letter).font(IG.Font.callout).textSelection(.enabled) }
                Section {
                    ShareLink(item: letter) { Label { Text("letter.share") } icon: { Image(systemName: "square.and.arrow.up") } }
                    Button { UIPasteboard.general.string = letter } label: { Label { Text("letter.copy") } icon: { Image(systemName: "doc.on.doc") } }
                }
            }
            .navigationTitle(Text("fin.letter.open"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("common.done") { dismiss() } } }
        }
    }
}
