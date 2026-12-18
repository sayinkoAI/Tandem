import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SleepPanel: View {
    private enum Field: Hashable { case note, speech, stillSeconds, pollSeconds }

    /// One size for every screen, set by the tallest: a watched window with the finish check filled in.
    nonisolated static let size = CGSize(width: 422, height: 770)
    @Bindable var model: SleepModel
    @FocusState private var focusedField: Field?
    /// Off for rendered previews, which supply their own windows and permissions.
    var refreshes = true
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(nsImage: .tandemMark(size: 24)).renderingMode(.template)
                    .foregroundStyle(Color.lume).frame(width: 38, height: 38)
                    .background(Color.black.opacity(0.5), in: CutPanel(cut: 7))
                    .overlay(CutPanel(cut: 7).strokeBorder(Color.lume.opacity(0.7)))
                    .accessibilityHidden(true)
                Text(model.showsSettings ? "SETTINGS" : model.inSetup ? "SETUP" : "TANDEM").tracking(0.6)
                    .font(.wide(17)).fixedSize()
                // On macOS 14 the empty stretch of the header is the handle for moving the panel.
                // From macOS 15 any part of the panel that isn't a control moves it.
                DragHandle().frame(minWidth: 8, maxWidth: .infinity).frame(height: 28).layoutPriority(-1)
                Button {
                    if model.showsSettings {
                        model.lockSettings()
                    } else if model.tool == .close {
                        model.tool = .home
                        model.toolStatus = ""
                    } else {
                        Task { await model.unlockSettings() }
                    }
                } label: {
                    if model.showsSettings || model.tool == .close {
                        Text("Back")
                    } else {
                        Text("Settings")
                    }
                }
                .disabled(model.busy || model.canRetryWake || model.controllingSkydive || model.authenticating)
                Button(action: close) { Image(systemName: "minus").font(.system(size: 11, weight: .semibold)) }
                    .accessibilityLabel("Hide Tandem")
                    .help("Hide this panel. Tandem keeps running in the menu bar.")
                    .buttonStyle(PanelButton(height: 30, inset: 8))
            }.font(Self.label).textCase(.uppercase).tracking(0.9).buttonStyle(PanelButton(height: 30, inset: 9))
            .contentShape(Rectangle())
            .windowDrag()

            PanelRule()
            if !model.showsSettings && !model.inSetup {
                skydiveBar
                if !model.busy && !model.canRetryWake && model.tool != .close { operations }
            }
            if model.showsSettings {
                ScrollView(.vertical) { content }
                    .scrollIndicators(.visible)
                    .noScrollEdgeBlur()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // The middle fills the panel. Content shorter than it stretches to fit, so there
                // is no empty band above the main button, and anything taller scrolls.
                GeometryReader { room in
                    ScrollView { content.frame(minHeight: room.size.height, alignment: .top) }
                        .id(model.inSetup).id(model.tool)
                }
            }
            if !model.showsSettings && model.inSetup {
                Button {
                    model.finishSetup()
                } label: {
                    Text("Finish setup").font(.mono(13, 700)).textCase(.uppercase).tracking(0.9)
                }
                .buttonStyle(PanelButton(primary: true, expand: true, height: 44))
                .disabled(!model.hasAccess)
            } else if !model.showsSettings && model.tool == .home && !model.busy && !model.canRetryWake {
                action
            }
        }
        .padding(18)
        .frame(width: Self.size.width, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .pianoGlass(showContours: !model.showsSettings)
        .buttonStyle(PanelButton())
        .foregroundStyle(Color.white)
        .tint(Color.lume)
        .environment(\.colorScheme, .dark)
        .task {
            while refreshes && !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Everything between the tabs and the main button.
    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.toolStatus.isEmpty && !model.showsSettings && !model.busy {
                Text(model.toolStatus).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if model.showsSettings {
                settings
            } else if model.inSetup {
                setup
            } else if model.tool != .home {
                helper
            } else if model.busy || model.canRetryWake {
                action
                if !model.canRetryWake {
                    Text("Tandem will reopen Skydive and send the wake reason along with your note.")
                        .foregroundStyle(.white.opacity(0.74))
                }
                if !model.message.isEmpty {
                    Text("Note for Skydive").font(.headline)
                    Text(model.message).textSelection(.enabled)
                }
                options
            } else {
                main
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
    }

    /// The type for labels and commands: small monospaced capitals, as on the section
    /// headings. Things to be read, such as window names and help text, stay in plain type.
    static let label = Font.mono(11, 600)

    private func card<Content: View>(
        padding: CGFloat = 12, spacing: CGFloat = 10, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(padding)
            .background(.white.opacity(0.055), in: CutPanel(cut: 12))
    }

    private func banner(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 26, weight: .semibold, design: .rounded)).tracking(-0.6)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Skydive itself: whether it is open, and the one control that fits that state.
    private var skydiveBar: some View {
        let open = model.skydiveOpen
        return HStack(spacing: 8) {
            // The logo carries the state: green while Skydive is running, red while it is closed.
            SkydiveMark(tint: open ? .lume : .signal)
            HStack(spacing: 7) {
                Text("Skydive").font(.mono(12, 700))
                Text(open ? "is open" : "is closed")
                    .font(.mono(12, 350))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if open {
                Button("Quit Skydive") {
                    model.toolStatus = ""
                    model.tool = .close
                }
                .buttonStyle(PanelButton(height: 30, inset: 9, danger: true))
            } else {
                Button("Activate Skydive") { Task { await model.controlSkydive(open: true) } }
                    .buttonStyle(PanelButton(height: 30, inset: 9))
            }
        }
        .font(Self.label).textCase(.uppercase).tracking(0.9)
        .disabled(!model.toolsAvailable || model.tool == .close)
    }

    private func setupStepHeader(_ number: String, _ title: String, status: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            sectionTitle(number, title)
            Spacer()
            Label(status, systemImage: done ? "checkmark.circle.fill" : "circle")
                .font(.mono(10, 600)).textCase(.uppercase).tracking(0.8)
                .foregroundStyle(done ? Color.lume : Color.white)
        }
    }

    /// Tandem's own icon, to drag into a permission list in System Settings.
    private var dragInRow: some View {
        HStack(spacing: 12) {
            AppDragSource().frame(width: 52, height: 52)
                .accessibilityLabel("Tandem app icon. Drag it into the list.")
            Text("If Tandem is not in the list, drag this icon into it.")
                .font(.caption).foregroundStyle(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Color.black.opacity(0.35), in: CutPanel(cut: 7))
        .overlay(CutPanel(cut: 7).strokeBorder(Color.white.opacity(0.18)).allowsHitTesting(false))
    }

    @ViewBuilder private var setup: some View {
        card {
            setupStepHeader(
                "01", "Accessibility", status: model.hasAccess ? "Done" : "Required", done: model.hasAccess)
            Text("Needed to paste the wake note into Skydive.")
                .font(.callout).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Accessibility Settings") { Skydive.promptForAccess() }.commandType()
            dragInRow
        }

        card {
            setupStepHeader(
                "02", "Screen Recording", status: model.hasScreenAccess ? "Done" : "Not yet",
                done: model.hasScreenAccess)
            Text("Needed only for watching a window, so Tandem can see when it stops changing.")
                .font(.callout).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Screen Recording") { WindowWatcher.requestAccess() }.commandType()
            dragInRow
            Text("macOS may ask you to quit and reopen Tandem.")
                .font(.caption).foregroundStyle(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
        }

        card {
            setupStepHeader(
                "03", "Tell Skydive", status: model.copiedInstructions ? "Copied" : "Not yet",
                done: false)
            Text("In ChatGPT, open Settings, then Skydive, then Custom instructions, press Edit and paste this in.")
                .font(.callout).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Text(SleepModel.skydiveInstructions)
                .font(.caption).foregroundStyle(.white.opacity(0.9))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .entryField()
            Button(model.copiedInstructions ? "Copied" : "Copy instructions") {
                model.copyInstructions()
            }
            .commandType()
            .buttonStyle(PanelButton(selected: model.copiedInstructions))
        }

        card {
            setupStepHeader("04", "Optional", status: "In Settings", done: false)
            Text("The AI finish check, notifications and open at login are in Settings.")
                .font(.callout).foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What Tandem can do. Each operation is a tab, so a new one has an obvious place.
    private var operations: some View {
        HStack(spacing: 8) {
            operation("Pause & wake", icon: "pause.fill", tool: .home)
            operation("Text to speech", icon: "waveform", tool: .speech)
        }
        .disabled(!model.toolsAvailable)
    }

    private func operation(_ title: String, icon: String, tool: SleepModel.Tool) -> some View {
        Button {
            model.toolStatus = ""
            model.tool = tool
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title)
            }
        }
        // The same type as the "Timer ends" and "Window is still" cards.
        .font(.system(size: 13, weight: .semibold))
        .buttonStyle(PanelButton(selected: model.tool == tool, expand: true, height: 32, inset: 6))
        .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
    }

    @ViewBuilder private var helper: some View {
        if model.tool == .speech {
            card {
                HStack {
                    Text("Say something out loud to the person at this Mac. Tandem speaks what you type.")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Clear") { model.speechText = "" }.font(Self.label).textCase(.uppercase).tracking(0.9)
                        .buttonStyle(PanelButton(height: 26, danger: true))
                        .disabled(model.speaking)
                }
                TextField(
                    "Text to speak", text: $model.speechText, prompt: Text(""), axis: .vertical
                )
                .focused($focusedField, equals: .speech)
                .hinted("What to say…", when: model.speechText.isEmpty)
                .textFieldStyle(.plain).lineLimit(4...20).disabled(model.speaking)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(10)
                .background {
                    FocusArea(enabled: !model.speaking) {
                        if !model.speaking { focusedField = .speech }
                    }
                }
                .entryField()
                Button {
                    model.toggleSpeech()
                } label: {
                    Label(
                        model.speaking ? "Stop speaking" : "Speak aloud",
                        systemImage: model.speaking ? "stop.fill" : "speaker.wave.2.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                .font(.mono(13, 700)).textCase(.uppercase).tracking(0.9)
                .buttonStyle(PanelButton(primary: true, expand: true, height: 44))
                .disabled(
                    !model.speaking && model.speechText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else {
            banner("Quit Skydive?", "This ends the current session without scheduling a wake.")
            card {
                Text("To resume automatically, go back and use Pause Skydive instead.")
                HStack {
                    Button("Cancel") {
                        model.tool = .home
                        model.toolStatus = ""
                    }
                    Spacer()
                    Button("Quit Skydive", role: .destructive) {
                        Task { await model.controlSkydive(open: false) }
                    }
                }.commandType()
            }.disabled(model.controllingSkydive)
        }
    }

    @ViewBuilder private var settings: some View {
        card {
            settingTitle("After wake", icon: "mic")
            HStack(spacing: 8) {
                ForEach(SleepModel.WakeMode.allCases) { mode in
                    chip(mode.label, chosen: model.wakeMode == mode) { model.wakeMode = mode }
                }
            }
            Text(
                model.wakeMode == .text
                    ? "Tandem opens Skydive in Typing mode to send the note reliably, then leaves it in Text."
                    : model.wakeMode == .voice
                        ? "Tandem sends the note in Typing mode, then starts Voice in Skydive (turns on Skydive’s mic)."
                        : "Tandem sends the note in Typing mode, then starts Voice only if Skydive was in Voice mode before sleeping."
            )
            .font(.callout).foregroundStyle(.white.opacity(0.74))
            .fixedSize(horizontal: false, vertical: true)
        }
        card {
            Toggle(isOn: $model.continuePastPause) {
                HStack(spacing: 9) {
                    Image(systemName: "creditcard").foregroundStyle(Color.lume)
                        .frame(width: 28, height: 28).background(
                            Color.lume.opacity(0.12), in: CutPanel(cut: 5))
                    Text("Continue past usage limits").font(.headline)
                    Spacer()
                }
            }.toggleStyle(.switch)
            Text("Allow Tandem to press Continue in Skydive. This can spend extra credits.")
                .font(.callout).foregroundStyle(.white.opacity(0.74))
        }
        card {
            Toggle(isOn: $model.checkEnabled) {
                HStack(spacing: 9) {
                    Image(systemName: "viewfinder").foregroundStyle(Color.lume)
                        .frame(width: 28, height: 28).background(
                            Color.lume.opacity(0.12), in: CutPanel(cut: 5))
                    Text("AI finish check").font(.headline)
                    Spacer()
                }
            }.toggleStyle(.switch)
            Text(
                "Lets Skydive name what “finished” looks like. A decision model then checks the watched window before Skydive is woken. Each check is billed to your API key."
            )
            .fixedSize(horizontal: false, vertical: true)
            .font(.callout).foregroundStyle(.white.opacity(0.74))
            Rectangle().fill(.white.opacity(0.19)).frame(height: 1)
            HStack {
                Text("API connection").font(.headline)
                Spacer()
                Label(model.checkStatus, systemImage: model.checkReady ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.caption.weight(.medium)).foregroundStyle(
                        model.checkReady ? Color.lume : Color.white.opacity(0.8))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Decision API endpoint").font(.callout.weight(.medium)).foregroundStyle(.white)
                settingField("https://example.com/v1/decisions", text: $model.endpoint)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Model ID").font(.callout.weight(.medium)).foregroundStyle(.white)
                settingField(Judge.defaultModel, text: $model.modelName)
            }
            Text("API key").font(.callout.weight(.medium)).foregroundStyle(.white).padding(.bottom, -6)
            if model.hasKey {
                Label("Saved in Keychain for \(model.serviceName)", systemImage: "lock.fill").font(.callout)
                HStack {
                    Button("Test connection") { Task { await model.testKey() } }
                        .disabled(!model.checkEnabled)
                    Spacer()
                    Button("Remove key", role: .destructive) { model.removeKey() }
                }.commandType()
            } else {
                HStack {
                    SecureField("API key", text: $model.keyDraft, prompt: Text(""))
                        .hinted("Paste API key", when: model.keyDraft.isEmpty)
                        .textFieldStyle(.plain).padding(10)
                        .entryField()
                    Button("Save key") {
                        model.saveKey(model.keyDraft)
                        if model.hasKey { model.keyDraft = "" }
                    }.commandType().buttonStyle(PanelButton(primary: true))
                        .disabled(
                            model.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Label("Stored in your Mac’s Keychain for this address.", systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.white.opacity(0.74))
            }
            if !model.keyStatus.isEmpty { Text(model.keyStatus).font(.callout).textSelection(.enabled) }
            Rectangle().fill(.white.opacity(0.19)).frame(height: 1)
            Text(
                "Each check sends this service two screenshots of the watched window, its app and title, Skydive’s condition and the wait times. Your note goes only to Skydive, never to this service."
            )
            .font(.caption).foregroundStyle(.white.opacity(0.74)).fixedSize(horizontal: false, vertical: true)
        }
        card {
            settingTitle("Private apps", icon: "eye.slash")
            Text(
                "Skydive is never offered windows from these apps, so Tandem never watches them or sends pictures of them anywhere."
            )
            .font(.callout).foregroundStyle(.white.opacity(0.74)).fixedSize(horizontal: false, vertical: true)
            ForEach(
                model.privateApps.sorted {
                    $0.value.localizedCaseInsensitiveCompare($1.value) == .orderedAscending
                }, id: \.key
            ) { id, name in
                HStack(spacing: 8) {
                    Image(nsImage: Self.icon(forBundle: id)).resizable().frame(width: 20, height: 20)
                    Text(name).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer()
                    Button("Remove") { model.removePrivateApp(id) }.commandType()
                        .buttonStyle(PanelButton(height: 26, danger: true))
                        .accessibilityLabel("Remove \(name) from private apps")
                }
            }
            Button(model.privateApps.isEmpty ? "Choose apps" : "Add apps") { pickApps() }.commandType()
        }
        card {
            settingTitle("While you’re away", icon: "moon")
            settingSwitch(
                "Keep this Mac awake during a pause",
                "Keeps the system awake for timers, and keeps the display awake while watching a window.",
                isOn: $model.keepAwake)
            if !model.keepAwake {
                Text(
                    "When this is off, a sleeping display can make a watched window look still and wake Skydive early."
                )
                .font(.caption).foregroundStyle(Color.signal)
                .fixedSize(horizontal: false, vertical: true)
            }
            settingSwitch(
                "Notify me when Skydive wakes",
                "Also tells you when a wake fails or Skydive stops at its usage limit.",
                isOn: $model.notifies)
            if !model.notifyStatus.isEmpty {
                Text(model.notifyStatus).font(.caption).foregroundStyle(Color.signal)
            }
            settingSwitch(
                "Open Tandem when you log in", "So it is ready whenever Skydive needs it.",
                isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
            if !model.loginStatus.isEmpty {
                Text(model.loginStatus).font(.caption).foregroundStyle(Color.signal)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.loginNeedsApproval {
                Button("Open Login Items") { model.openLoginItems() }.commandType()
            }
        }
        card {
            settingTitle("Speech voice", icon: "waveform")
            HStack(spacing: 8) {
                Picker(
                    "Voice",
                    selection: Binding(
                        get: { model.voice?.identifier ?? "" }, set: { model.voiceID = $0 })
                ) {
                    ForEach(model.availableVoices, id: \.identifier) { voice in
                        Text(SleepModel.label(for: voice)).tag(voice.identifier)
                    }
                }
                .labelsHidden().pickerStyle(.menu)
                Button("Preview") { model.previewVoice() }.commandType()
            }
            Text(
                "Premium voices sound the most natural. Download one in System Settings, under Accessibility, Read & Speak, System voice, Manage Voices, and it appears here. Siri voices won’t work: macOS keeps them to itself."
            )
            .font(.caption).foregroundStyle(.white.opacity(0.74))
            .fixedSize(horizontal: false, vertical: true)
        }
        card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("First-run setup").font(.headline)
                    Text("Permissions and custom instructions for Skydive.")
                        .font(.caption).foregroundStyle(.white.opacity(0.74))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Setup guide") { model.openSetup() }.commandType()
            }
        }
        // Quitting lives here and on the menu bar icon's right-click, away from the
        // minus button that only hides the panel, so the two are never confused.
        HStack {
            Text("Tandem keeps running in the menu bar when its panel is hidden.")
                .font(.caption).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Quit Tandem") { NSApplication.shared.terminate(nil) }.commandType()
                .buttonStyle(PanelButton(height: 30, inset: 10, danger: true))
        }
    }

    private var timerMinutes: Int {
        if case .timer(let minutes) = model.trigger { return minutes }
        return 1
    }

    /// One of the two ways to wait. Slim, like the operation tabs, so the choices
    /// that follow have room to stay on screen.
    private func modeButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 7) {
                if icon == "timer" {
                    TimerDial(minutes: timerMinutes, selected: selected).scaleEffect(0.5).frame(
                        width: 18, height: 18)
                } else {
                    Image(systemName: icon).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Color.lume : .white.opacity(0.8))
                }
                Text(title).font(.system(size: 13, weight: .semibold)).minimumScaleFactor(0.88)
            }
        }
        .buttonStyle(PanelButton(selected: selected, expand: true, height: 34, inset: 8, mode: true))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sectionTitle(_ number: String, _ title: String) -> some View {
        HStack(spacing: 8) {
            Text(number).foregroundStyle(Color.lume)
            Rectangle().fill(.white.opacity(0.38)).frame(width: 1, height: 12)
            Text(title.uppercased()).tracking(1.0)
        }
        .font(.mono(12, 600))
    }

    @ViewBuilder private var main: some View {
        card(padding: 12) {
            sectionTitle("01", "Pause Skydive until...")
            HStack(spacing: 10) {
                modeButton("Timer ends", icon: "timer", selected: !model.windowMode) {
                    if model.windowMode { model.selectTimer(Trigger.timers[0]) }
                }
                modeButton(model.checkReady ? "Watch window" : "Window is still", icon: "macwindow", selected: model.windowMode) {
                    if !model.windowMode { model.choosingWindow = true }
                }
            }
            if model.windowMode {
                windowControls
            } else {
                HStack(spacing: 8) {
                    ForEach(Trigger.timers) { trigger in
                        chip(trigger.label, chosen: model.trigger == trigger) { model.selectTimer(trigger) }
                    }
                }
            }
        }

        card(padding: 12) {
            HStack {
                sectionTitle("02", "Note to yourself")
                Spacer()
                if model.message.isEmpty {
                    Text("OPTIONAL").tracking(1.0).foregroundStyle(.white.opacity(0.65)).font(
                        .mono(10, 400))
                } else {
                    Button("Clear") { model.message = "" }.font(Self.label).textCase(.uppercase).tracking(0.9)
                        .buttonStyle(
                            PanelButton(height: 26, danger: true))
                }
            }
            // The same height with or without the Clear button, so typing doesn't shift the card.
            .frame(height: 26)
            Text("Skydive may wake with no memory. Say what to do next.")
                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.82)).fixedSize(
                    horizontal: false, vertical: true)
            // Scroll long notes inside the remaining space instead of growing the panel.
            Color.clear
                .frame(minHeight: 48, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    TextEditor(text: $model.message)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .focused($focusedField, equals: .note)
                        .hinted(
                            "Example: I started tests in Rex. Check the results and fix any failures.",
                            when: model.message.isEmpty
                        )
                        .accessibilityLabel("Note to yourself")
                        .accessibilityHint("Sent to Skydive when it wakes")
                }
                .padding(10)
                .background { FocusArea { focusedField = .note } }
                .entryField()
        }

        if !model.hasAccess {
            VStack(alignment: .leading, spacing: 5) {
                Text("Allow Accessibility so Tandem can send the wake message.").font(.callout)
                Button("Open Accessibility Settings") { Skydive.promptForAccess() }.commandType()
            }
        }
        options
    }

    @ViewBuilder private var windowControls: some View {
        if !model.hasScreenAccess {
            Text("Allow Screen Recording to watch a window for changes.").font(.callout)
            Button("Allow Screen Recording") { WindowWatcher.requestAccess() }.commandType()
        } else if model.choosingWindow || model.chosenMissing {
            if model.chosenMissing {
                Label("That window disappeared. Choose another window or a timer.", systemImage: "eye.slash")
                    .foregroundStyle(Color.signal).font(.callout)
            }
            Text(
                model.windows.isEmpty
                    ? "Open a window to watch." : "Choose the window that shows the job’s progress."
            )
            .font(.callout)
            ForEach(model.windows) { window in windowRow(window) }
        } else if case .window(let window) = model.trigger {
            HStack {
                windowRow(window)
                Button("Change") { model.choosingWindow = true }.commandType().buttonStyle(PanelButton(height: 42))
            }
            // Pick the watch mode first, top to bottom, so changing it never alters anything above.
            let checking =
                model.checkReady && !model.criterion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let periodic = model.checkReady && model.checkSchedule == .periodic
            if model.checkReady {
                HStack(spacing: 6) {
                    Text("Wake").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                        .frame(width: 56, alignment: .leading)
                    ForEach(SleepModel.CheckSchedule.allCases) { schedule in
                        chip(schedule.label, chosen: model.checkSchedule == schedule, height: 26) {
                            model.selectCheckSchedule(schedule)
                            focusedField = nil
                        }
                    }
                }
            }
            if periodic {
                secondsControl(
                    title: "Check every",
                    presets: Trigger.pollPresets,
                    range: Trigger.pollRange,
                    selected: model.pollSeconds,
                    draft: $model.pollSecondsDraft,
                    field: .pollSeconds,
                    choose: model.setPollSeconds,
                    commit: model.commitPollSecondsDraft)
            } else {
                secondsControl(
                    title: checking ? "Check if still for" : "Wake if still for",
                    presets: Trigger.stillPresets,
                    range: Trigger.stillRange,
                    selected: model.stillSeconds,
                    draft: $model.stillSecondsDraft,
                    field: .stillSeconds,
                    choose: model.setStillSeconds,
                    commit: model.commitStillSecondsDraft)
            }
            optionRow("Wake anyway after", Trigger.limits, label: Trigger.limitLabel, chosen: model.limit) {
                model.limit = $0
            }
            // Whether the decision model will be asked is always stated, on or off.
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("AI finish check").font(.callout.weight(.semibold))
                    Text(model.checkReady ? "On" : "Off").font(Self.label).textCase(.uppercase).tracking(0.9)
                        .foregroundStyle(model.checkReady ? Color.lume : Color.signal)
                    Spacer()
                    if model.checkReady {
                        Text("MAX \(SleepModel.maxChecks) CHECKS")
                            .tracking(1.0).foregroundStyle(.white.opacity(0.65)).font(.mono(10, 400))
                    }
                }
                if model.checkReady {
                    TextField(
                        "Finished when", text: $model.criterion,
                        prompt: Text(""), axis: .vertical
                    )
                    .hinted("The job is done when… e.g. the test summary is shown", when: model.criterion.isEmpty)
                    .accessibilityLabel("Finished when")
                    .textFieldStyle(.plain).lineLimit(2, reservesSpace: true).padding(10)
                    .entryField()
                    // Reserve the disclosure's actual height, including long service names.
                    let disclosure = "Sends screenshots, app, title, this condition and times to \(model.serviceName). Your note is never sent."
                    ZStack(alignment: .topLeading) {
                        Text(disclosure).hidden().accessibilityHidden(true)
                        Text(
                            periodic && !checking
                                ? "Describe what finished looks like to check every \(model.pollSeconds) s."
                                : checking ? disclosure : "Leave empty to skip the check and wake on stillness alone."
                        )
                    }
                    .font(.caption).foregroundStyle(periodic && !checking ? Color.signal : .white.opacity(0.74))
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Skydive wakes as soon as the window goes still.")
                        .font(.caption).foregroundStyle(.white.opacity(0.74)).fixedSize(
                            horizontal: false, vertical: true)
                }
            }
        }
    }

    private func secondsControl(
        title: String, presets: [Int], range: ClosedRange<Int>,
        selected: Int, draft: Binding<String>, field: Field,
        choose: @escaping (Int) -> Void, commit: @escaping () -> Void
    ) -> some View {
        let custom = !presets.contains(selected)
        let presetList = presets.map(Trigger.stillLabel).joined(separator: ", ")
        return HStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(.white.opacity(0.9)).frame(width: 150, alignment: .leading)
            ForEach(presets, id: \.self) { seconds in
                chip(Trigger.stillLabel(seconds), chosen: selected == seconds, height: 26) {
                    choose(seconds)
                    focusedField = nil
                }
            }
            HStack(spacing: 2) {
                TextField(title, text: draft, prompt: Text(""))
                    .focused($focusedField, equals: field)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.mono(11, custom ? 600 : 400))
                    .foregroundStyle(custom ? Color.lume : Color.white)
                    .frame(minWidth: 20, maxWidth: .infinity)
                    .onSubmit { commit() }
                    .onChange(of: focusedField) { oldValue, newValue in
                        if oldValue == field && newValue != field {
                            commit()
                        }
                    }
                    .accessibilityLabel("\(title) in seconds")
                if !draft.wrappedValue.isEmpty {
                    Text("s").font(.mono(11)).foregroundStyle(custom ? Color.lume.opacity(0.85) : .white.opacity(0.6))
                }
            }
            .overlay {
                if draft.wrappedValue.isEmpty {
                    Text("sec").font(.mono(11)).foregroundStyle(.white.opacity(0.45))
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(custom ? Color.lume.opacity(0.14) : Color.black.opacity(0.42), in: CutPanel(cut: 6))
            .overlay(
                CutPanel(cut: 6).strokeBorder(
                    custom || focusedField == field ? Color.lume.opacity(0.85) : .white.opacity(0.18)
                ).allowsHitTesting(false)
            )
            .background { FocusArea { focusedField = field } }
        }
        .frame(height: 26)
        .help("Choose \(presetList), or type any number from \(range.lowerBound) to \(range.upperBound) seconds.")
    }

    private func optionRow(
        _ title: String, _ values: [Int], label: @escaping (Int) -> String, chosen: Int,
        pick: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            // A plain sentence, since this is read, not just recognised.
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(.white.opacity(0.9)).frame(width: 150, alignment: .leading)
            ForEach(values, id: \.self) { value in
                chip(label(value), chosen: chosen == value, height: 26) { pick(value) }
            }
        }
    }

    /// The log of what Tandem did. It is for the owner when something goes wrong, so it stays folded away.
    @ViewBuilder private var options: some View {
        if !model.log.isEmpty {
            Button {
                model.showsOptions.toggle()
            } label: {
                Label(
                    model.showsOptions ? "Hide activity" : "Activity",
                    systemImage: model.showsOptions ? "chevron.up" : "chevron.down")
            }
            .font(Self.label).textCase(.uppercase).tracking(0.9)
            if model.showsOptions {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(String(format: "%02d", index + 1)).foregroundStyle(Color.lume)
                            Text(line).foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.mono(10, 400))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10).entryField()
            }
        }
    }

    private var actionTitle: String {
        if !model.skydiveOpen { return "Skydive is closed" }
        if model.windowMode && !model.hasScreenAccess { return "Screen Recording required" }
        if model.choosingWindow || model.chosenMissing { return "Choose a window first" }
        if !model.hasAccess { return "Accessibility required" }
        if model.needsCriterion { return "Enter a finish condition" }
        if case .window(let window) = model.trigger { return "Pause Skydive & watch \(window.app)" }
        return "Pause Skydive for \(model.trigger.label)"
    }

    @ViewBuilder private var action: some View {
        switch model.stage {
        case .idle:
            sleepButton(actionTitle)
        case .preparing:
            status("Getting ready…")
        case .quitting:
            status("Quitting Skydive…")
        case .asleep(let until, let watching):
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
                    let clock = "\(left / 60):\(String(format: "%02d", left % 60))"
                    if let watching {
                        VStack(spacing: 4) {
                            status("Asleep · watching \(watching)")
                            Text(
                                model.checking
                                    ? "Checking whether it finished… · gives up in \(clock)"
                                    : model.periodicChecking
                                        ? "Checking every \(model.pollSeconds) s · gives up in \(clock)"
                                        : model.waitingForChange
                                            ? "Waiting for the window to change… · gives up in \(clock)"
                                            : "Still for \(Int(model.stillFor)) of \(model.stillSeconds) s · gives up in \(clock)"
                            )
                            .font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.74))
                        }
                    } else {
                        status("Asleep · waking in \(clock)")
                    }
                }
                HStack(spacing: 8) {
                    Button(action: model.wakeNow) {
                        Label("Wake Skydive now", systemImage: "sun.max.fill")
                            .font(.mono(13, 700)).textCase(.uppercase).tracking(0.9)
                    }.buttonStyle(PanelButton(primary: true, expand: true, height: 44))
                    Button(action: model.cancelWait) {
                        Label("Cancel", systemImage: "xmark")
                            .font(.mono(13, 700)).textCase(.uppercase).tracking(0.9)
                    }
                    .buttonStyle(PanelButton(height: 44, inset: 14, danger: true))
                    .accessibilityLabel("Cancel wait")
                    .help("Cancel this wait without reopening Skydive.")
                }
            }
        case .waking:
            status("Waking Skydive…")
        case .finished(let text):
            VStack(alignment: .leading, spacing: 8) {
                Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Color.lume)
                sleepButton(actionTitle)
            }
        case .paused:
            VStack(alignment: .leading, spacing: 8) {
                Label(model.usagePauseMessage, systemImage: "pause.circle.fill")
                .foregroundStyle(Color.signal)
                .fixedSize(horizontal: false, vertical: true)
                Button("Continue in Skydive") { model.pressContinue() }.commandType()
            }
        case .notePending:
            VStack(alignment: .leading, spacing: 8) {
                Label("Skydive is already working", systemImage: "eye").foregroundStyle(Color.lume)
                Text("Tandem didn’t send the note. Check Skydive before trying again.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Dismiss this wake") { model.forgetWake() }.commandType()
                Button("Retry note") { model.retryWake() }.commandType()
            }
        case .failed(let text):
            VStack(alignment: .leading, spacing: 8) {
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.signal)
                    .fixedSize(horizontal: false, vertical: true)
                if model.needsDraftReview {
                    Button("Dismiss after checking Skydive") { model.forgetWake() }.commandType()
                } else if model.canRetryWake {
                    // A wake can fail before launch or after launch but before paste.
                    Button("Retry wake") { model.retryWake() }.commandType()
                    Button("Forget this wake") { model.forgetWake() }.commandType()
                    Text("Your note stays in the box.")
                        .font(.caption).foregroundStyle(.white.opacity(0.74))
                } else {
                    sleepButton(actionTitle)
                }
            }
        }
    }

    private func chip(
        _ title: String, chosen: Bool, height: CGFloat = 34, action: @escaping () -> Void
    )
        -> some View
    {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
            }
            .font(
                height < 30
                    ? .system(size: 11, weight: .medium).monospacedDigit()
                    : .system(size: 12, weight: .semibold).monospacedDigit())

        }
        .buttonStyle(PanelButton(selected: chosen, expand: true, height: height, inset: 2))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func windowIcon(_ window: WindowRef) -> NSImage? {
        if window.pid > 0 {
            if !window.bundle.isEmpty, let cached = Self.bundleIcons[window.bundle] { return cached }
            let icon = NSRunningApplication(processIdentifier: window.pid)?.icon
            if let icon, !window.bundle.isEmpty { Self.bundleIcons[window.bundle] = icon }
            return icon
        }
        // Rendered previews have no live process. Look up their sample apps locally.
        guard !refreshes else { return nil }
        let name = window.app == "Chrome" ? "Google Chrome" : window.app
        for folder in ["/Applications", "/System/Applications"] {
            let path = "\(folder)/\(name).app"
            if FileManager.default.fileExists(atPath: path) { return NSWorkspace.shared.icon(forFile: path) }
        }
        return nil
    }

    private func windowRow(_ window: WindowRef) -> some View {
        let chosen = model.trigger == .window(window)
        let front = window == model.windows.first
        return Button {
            if chosen && !model.choosingWindow {
                model.choosingWindow = true
            } else {
                model.selectWindow(window)
            }
        } label: {
            HStack(spacing: 9) {
                if let icon = windowIcon(window) {
                    Image(nsImage: icon).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
                } else {
                    Image(systemName: "macwindow").frame(width: 30, height: 30)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(window.title.isEmpty ? window.app : window.title)
                        .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                    Text(front ? "\(window.app) · front window" : window.app)
                        .font(.caption).opacity(0.75)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)

        }
        .buttonStyle(PanelButton(selected: chosen, expand: true, height: 42))
        .accessibilityLabel("\(window.title.isEmpty ? window.app : window.title), \(window.app)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private static var bundleIcons: [String: NSImage] = [:]

    private static func icon(forBundle id: String) -> NSImage {
        if let cached = bundleIcons[id] { return cached }
        let image: NSImage
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        bundleIcons[id] = image
        return image
    }

    /// Let the owner pick apps from the Applications folder.
    private func pickApps() {
        model.pickingApps = true
        defer {
            model.pickingApps = false
            // The picker takes the keyboard. Take it back, so that Settings locks
            // as soon as the owner clicks another window.
            model.panel?.makeKey()
        }
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.applicationBundle]
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.message = "Choose the apps to keep private from Skydive."
        picker.prompt = "Make Private"
        // Above Tandem's own floating panel.
        picker.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        if picker.runModal() == .OK { model.addPrivateApps(picker.urls) }
    }

    private func settingTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(Color.lume)
                .frame(width: 28, height: 28).background(Color.lume.opacity(0.12), in: CutPanel(cut: 5))
            Text(title).font(.headline)
            Spacer()
        }
    }

    private func settingSwitch(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.white.opacity(0.74))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }.toggleStyle(.switch)
    }

    private func settingField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text, prompt: Text(""))
            .hinted(prompt, when: text.wrappedValue.isEmpty)
            .textFieldStyle(.plain)
            .font(.callout)
            .autocorrectionDisabled()
            .padding(10)
            .entryField()
    }

    private func sleepButton(_ title: String) -> some View {
        Button(action: model.sleep) {
            HStack(spacing: 8) {
                Image(systemName: "pause.fill")
                Text(title.uppercased()).tracking(0.8).minimumScaleFactor(0.8)
            }.font(.mono(13, 700))
        }
        .buttonStyle(PanelButton(primary: true, expand: true, height: 44))
        .disabled(!model.canSleep)
    }

    private func status(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color.black.opacity(0.37), in: CutPanel(cut: 10))
    }
}

