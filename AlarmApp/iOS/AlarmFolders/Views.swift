import SwiftUI
import AlarmCore

// MARK: - Home

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing: Item?
    @State private var router = Router.shared
    @State private var openFolder: Folder?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let statuses = model.statuses(now: context.date)
                List {
                    if let warning = model.warning {
                        Text(warning).font(.subheadline).foregroundStyle(.orange)
                    }
                    if let until = model.settings.pausedUntil, until > context.date {
                        HStack {
                            Text("Everything paused until \(until.formatted(.dateTime.month(.abbreviated).day()))")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                            Spacer()
                            Button("Resume") { model.update { $0.pausedUntil = nil } }
                        }
                    }
                    ForEach(model.folders) { folder in
                        FolderSection(folder: folder, statuses: statuses, now: context.date,
                                      onOpen: { openFolder = folder }, onEdit: { editing = $0 })
                    }
                    Button("+ New folder") { openFolder = model.addFolder() }
                }
                .listStyle(.insetGrouped)
            }
            .navigationTitle("Alarms")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = model.newItem(in: nil) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add alarm")
                }
            }
            .navigationDestination(item: $openFolder) { folder in
                FolderView(folderID: folder.id, onEdit: { editing = $0 })
            }
            .sheet(item: $editing) { item in
                ItemEditor(item: item, isNew: model.item(item.id) == nil)
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: Binding(
                get: { router.reRemindItemID.map(ReRemindTarget.init) },
                set: { router.reRemindItemID = $0?.id })) { target in
                ReRemindSheet(itemID: target.id)
                    .presentationDetents([.medium])
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.reconcile() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            model.reconcile()
        }
    }
}

struct FolderSection: View {
    @Environment(AppModel.self) private var model
    let folder: Folder
    let statuses: [UUID: AppModel.Status]
    let now: Date
    let onOpen: () -> Void
    let onEdit: (Item) -> Void

    var body: some View {
        let items = model.items(in: folder.id).sorted {
            (statuses[$0.id]?.next ?? .distantFuture) < (statuses[$1.id]?.next ?? .distantFuture)
        }
        Section {
            if let until = folder.pausedUntil, until > now {
                Text("Paused until \(until.formatted(.dateTime.month(.abbreviated).day())) · comes back on its own")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.orange)
            }
            ForEach(items) { item in
                Button { onEdit(item) } label: { ItemRow(item: item, status: statuses[item.id]) }
                    .buttonStyle(.plain)
            }
            if items.isEmpty { Text("No alarms yet").foregroundStyle(.secondary) }
        } header: {
            HStack {
                Button(action: onOpen) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: folder.colorHex)).frame(width: 10, height: 10)
                        Text("\(folder.emoji) \(folder.name)").font(.title3.weight(.bold)).foregroundStyle(.primary)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Toggle("All \(folder.name) alarms", isOn: Binding(
                    get: { folder.enabled },
                    set: { var f = folder; f.enabled = $0; model.save(f) }))
                .labelsHidden()
            }
            .textCase(nil)
        }
    }
}

struct ItemRow: View {
    let item: Item
    let status: AppModel.Status?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(timeText).font(.title2.weight(.bold)).monospacedDigit()
            }
            .frame(width: 92, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? "Alarm" : item.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                if let status {
                    Text(status.text).font(.footnote.weight(.semibold)).foregroundStyle(color(status.tone))
                }
            }
            Spacer(minLength: 0)
            Circle().fill(item.missLevel.color).frame(width: 12, height: 12)
                .accessibilityLabel("\(item.missLevel.rawValue) miss level")
        }
        .opacity(status?.tone == .off ? 0.5 : 1)
        .contentShape(Rectangle())
    }

    private var timeText: String {
        let d = Calendar.current.date(bySettingHour: item.time.hour, minute: item.time.minute, second: 0, of: .now) ?? .now
        return d.formatted(date: .omitted, time: .shortened)
    }

    private var subtitle: String {
        var parts = [item.recurrence.label, item.kind == .task ? "Task" : "Alarm"]
        if item.dailyUntilDone { parts.append("daily until done") }
        return parts.joined(separator: " · ")
    }

    private func color(_ tone: AppModel.Status.Tone) -> Color {
        switch tone {
        case .normal: .secondary
        case .paused: .orange
        case .open: .red
        case .off: .secondary
        }
    }
}

// MARK: - Add / edit

