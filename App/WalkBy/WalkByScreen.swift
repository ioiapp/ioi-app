#if WALK_BY
import Accessibility
import IOICore
import IOIWire
import SwiftUI
import WalkBy

/// Two people walk past each other and each presses. Only if both did do both iPhones show it.
struct WalkByScreen: View {
    @Environment(AppModel.self) var app
    @Environment(\.scenePhase) var scenePhase
    /// The entry it was opened from.
    let entry: IOIID?
    let close: () -> Void
    /// To the entry a match logged or marked.
    let follow: (IOIID, Step) -> Void
    @State var walk: WalkByModel?
    @State var failed = false

    var body: some View {
        ZStack {
            if let walk {
                if let found = walk.found {
                    MatchPage(walk: walk, found: found, close: close, follow: follow).transition(.push(from: .trailing))
                } else {
                    PressPage(walk: walk, close: leave)
                        // VoiceOver's own way to close.
                        .accessibilityAction(.escape, leave)
                        .transition(.opacity)
                }
            } else if failed {
                Page(centred: true) {
                    Heading("Walk-by can't open", font: .title)
                    Muted("Unlock your iPhone, then try again.")
                } footer: {
                    Button("Close", action: close).buttonStyle(.app(.secondary))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .motion(walk?.found?.match.id)
        .sensoryFeedback(.success, trigger: walk?.matchCount ?? 0) { old, new in new > old }
        .onChange(of: walk?.found?.match.id) { AccessibilityNotification.ScreenChanged().post() }
        .onAppear {
            guard walk == nil else { return }
            walk = WalkByModel(app: app, entry: entry)
            failed = walk == nil
        }
        .onDisappear {
            walk?.stop()
            walk = nil
        }
        .onChange(of: scenePhase) { walk?.isInBackground = scenePhase == .background }
        // Signed out, or the server no longer says adult.
        .onChange(of: app.isAdult) { if !app.isAdult { leave() } }
    }

    /// Stops now, not once the cover has slid away: closing takes a press back.
    private func leave() {
        walk?.stop()
        close()
    }
}

/// New buttons come in where the last ones were, so a double tap must not press one of them too.
private struct Settling<Shown: Equatable>: ViewModifier {
    /// What decides which buttons are there.
    let shown: Shown
    @State private var settled: Shown?

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(settled == shown)
            .task(id: shown) {
                settled = nil
                do { try await Task.sleep(for: .seconds(0.5)) } catch { return }
                settled = shown
            }
    }
}

private struct PressPage: View {
    @Environment(AppModel.self) private var app
    let walk: WalkByModel
    let close: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var ticked = false

    var body: some View {
        // Reading the engine redraws this on every tick, which keeps the countdown current.
        let engine = walk.engine
        Page {
            // Where the logged screen it opens from has it.
            Button("Close", action: close).buttonStyle(.app(.quiet, compact: true))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Heading(walk.entry == nil ? "Walk-by" : "Was it mutual?")
            if let id = walk.entry {
                if !app.entries.contains(where: { $0.id == id }) {
                    Muted("That entry was deleted, so a match can't mark it.")
                }
            }
            if !walk.isConfirmed {
                intro(engine)
            } else if engine.isOn {
                on(engine)
            } else {
                Muted("Off. Your iPhone isn't looking for anyone.")
                intro(engine)
            }
            ErrorText(text: walk.notice)
            if walk.isConfirmed {
                Tick(title: "Practice person", isOn: Bindable(walk).practiceOn)
                    .accessibilityIdentifier("practice")
                    .padding(.top, 12)
                Muted("For trying walk-by with one iPhone. Not a real person.", font: .footnote)
                // From an entry the screen may be held up next to someone.
                if walk.entry == nil { matches(engine) }
            }
        } footer: {
            if !walk.isConfirmed {
                Tick(title: "I am 18 or older", isOn: $ticked).accessibilityIdentifier("adult")
                Button("Continue") { walk.confirmAdult() }.buttonStyle(.app()).disabled(!ticked)
            } else if engine.isOn {
                Button("Switch off") { walk.send(.setOn(false)) }.buttonStyle(.app(.secondary))
            }
        }
        // It appears above the button, where VoiceOver would not notice it.
        .onChange(of: walk.bluetoothProblem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
        // Pinned like Log on Today: the list of matches must not push it off the screen as someone walks up.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if walk.isConfirmed {
                main(engine)
                    // Not the rest of the page: Close takes a press back, and must always work.
                    .modifier(Settling(shown: [engine.isOn, opensSettings(engine)]))
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .background(Color.base)
                    .overlay(alignment: .top) { Rectangle().fill(Color.divider).frame(height: 1) }
            }
        }
    }

    private func opensSettings(_ engine: Engine) -> Bool {
        engine.isOn && walk.bluetoothRefused && !walk.practiceOn
    }

    @ViewBuilder private func main(_ engine: Engine) -> some View {
        if opensSettings(engine) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.app())
        } else if engine.isOn || walk.entry != nil {
            press(engine)
        } else {
            Button("Switch on") { walk.send(.setOn(true)) }.buttonStyle(.app())
        }
    }

    private func intro(_ engine: Engine) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if walk.entry == nil {
                Text("Two people walk past each other and each presses \"I like them\". If both did, both iPhones show it. If only one did, the other iPhone shows nothing.")
                    .padding(.bottom, 12)
            } else {
                Text("Only if you both want to. Each of you presses on your own iPhone. If only one does, the other iPhone shows nothing. For adults only: the app can't check their age.")
                    .padding(.bottom, 12)
                Text("A press isn't aimed. \(Self.warning)").padding(.bottom, 12)
                Muted(takeBack(engine)).padding(.bottom, 12)
            }
            Line { TwoLines(title: "A match shows", detail: "The same colour and word on both iPhones. Now and then only one shows it. No names are sent.").padding(.vertical, 8) }
            Line { TwoLines(title: "Keep this screen open", detail: "Both of you. A locked iPhone matches no one. Walk-by switches off after \(Int(engine.tuning.autoOff / 60)) minutes.").padding(.vertical, 8) }
            if walk.entry == nil { Line { TwoLines(title: "A press isn't aimed", detail: Self.warning).padding(.vertical, 8) } }
        }
    }

    private static let warning = "If someone else near you presses too, you could match them. A nearby Bluetooth program could find out that you pressed."

    private func takeBack(_ engine: Engine) -> String {
        "A press lasts \(Int(engine.tuning.pressWindow)) seconds. Close to take it back, unless theirs already matched."
    }

    @ViewBuilder private func on(_ engine: Engine) -> some View {
        if let problem = walk.bluetoothProblem {
            Notice(title: "Walk-by can't hear anyone", detail: problem)
        }
        Muted(walk.practiceOn ? "Practice is on. Real people can't match you until it's off."
              : "Keep this screen open. A locked iPhone matches no one.")
        Muted(walk.pressRanOut ? WalkByModel.noMatch
              : engine.pressUntil != nil && !engine.pressMatched ? takeBack(engine)
              : "A press lasts \(Int(engine.tuning.pressWindow)) seconds. A press isn't aimed.")
        if walk.entry != nil {
            // The page from before the first press is gone, and they can press again from here.
            Muted(Self.warning)
        } else {
            Muted("\(counted(engine.pressesLeft(at: Date()), "press", "presses")) left this hour", font: .footnote)
        }
    }

    private func press(_ engine: Engine) -> some View {
        var label = walk.pressWaiting ? "Waiting for Bluetooth" : "I like them"
        if let until = engine.pressUntil {
            label = engine.pressMatched ? "Matched" : "Pressed. \(max(0, Int(until.timeIntervalSinceNow.rounded(.up))))"
        }
        return Button { walk.press() } label: {
            Text(label).monospacedDigit()
        }
        .buttonStyle(.app())
        // Without Bluetooth a press would only use one up. The practice person doesn't need it.
        .disabled(engine.pressUntil != nil || walk.pressWaiting
                  || (engine.isOn && walk.bluetoothProblem != nil && !walk.practiceOn))
        // Without the seconds, which VoiceOver would read out one after another.
        .accessibilityLabel(engine.pressUntil == nil ? label : engine.pressMatched ? "Matched" : "Pressed")
        .accessibilityIdentifier("press")
    }

    @ViewBuilder private func matches(_ engine: Engine) -> some View {
        if !engine.matches.isEmpty {
            Heading("Last 24 hours", font: .title).padding(.top, 12)
            VStack(spacing: 0) {
                ForEach(engine.matches) { match in
                    Button { walk.found = WalkByModel.Found(match: match) } label: {
                        Line { TwoLines(title: "\(match.colour) \(match.word)", detail: time(match.at)) }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func time(_ date: Date) -> String {
        let at = Int(date.timeIntervalSince1970)
        return DayMark(occurredAt: at, utcOffset: app.device.utcOffset(at: at), approached: false, late: false).clock
    }
}

private struct MatchPage: View {
    @Environment(AppModel.self) private var app
    let walk: WalkByModel
    let found: WalkByModel.Found
    let close: () -> Void
    let follow: (IOIID, Step) -> Void

    var body: some View {
        Page(centred: true) {
            Heading("You both pressed", font: .title)
            Sign(match: found.match)
            if found.match.isPractice {
                Muted("Practice person. Not a real person, and it does this with everyone.")
            } else {
                Text("Is it the same colour and word on theirs?")
                Muted("The same means both iPhones pressed. It doesn't prove they meant you.", font: .footnote)
            }
            outcome
            comparison
        } footer: {
            footer
        }
        .modifier(Settling(shown: found))
    }

    @ViewBuilder private var outcome: some View {
        switch found.logged {
        case .logged? where app.sync.saveFailed:
            ErrorText(text: "Not saved yet. Free some space on this iPhone.")
        case .logged?: Muted("Logged as an IOI. +1 point")
        case .tooSoon?: Muted("Already logged")
        case .dayFull?: Muted("That's plenty for today")
        case .outOfRange?, .unavailable?: ErrorText(text: "The IOI didn't save.")
        case nil: EmptyView()
        }
    }

    /// What this match can mark. Nil also once it was deleted.
    private var entry: Entry? {
        found.entry.flatMap { id in app.entries.first { $0.id == id } }
    }

    @ViewBuilder private var comparison: some View {
        if let entry {
            if found.same == true {
                Muted("Marked as Mutual, on this iPhone only.")
            } else if found.same == nil {
                Muted("\"Same on both\" marks your IOI at \(entry.mark.clock) as Mutual, on this iPhone only. It isn't a yes to anything else.", font: .footnote)
                ErrorText(text: found.markFailed ? "Couldn't mark it. Free some space on this iPhone, then try again." : nil)
            }
        } else if found.entry != nil {
            Muted("That entry was deleted, so there is nothing to mark.")
        }
    }

    /// Back to the button, or out when the entry it was opened for is marked.
    private func done() {
        if walk.entry != nil && found.same == true { return close() }
        walk.found = nil
        // The next press from an entry starts from off again, with the warnings above it.
        if walk.entry != nil { walk.send(.setOn(false)) }
    }

    @ViewBuilder private var footer: some View {
        if entry != nil && found.same == nil {
            Button("Same on both") { walk.compared(same: true) }.buttonStyle(.app())
            Button("Don't mark it") {
                walk.compared(same: false)
                if walk.entry != nil { done() }
            }
            .buttonStyle(.app(.secondary))
        } else if let entry, found.same == true || found.logged != nil, app.step(entry) == .approached {
            Button("Did you say hi?") { follow(entry.id, .approached) }.buttonStyle(.app())
            Button("Not yet", action: done).buttonStyle(.app(.secondary))
        } else {
            if found.canLog && found.logged == nil {
                Button("Log it as an IOI") { walk.log() }.buttonStyle(.app())
            }
            Button("Done", action: done).buttonStyle(.app(.secondary))
        }
    }
}

/// The colour is also named, for anyone who can't tell the colours apart.
private struct Sign: View {
    let match: Match

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Circle().fill(colour).frame(width: 120, height: 120).accessibilityHidden(true)
            Heading("\(match.colour) \(match.word)")
        }
    }

    private var colour: Color {
        let colours: [Color] = [.red, .orange, .yellow, .green, .blue, .purple]  // the order of Match.colours
        return colours[Match.colours.firstIndex(of: match.colour) ?? 0]
    }
}

/// A tick box with its words, like the one at sign-up.
private struct Tick: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(Color.edge, lineWidth: 2)
                    .background(isOn ? Color.ink : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(Color.base)
                        }
                    }
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(isOn ? "Ticked" : "Not ticked")
    }
}
#endif