/// Tandem's app icon. Dragging it out carries the app itself, the same as dragging it from Finder.
struct AppDragSource: NSViewRepresentable {
    final class Source: NSImageView, NSDraggingSource {
        private let app = Bundle.main.bundleURL
        override var mouseDownCanMoveWindow: Bool { false }

        // Without this the first press is swallowed and the drag never starts.
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: app as NSURL)
            item.setDraggingFrame(bounds, contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
            -> NSDragOperation
        { [.copy, .link, .generic] }

        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    func makeNSView(context: Context) -> Source {
        let view = Source()
        view.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }
    func updateNSView(_ view: Source, context: Context) {}
}

/// Dragging this view moves the window it is in.
struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// Catches clicks in the empty space of a stretched entry box so they focus the
/// text field instead of dragging the panel.
struct FocusArea: NSViewRepresentable {
    var enabled = true
    let onClick: @MainActor () -> Void

    final class Area: NSView {
        var enabled = true
        var onClick: @MainActor () -> Void = {}

        override var mouseDownCanMoveWindow: Bool { false }
        override var needsPanelToBecomeKey: Bool { enabled }

        override func mouseDown(with event: NSEvent) {
            guard enabled else { return }
            window?.makeKey()
            onClick()
        }

        override func resetCursorRects() {
            if enabled { addCursorRect(bounds, cursor: .iBeam) }
        }
    }

