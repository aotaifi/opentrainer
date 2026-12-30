import OpenTrainingCore
import SwiftUI

enum Theme {
    static let background = Color(red: 0.067, green: 0.09, blue: 0.098)
    static let card = Color(red: 0.118, green: 0.145, blue: 0.157)
    static let field = Color(red: 0.067, green: 0.09, blue: 0.098)
    static let line = Color.white.opacity(0.1)
    static let lime = Color(red: 0.859, green: 0.98, blue: 0.522)
    static let limeDim = Color(red: 0.165, green: 0.2, blue: 0.165)
    static let ink = Color(red: 0.09, green: 0.12, blue: 0.11)
    static let secondary = Color(red: 0.63, green: 0.68, blue: 0.68)
}

extension Day {
    /// "Mi 30. Dez"
    var short: String { "\(weekdayShort) \(dayMonth)" }
    var dayMonth: String {
        let month = Int(iso.split(separator: "-")[1])!
        return "\(dayOfMonth). " + ["Jan", "Feb", "März", "Apr", "Mai", "Juni", "Juli", "Aug", "Sep", "Okt", "Nov", "Dez"][month - 1]
    }
    var weekdayShort: String { ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"][weekday] }

    func relative(to today: Day) -> String {
        switch number - today.number {
        case 0: "Heute"
        case 1: "Morgen"
        case -1: "Gestern"
        default: short
        }
    }
}

extension Double {
    /// German decimals: 82,5
    var kgText: String { Format.plain(self).replacingOccurrences(of: ".", with: ",") }
}

extension SetEntry {
    /// "80 kg × 8", "12 Wdh.", "20 kg", or a dash when nothing was entered.
    var summary: String {
        switch (kg, reps) {
        case (let k?, let r?): "\(k.kgText) kg × \(r)"
        case (let k?, nil): "\(k.kgText) kg"
        case (nil, let r?): "\(r) Wdh."
        default: "–"
        }
    }
}

extension [SetEntry] {
    /// Groups equal weights: "55 kg × 10, 9, 8 · 50 kg × 12"
    var summary: String {
        var groups: [(kg: Double?, sets: [SetEntry])] = []
        for s in self {
            if let last = groups.last, last.kg == s.kg { groups[groups.count - 1].sets.append(s) } else { groups.append((s.kg, [s])) }
        }
        return groups.map { group in
            let reps = group.sets.map { $0.reps.map(String.init) ?? "–" }.joined(separator: ", ")
            if group.sets.allSatisfy({ $0.reps == nil }) {
                return (group.kg.map { "\($0.kgText) kg, " } ?? "") + (group.sets.count == 1 ? "1 Satz" : "\(group.sets.count) Sätze")
            }
            return group.kg.map { "\($0.kgText) kg × \(reps)" } ?? "\(reps) Wdh."
        }.joined(separator: " · ")
    }
}

struct Card: ViewModifier {
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.line) }
    }
}

extension View {
    func card(_ padding: CGFloat = 18) -> some View { modifier(Card(padding: padding)) }
}

struct LimeButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(Theme.ink)
            .background(Theme.lime, in: .rect(cornerRadius: 16))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .contentShape(.rect)
    }
}

struct DarkButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(.white)
            .background(Theme.ink, in: .rect(cornerRadius: 16))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(.rect)
    }
}

struct Chip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .foregroundStyle(isOn ? Theme.lime : .white)
                .background(isOn ? Theme.limeDim : Theme.card, in: .capsule)
                .overlay { Capsule().strokeBorder(isOn ? Theme.lime : Theme.line) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content }.padding(.horizontal, 20) }
            .padding(.horizontal, -20)
    }
}

struct Badge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(Theme.lime)
            .background(Theme.limeDim, in: .rect(cornerRadius: 9))
    }
}

struct Stat: View {
    let title: String
    let value: String
    let caption: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote).foregroundStyle(Theme.secondary)
            Text(value).font(.system(size: 34, weight: .bold)).foregroundStyle(.white).contentTransition(.numericText())
            Text(caption).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct Logo: View {
    var body: some View {
        HStack(spacing: 7) {
            Parallelogram().fill(Theme.lime).frame(width: 14, height: 17)
            (Text("OPEN").foregroundStyle(.white).fontWeight(.bold) + Text("TRAINING").foregroundStyle(Theme.lime).fontWeight(.medium))
                .font(.system(size: 17)).tracking(-0.4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("OpenTraining")
    }
}

nonisolated struct Parallelogram: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            let lean = r.width * 0.3
            p.addLines([CGPoint(x: lean, y: 0), CGPoint(x: r.maxX, y: 0), CGPoint(x: r.maxX - lean, y: r.maxY), CGPoint(x: 0, y: r.maxY)])
            p.closeSubpath()
        }
    }
}

/// The common frame of the four tabs: logo, sync state, headline, content.
struct Page<Content: View>: View {
    @Environment(AppModel.self) private var model
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content
    @State private var showsSettings = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Logo()
                    Spacer()
                    if model.isDemo { Badge(text: "DEMO").accessibilityIdentifier("demoBadge") }
                    Button { showsSettings = true } label: { SyncGlyph() }
                        .accessibilityLabel("Einstellungen")
                        .accessibilityIdentifier("settings")
                }
                RefreshNoteView()
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.system(size: 34, weight: .semibold)).tracking(-1.2).accessibilityAddTraits(.isHeader)
                    if let subtitle { Text(subtitle).font(.body).foregroundStyle(Theme.secondary) }
                }
                .padding(.top, 4)
                content
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .refreshable { await model.refresh() }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }
}

/// The short answer to pulling down.
struct RefreshNoteView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let note = model.refreshNote {
            Label(note.text, systemImage: note.ok ? "checkmark" : "exclamationmark.triangle")
                .font(.subheadline.weight(.medium)).foregroundStyle(note.ok ? Theme.lime : .orange)
                .frame(maxWidth: .infinity).transition(.opacity)
                .accessibilityElement(children: .combine).accessibilityIdentifier("refreshNote")
        }
    }
}

/// Settings button that also tells, quietly, whether everything has arrived in the sheet.
struct SyncGlyph: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Image(systemName: "gearshape")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Theme.secondary)
            .frame(width: 44, height: 44)
            .overlay(alignment: .topTrailing) {
                if let color { Circle().fill(color).frame(width: 9, height: 9).padding(9) }
            }
            .accessibilityValue(label)
    }
    private var color: Color? {
        guard model.isConnected else { return nil }
        if model.needsSignIn { return .orange }
        switch model.syncState {
        case .failed: return .orange
        default: return model.store.pendingCount > 0 ? Theme.secondary : Theme.lime
        }
    }
    private var label: String {
        guard model.isConnected else { return "" }
        return model.store.pendingCount > 0 ? "Noch nicht alles übertragen" : "Alles übertragen"
    }
}

struct EmptyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(20)
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
    }
}
