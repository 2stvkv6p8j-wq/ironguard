import DesignSystem
import IGCore
import PhotosUI
import SavingsCore
import SwiftUI

/// Currencies offered for goals. EUR is the default; amounts in different currencies are
/// never converted or summed (IronGuard has no exchange-rate feed and no bank access).
let supportedCurrencies = ["EUR", "USD", "GBP", "SEK", "NOK", "DKK", "PLN", "CHF", "CZK", "HUF", "RON", "BGN", "UAH", "JPY"]

struct GoalEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let goal: SavingsGoal?

    @State private var name = ""
    @State private var targetText = ""
    @State private var startText = ""
    @State private var currency = "EUR"
    @State private var hasDeadline = true
    @State private var deadline = Date().addingTimeInterval(180 * 86_400)
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var error: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotosPicker(selection: $photo, matching: .images) {
                            ZStack {
                                if let image { Image(uiImage: image).resizable().scaledToFill() }
                                else if let goal { GoalImage(goal: goal) }
                                else { ZStack { IG.Palette.foxCream; IGIcon.plus.view(size: 28, color: IG.Palette.foxOrange) } }
                            }
                            .frame(width: 120, height: 120).clipShape(Circle())
                        }
                        .accessibilityLabel(Text("goal.photo"))
                        Spacer()
                    }
                    Text("goal.photo.hint").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
                Section {
                    TextField("goal.name", text: $name)
                    Picker("goal.currency", selection: $currency) { ForEach(supportedCurrencies, id: \.self) { Text($0) } }
                    TextField("goal.target", text: $targetText).keyboardType(.decimalPad)
                    TextField("goal.starting", text: $startText).keyboardType(.decimalPad)
                }
                Section {
                    Toggle("goal.has_deadline", isOn: $hasDeadline)
                    if hasDeadline { DatePicker("goal.deadline_label", selection: $deadline, in: Date()..., displayedComponents: .date) }
                }
                if let error { Section { Text(error).foregroundStyle(IG.Palette.coral) } }
            }
            .navigationTitle(Text(goal == nil ? "goal.new" : "goal.edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("common.save") { save() } }
            }
            .onAppear(perform: load)
            .onChange(of: photo) { _, item in
                Task { if let d = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: d) { image = img } }
            }
        }
    }

    private func load() {
        guard let g = goal else { currency = model.currency; return }
        name = g.name; currency = g.currency
        targetText = plainAmount(g.target, g.currency)
        startText = g.startingBalance == 0 ? "" : plainAmount(g.startingBalance, g.currency)
        hasDeadline = g.deadline != nil
        if let d = g.deadline { deadline = d.startDate(in: .current) }
    }

    private func save() {
        guard let target = Money.parse(targetText, currency: currency) else { error = "goal.error.target"; return }
        let start = startText.isEmpty ? Money(minorUnits: 0, currency: currency) : Money.parse(startText, currency: currency)
        guard let start else { error = "goal.error.starting"; return }
        var g = goal ?? SavingsGoal(name: name, currency: currency, target: target.minorUnits, createdDay: model.today)
        g.name = name.trimmingCharacters(in: .whitespaces)
        g.currency = currency
        g.target = target.minorUnits
        g.startingBalance = start.minorUnits
        g.deadline = hasDeadline ? CalendarDay(date: deadline, timeZone: .current) : nil
        do { try model.upsertGoal(g, image: image); dismiss() }
        catch SavingsGoal.ValidationError.emptyName { error = "goal.error.name" }
        catch SavingsGoal.ValidationError.targetTooLarge { error = "goal.error.too_large" }
        catch SavingsGoal.ValidationError.deadlineBeforeCreation { error = "goal.error.deadline" }
        catch { self.error = "goal.error.target" }
    }
}