    func makeNSView(context: Context) -> Area {
        let view = Area()
        view.enabled = enabled
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: Area, context: Context) {
        let changed = view.enabled != enabled
        view.enabled = enabled
        view.onClick = onClick
        if changed { view.window?.invalidateCursorRects(for: view) }
    }
}

final class FloatingPanel: NSPanel, NSWindowDelegate {
    private let model: SleepModel
    private var placing = false
    nonisolated(unsafe) private var deactivateObserver: NSObjectProtocol?

    deinit {
        if let deactivateObserver { NotificationCenter.default.removeObserver(deactivateObserver) }
    }

    override func orderOut(_ sender: Any?) {
        model.lockSettings()
        super.orderOut(sender)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Ignore transient key changes while Tandem itself is still active (e.g. scrolling
        // or opening a picker menu). Switching to another app fires didResignActive below.
        guard !NSApp.isActive else { return }
        model.handlePanelResignKey()
    }

    private static let originKey = "panelTopLeft"

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(model: SleepModel) {
        self.model = model
        super.init(
            contentRect: NSRect(origin: .zero, size: SleepPanel.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Tandem"
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        hasShadow = true
        isOpaque = false
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = .clear
        contentView = panelSurface(SleepPanel(model: model) { [weak self] in self?.orderOut(nil) })
        model.panel = self
        delegate = self
        deactivateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: NSApp, queue: .main
        ) { [weak model] _ in
            MainActor.assumeIsolated { model?.handlePanelResignKey() }
        }
    }

    /// Remember where the panel was dragged to, ignoring positions Tandem set itself.
    func windowDidMove(_ notification: Notification) {
        guard !placing else { return }
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: frame.minX, y: frame.maxY)), forKey: Self.originKey)
    }