struct ItemEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var item: Item
    let isNew: Bool
    @State private var repeatMode: RepeatMode = .once
    @State private var date = Date()
    @State private var time = Date()
    @State private var days: Weekdays = []

    enum RepeatMode: String, CaseIterable, Identifiable {
        case once = "Once", daily = "Daily", weekdays = "Weekdays", weekly = "Weekly", custom = "Custom"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What's it for?", text: $item.title).font(.title3.weight(.semibold))
                    DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    if repeatMode == .once {
                        DatePicker("Date", selection: $date, displayedComponents: .date)
                    }
                }
                Section("How bad is it if I miss this?") {
                    HStack(spacing: 8) {
                        ForEach(MissLevel.allCases, id: \.self) { level in
                            Button { item.missLevel = level } label: {
                                VStack(spacing: 4) {
                                    Circle().fill(level.color).frame(width: 14, height: 14)
                                    Text(level.title).font(.headline)
                                    Text(level.detail).font(.caption2).multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity, minHeight: 80)
                                .background(item.missLevel == level ? level.color.opacity(0.15) : Color(.secondarySystemBackground),
                                            in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12)
                                    .stroke(item.missLevel == level ? level.color : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.missLevel == level ? .isSelected : [])
                        }
                    }
                }
                Section("Folder") {
                    Picker("Folder", selection: $item.folderID) {
                        ForEach(model.folders) { Text("\($0.emoji) \($0.name)").tag($0.id) }
                    }
                }
                Section("Repeat") {
                    Picker("Repeat", selection: $repeatMode) {
                        ForEach(RepeatMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if repeatMode == .weekly || repeatMode == .custom {
                        HStack {
                            ForEach(1...7, id: \.self) { wd in
                                let on = days.contains(calendarWeekday: wd)
                                Button(Calendar.current.veryShortWeekdaySymbols[wd - 1]) {
                                    if repeatMode == .weekly { days = Weekdays(calendarWeekday: wd) }
                                    else if on { days.remove(Weekdays(calendarWeekday: wd)) }
                                    else { days.insert(Weekdays(calendarWeekday: wd)) }
                                }
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(on ? Color.primary : Color(.secondarySystemBackground), in: Circle())
                                .foregroundStyle(on ? Color(.systemBackground) : .primary)
                                .buttonStyle(.plain)
                                .accessibilityLabel(Calendar.current.weekdaySymbols[wd - 1])
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
                Section("Type") {
                    Picker("Type", selection: $item.kind) {
                        Text("Alarm · rings once").tag(ItemKind.alarm)
                        Text("Task · until done").tag(ItemKind.task)
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField("Notes", text: $item.notes)
                    Toggle("On", isOn: $item.enabled)
                }
                if !isNew {
                    Section {
                        Button("Re-remind…") { dismiss(); Router.shared.reRemindItemID = item.id }
                        Button("Delete", role: .destructive) { model.deleteItem(item.id); dismiss() }
                    }
                }
            }
            .navigationTitle(isNew ? "New alarm" : "Edit alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.bold() }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        let cal = Calendar.current
        time = cal.date(bySettingHour: item.time.hour, minute: item.time.minute, second: 0, of: .now) ?? .now
        switch item.recurrence {
        case .once(let d):
            repeatMode = .once
            date = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day)) ?? .now
        case .weekly(let w):
            days = w
            repeatMode = w == .all ? .daily : w == .weekdays ? .weekdays : w.count == 1 ? .weekly : .custom
        }
    }

    private func save() {
        let cal = Calendar.current
        item.time = LocalTime(hour: cal.component(.hour, from: time), minute: cal.component(.minute, from: time))
        switch repeatMode {
        case .once: item.recurrence = .once(LocalDate(date, calendar: cal))
        case .daily: item.recurrence = .daily
        case .weekdays: item.recurrence = .weekly(.weekdays)
        case .weekly, .custom:
            item.recurrence = .weekly(days.isEmpty ? Weekdays(calendarWeekday: cal.component(.weekday, from: date)) : days)
        }
        // Editing a one-off back into the future makes it ring again.
        if case .once(let d) = item.recurrence,
           let when = cal.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: item.time.hour, minute: item.time.minute)),
           when > .now {
            item.doneThrough = nil
        }
        model.save(item)
        dismiss()
    }
}

// MARK: - Folder

struct FolderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let folderID: UUID
    let onEdit: (Item) -> Void
    @State private var pauseDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var confirmDelete = false

    private static let colors = ["#2563EB", "#16A34A", "#0D9488", "#DB2777", "#EA580C", "#7C3AED"]

    var body: some View {
        if let folder = model.folder(folderID) {
            let statuses = model.statuses()
            Form {
                Section {
                    HStack {
                        TextField("Emoji", text: binding(folder, \.emoji)).frame(width: 50).font(.title2)
                        TextField("Name", text: binding(folder, \.name)).font(.title2.weight(.bold))
                    }
                    HStack {
                        ForEach(Self.colors, id: \.self) { hex in
                            Button { var f = folder; f.colorHex = hex; model.save(f) } label: {
                                Circle().fill(Color(hex: hex)).frame(width: 36, height: 36)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: folder.colorHex == hex ? 3 : 0).padding(-4))
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Toggle("All alarms in folder", isOn: Binding(
                        get: { folder.enabled }, set: { var f = folder; f.enabled = $0; model.save(f) }))
                }
                Section {
                    if let until = folder.pausedUntil, until > .now {
                        Text("Paused until \(until.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.headline).foregroundStyle(.orange)
                        Button("Resume now") { var f = folder; f.resume(); model.save(f) }
                    }
                    DatePicker("Pause until", selection: $pauseDate, in: Date()..., displayedComponents: .date)
                    Button("Pause until \(pauseDate.formatted(.dateTime.month(.abbreviated).day()))") {
                        pause(folder, until: pauseDate)
                    }
                    HStack {
                        Button("Tomorrow") { pause(folder, days: 1) }.buttonStyle(.bordered)
                        Button("1 week") { pause(folder, days: 7) }.buttonStyle(.bordered)
                        Button("2 weeks") { pause(folder, days: 14) }.buttonStyle(.bordered)
                    }
                } header: { Text("Pause") } footer: {
                    Text("Alarms come back at the start of that day, even if you never open the app.")
                }
                Section("Alarms") {
                    ForEach(model.items(in: folderID)) { item in
                        Button { onEdit(item) } label: { ItemRow(item: item, status: statuses[item.id]) }.buttonStyle(.plain)
                    }
                    Button("+ Add alarm to this folder") { onEdit(model.newItem(in: folderID)) }
                }
                Section("Order") {
                    Button("Move up") { model.moveFolder(folderID, by: -1) }
                    Button("Move down") { model.moveFolder(folderID, by: 1) }
                }
                Section {
                    Button(confirmDelete ? "Tap again to delete folder and its \(model.items(in: folderID).count) alarms" : "Delete folder",
                           role: .destructive) {
                        if confirmDelete { model.deleteFolder(folderID); dismiss() } else { confirmDelete = true }
                    }
                    .disabled(model.folders.count <= 1)
                }
            }
            .navigationTitle(folder.name)
        }
    }

    private func binding(_ folder: Folder, _ path: WritableKeyPath<Folder, String>) -> Binding<String> {
        Binding(get: { folder[keyPath: path] }, set: { var f = folder; f[keyPath: path] = $0; model.save(f) })
    }

    private func pause(_ folder: Folder, days: Int) {
        pause(folder, until: Calendar.current.date(byAdding: .day, value: days, to: .now) ?? .now)
    }

    private func pause(_ folder: Folder, until date: Date) {
        var f = folder
        f.pause(untilDay: LocalDate(date, calendar: .current), calendar: .current)
        model.save(f)
    }
}

// MARK: - Re-remind

struct ReRemindSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("RE-REMIND").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text(model.item(itemID)?.title ?? "Alarm").font(.title2.weight(.bold))
            Group {
                Button("Again in \(model.settings.reRingHours) hours") { act(.againInHours) }
                Button("Again tomorrow, same time") { act(.tomorrow) }
                Button("Daily until done") { act(.dailyUntilDone) }
            }
            .buttonStyle(.bordered)
            Button("Mark done") { act(.done) }.buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    private func act(_ action: AppModel.ReRemind) {
        model.reRemind(itemID, action)
        dismiss()
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pauseDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now

    var body: some View {
        NavigationStack {
            Form {
                Section("High-miss tasks re-ring every") {
                    Stepper("\(model.settings.reRingHours) hours", value: Binding(
                        get: { model.settings.reRingHours },
                        set: { v in model.update { $0.reRingHours = v } }), in: 1...12)
                }
                Section("Pause everything") {
                    if let until = model.settings.pausedUntil, until > .now {
                        Text("Paused until \(until.formatted(.dateTime.month(.abbreviated).day()))").foregroundStyle(.orange)
                        Button("Resume now") { model.update { $0.pausedUntil = nil } }
                    }
                    DatePicker("Until", selection: $pauseDate, in: Date()..., displayedComponents: .date)
                    Button("Pause everything until \(pauseDate.formatted(.dateTime.month(.abbreviated).day()))") {
                        let start = Calendar.current.startOfDay(for: pauseDate)
                        model.update { $0.pausedUntil = start }
                    }
                }
                Section {
                    Button("Test alarm in 1 minute") { model.addTestAlarm(); dismiss() }
                } header: { Text("Testing") } footer: {
                    Text("Adds a high-miss task to your first folder so you can try the real alarm, Re-remind and re-rings.")
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Helpers

extension MissLevel {
    var color: Color {
        switch self {
        case .low: Color(red: 0.09, green: 0.64, blue: 0.29)
        case .medium: Color(red: 0.85, green: 0.47, blue: 0.02)
        case .high: Color(red: 0.86, green: 0.15, blue: 0.15)
        }
    }
    var title: String { rawValue.capitalized }
    var detail: String {
        switch self {
        case .low: "Notification"
        case .medium: "Alarm"
        case .high: "Alarm + re-rings"
        }
    }
}

extension Recurrence {
    var label: String {
        switch self {
        case .once(let d):
            let date = Calendar.current.date(from: DateComponents(year: d.year, month: d.month, day: d.day)) ?? .now
            return "Once · " + date.formatted(.dateTime.month(.abbreviated).day())
        case .weekly(let w):
            if w == .all { return "Daily" }
            if w == .weekdays { return "Weekdays" }
            let names = w.calendarWeekdays.map { Calendar.current.shortWeekdaySymbols[$0 - 1] }
            return names.count == 1 ? "Every \(names[0])" : names.joined(separator: ", ")
        }
    }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x888888
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