struct TransactionEditorView: View {
    enum Kind: String, Identifiable { case deposit, withdrawal; var id: String { rawValue } }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let goal: SavingsGoal
    let kind: Kind
    @State private var amountText = ""
    @State private var date = Date()
    @State private var note = ""
    @State private var error: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("tx.amount", text: $amountText).keyboardType(.decimalPad).font(IG.Font.number)
                    DatePicker("tx.date", selection: $date, in: ...Date(), displayedComponents: .date)
                    TextField("tx.note", text: $note, axis: .vertical)
                }
                if kind == .withdrawal {
                    Section { Text("tx.withdraw.note").font(IG.Font.caption) }
                }
                if let error { Section { Text(error).foregroundStyle(IG.Palette.coral) } }
            }
            .navigationTitle(Text(kind == .deposit ? "tx.deposit" : "tx.withdraw"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("common.save") { save() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let m = Money.parse(amountText, currency: goal.currency), m.minorUnits > 0 else { error = "tx.error.amount"; return }
        let amount = kind == .deposit ? m.minorUnits : -m.minorUnits
        do {
            try model.addTransaction(goal: goal.id, amount: amount, day: CalendarDay(date: date, timeZone: .current), note: note)
            if kind == .deposit { Haptics.success() }
            dismiss()
        } catch AppModel.TxError.insufficient { error = "tx.error.insufficient" }
        catch AppModel.TxError.tooLarge { error = "tx.error.too_large" }
        catch { self.error = "tx.error.amount" }
    }
}

struct IncomeEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let goal: SavingsGoal
    let income: ExpectedIncome?
    @State private var label = ""
    @State private var amountText = ""
    @State private var recurrence = ExpectedIncome.Recurrence.monthly
    @State private var first = Date()
    @State private var hasEnd = false
    @State private var end = Date().addingTimeInterval(365 * 86_400)
    @State private var allocation = 20.0
    @State private var error: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("income.label", text: $label)
                    TextField("income.amount", text: $amountText).keyboardType(.decimalPad)
                    Picker("income.recurrence", selection: $recurrence) {
                        ForEach(ExpectedIncome.Recurrence.allCases, id: \.self) { Text(LocalizedStringKey("recurrence.\($0.rawValue)")).tag($0) }
                    }
                    DatePicker(recurrence == .none ? "income.date" : "income.first", selection: $first, displayedComponents: .date)
                    if recurrence != .none {
                        Toggle("income.has_end", isOn: $hasEnd)
                        if hasEnd { DatePicker("income.end", selection: $end, in: first..., displayedComponents: .date) }
                    }
                }
                Section {
                    VStack(alignment: .leading) {
                        Text("income.allocation \(Int(allocation))")
                        Slider(value: $allocation, in: 0...100, step: 5)
                    }
                    Text("income.allocation.explain").font(IG.Font.caption).foregroundStyle(IG.Palette.inkMuted)
                }
                if income != nil {
                    Section { Button("common.delete", role: .destructive) { model.deleteIncome(goal: goal.id, income: income!.id); dismiss() } }
                }
                if let error { Section { Text(error).foregroundStyle(IG.Palette.coral) } }
            }
            .navigationTitle(Text(income == nil ? "income.add" : "income.edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("common.save") { save() } }
            }
            .onAppear {
                guard let i = income else { return }
                label = i.label; recurrence = i.recurrence; allocation = Double(i.allocationPercent)
                amountText = plainAmount(i.amount, goal.currency)
                first = i.firstDay.startDate(in: .current)
                if let e = i.endDay { hasEnd = true; end = e.startDate(in: .current) }
            }
        }
    }

    private func save() {
        guard !label.trimmingCharacters(in: .whitespaces).isEmpty else { error = "income.error.label"; return }
        guard let m = Money.parse(amountText, currency: goal.currency), m.minorUnits > 0 else { error = "tx.error.amount"; return }
        let inc = ExpectedIncome(id: income?.id ?? UUID(), label: label, amount: m.minorUnits,
                                 firstDay: CalendarDay(date: first, timeZone: .current), recurrence: recurrence,
                                 allocationPercent: Int(allocation),
                                 endDay: hasEnd && recurrence != .none ? CalendarDay(date: end, timeZone: .current) : nil)
        model.upsertIncome(goal: goal.id, inc)
        dismiss()
    }
}