    private func moveProgrammatically(_ move: () -> Void) {
        placing = true
        defer { placing = false }
        move()
    }

    /// Shrink the panel height on short displays so the bottom action button stays on screen.
    nonisolated static func fittedSize(for screen: NSRect) -> NSSize {
        let maxHeight = max(480, floor(screen.height - 16))
        return NSSize(width: SleepPanel.size.width, height: min(SleepPanel.size.height, maxHeight))
    }

    /// Keep a saved position that still touches a screen by clamping it inside
    /// that screen's visible frame. Returns nil if the saved spot is on no screen.
    nonisolated static func clampedFrame(for savedTopLeft: NSPoint, preferredSize: NSSize, screens: [NSRect]) -> NSRect? {
        let spot = NSRect(
            x: savedTopLeft.x, y: savedTopLeft.y - preferredSize.height,
            width: preferredSize.width, height: preferredSize.height)
        var bestScreen: NSRect?
        var bestArea: CGFloat = 0
        for screen in screens {
            let overlap = screen.intersection(spot)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                bestScreen = screen
            }
        }
        guard let screen = bestScreen else { return nil }
        let fitted = NSSize(
            width: preferredSize.width,
            height: min(preferredSize.height, max(480, floor(screen.height - 16))))
        let maxX = max(screen.minX, screen.maxX - fitted.width)
        let x = min(max(savedTopLeft.x, screen.minX), maxX)
        let minTopY = min(screen.maxY, screen.minY + fitted.height)
        let topY = min(max(savedTopLeft.y, minTopY), screen.maxY)
        return NSRect(x: x, y: topY - fitted.height, width: fitted.width, height: fitted.height)
    }

    nonisolated static func clampedTopLeft(for savedTopLeft: NSPoint, size: NSSize, screens: [NSRect]) -> NSPoint? {
        clampedFrame(for: savedTopLeft, preferredSize: size, screens: screens).map {
            NSPoint(x: $0.minX, y: $0.maxY)
        }
    }

    /// Show the panel where it was last left, or under the menu bar icon the
    /// first time or when that spot is no longer on a screen.
    func place(under button: NSStatusBarButton?) {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let corner = NSPointFromString(saved)
            let screens = NSScreen.screens.map(\.visibleFrame)
            if let rect = Self.clampedFrame(for: corner, preferredSize: SleepPanel.size, screens: screens) {
                moveProgrammatically { setFrame(rect, display: true) }
                return
            }
        }
        anchor(to: button)
    }

    func anchor(to button: NSStatusBarButton?) {
        guard let host = button?.window, let screen = host.screen ?? NSScreen.main else {
            moveProgrammatically { center() }
            return
        }
        let size = Self.fittedSize(for: screen.visibleFrame)
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let x = min(max(bounds.minX, host.frame.midX - size.width / 2), bounds.maxX - size.width)
        let rect = NSRect(x: x, y: bounds.maxY - size.height, width: size.width, height: size.height)
        moveProgrammatically { setFrame(rect, display: true) }
    }
}

extension View {
    /// Dragging any part of the panel that isn't a control moves the window. The window's
    /// own "movable by background" setting does not reach through SwiftUI content.
    @ViewBuilder func windowDrag() -> some View {
        if #available(macOS 15, *) { gesture(WindowDragGesture()) } else { self }
    }

    /// Avoid stacking a real-time Liquid Glass scroll-edge blur inside NSGlassEffectView.
    @ViewBuilder func noScrollEdgeBlur() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.none, for: .all) } else { self }
    }

    /// A placeholder drawn by Tandem. The system's own is too dim on the dark fields
    /// and ignores a colour set on it.
    func hinted(_ hint: String, when empty: Bool) -> some View {
        overlay(alignment: .topLeading) {
            if empty {
                Text(hint).foregroundStyle(.white.opacity(0.6)).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    /// The type for commands: small monospaced capitals.
    func commandType() -> some View { font(SleepPanel.label).textCase(.uppercase).tracking(0.9) }
}
