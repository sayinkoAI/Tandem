import AppKit
import SwiftUI

struct SleepPanel: View {
    static let size = CGSize(width: 340, height: 800)
    private static let accent = LinearGradient(
        colors: [Color(red: 0.37, green: 0.33, blue: 0.89), Color(red: 0.29, green: 0.24, blue: 0.78)],
        startPoint: .leading, endPoint: .trailing)

    @Bindable var model: SleepModel
    /// Off for rendered previews, which supply their own windows and permissions.
    var refreshes = true
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text(model.showsSettings ? "Settings" : "Tandem").font(.title3.weight(.semibold))
                // The empty stretch of the header is the handle for moving the panel.
                DragHandle().frame(maxWidth: .infinity).frame(height: 28).help("Drag to move Tandem")
                Button {
                    model.showsSettings.toggle()
                } label: {
                    Image(systemName: model.showsSettings ? "chevron.backward" : "gearshape")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(model.showsSettings ? "Back" : "Settings")
                .disabled(model.busy)
                // Quitting Tandem while Skydive is closed would leave nothing to reopen it.
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(model.busy)
                    .help(model.busy ? "Press Wake now first" : "Quit Tandem")
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Close")
            }

            if model.showsSettings {
                settings
            } else {
                main
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .task {
            while refreshes && !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @ViewBuilder private var settings: some View {
        Toggle(isOn: $model.continuePastPause) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Continue past Skydive’s usage pause").font(.callout)
                Text("Can spend credits beyond the pause.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)

        Divider()

        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $model.checkEnabled) {
                Text("Finish check").font(.subheadline.weight(.semibold))
            }
            .toggleStyle(.switch)
            Text(
                "When on, you can say what “finished” looks like when waiting on a window. Stillness then only decides when to ask: a decision service decides whether to wake Skydive. Any service that accepts the shared decision request works."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Label(model.checkStatus, systemImage: model.checkReady ? "checkmark.circle.fill" : "circle.dashed")
                .font(.callout).foregroundStyle(model.checkReady ? .green : .secondary)
            settingField("Address, such as https://example.com/v1/decisions", text: $model.endpoint)
            HStack(spacing: 8) {
                Text("Model").font(.caption).foregroundStyle(.secondary)
                settingField(Judge.defaultModel, text: $model.modelName)
            }
            if model.hasKey {
                Label("Key saved for \(model.serviceName)", systemImage: "key.fill").font(.callout)
                HStack {
                    Button("Test key") { Task { await model.testKey() } }
                    Button("Remove key") { model.removeKey() }
                }
            } else {
                SecureField("Paste the service’s key", text: $model.keyDraft)
                    .textFieldStyle(.plain)
                    .padding(10)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                Button("Save key") {
                    model.saveKey(model.keyDraft)
                    model.keyDraft = ""
                }
                .disabled(model.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !model.keyStatus.isEmpty {
                Text(model.keyStatus).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            Text(
                "The key is kept in your login keychain for this address only, and stays there while the check is off. Nothing is sent unless the check is on and you fill in “Finished when”. Then, each time the window goes still, Tandem sends: two pictures of the window (when the wait began and now), the app name and window title, your “Finished when” line, and how long it has watched and been still. Your note to yourself is never sent."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var main: some View {

        VStack(alignment: .leading, spacing: 6) {
            Text("Wake after").font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                ForEach(Trigger.timers) { trigger in
                    chip(trigger.label, chosen: model.trigger == trigger) { model.trigger = trigger }
                }
            }
        }
        .disabled(model.busy)

        VStack(alignment: .leading, spacing: 6) {
            Text("Or when a window goes still").font(.subheadline.weight(.semibold))
            if !model.hasScreenAccess {
                Text("Watching a window needs Screen Recording access.").font(.caption)
                Button("Allow Screen Recording") { WindowWatcher.requestAccess() }
            } else if model.windows.isEmpty && !model.chosenMissing {
                Text("No open windows found.").font(.caption).foregroundStyle(.secondary)
            } else {
                let rows = VStack(spacing: 6) {
                    ForEach(model.windows) { window in
                        windowRow(window)
                    }
                }
                if model.windows.count > 5 {
                    ScrollView { rows }.frame(height: 236)
                } else {
                    rows
                }
                if model.trigger.needsLimit {
                    HStack(spacing: 8) {
                        Text("Still for").font(.caption).foregroundStyle(.secondary).fixedSize()
                            .frame(width: 74, alignment: .leading)
                        ForEach(Trigger.stillChoices, id: \.self) { seconds in
                            chip(Trigger.stillLabel(seconds), chosen: model.stillSeconds == seconds, height: 26) {
                                model.stillSeconds = seconds
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Text("Give up after").font(.caption).foregroundStyle(.secondary).fixedSize()
                            .frame(width: 74, alignment: .leading)
                        ForEach(Trigger.limits, id: \.self) { minutes in
                            chip(Trigger.limitLabel(minutes), chosen: model.limit == minutes, height: 26) {
                                model.limit = minutes
                            }
                        }
                    }
                    if model.checkReady {
                        TextField("Finished when… (optional)", text: $model.criterion, axis: .vertical)
                            .textFieldStyle(.plain)
                            .lineLimit(1...2)
                            .padding(8)
                            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                        Text(
                            model.criterion.isEmpty
                                ? "Say what the window shows when the job is done, to have it checked before waking."
                                : "Each time it goes still, sends \(model.serviceName) two pictures of this window, its app and title, this line and the wait times. Your note is not sent."
                        )
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .disabled(model.busy)

        if model.chosenMissing && !model.busy {
            Label("The window you chose isn’t on screen now. Pick a window or a timer.", systemImage: "eye.slash")
                .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Note to yourself").font(.subheadline.weight(.semibold))
                Spacer()
                if !model.message.isEmpty && !model.busy {
                    Button("Clear") { model.message = "" }.buttonStyle(.link).font(.caption)
                }
            }
            TextField("What should you do when you wake up?", text: $model.message, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(3...6)
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                .disabled(model.busy)
            Text("You wake with no memory of this chat. Say what you were doing and what to do next.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if !model.hasAccess {
            VStack(alignment: .leading, spacing: 6) {
                Text("Waking Skydive with a note needs Accessibility access.")
                    .font(.caption)
                Button("Open Accessibility Settings") { Skydive.promptForAccess() }
            }
        }

        action

        if !model.log.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var action: some View {
        switch model.stage {
        case .idle:
            sleepButton(model.trigger.summary)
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
                                    : "Still for \(Int(model.stillFor)) of \(model.stillSeconds) s · gives up in \(clock)"
                            )
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                    } else {
                        status("Asleep · waking in \(clock)")
                    }
                }
                Button("Wake now") { model.wakeNow() }
            }
        case .waking:
            status("Waking Skydive…")
        case .finished(let text):
            VStack(alignment: .leading, spacing: 8) {
                Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                sleepButton("Sleep again")
            }
        case .paused:
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    "Skydive is paused at its usage limit. The message is waiting behind it.",
                    systemImage: "pause.circle.fill"
                )
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                Button("Continue in Skydive") { model.pressContinue() }
                sleepButton("Sleep again")
            }
        case .failed(let text):
            VStack(alignment: .leading, spacing: 8) {
                Label(text, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canRetryWake {
                    // Skydive is closed. Starting a new sleep can’t work until it is back.
                    Button("Retry wake") { model.retryWake() }.controlSize(.large)
                    Button("Forget this wake") { model.forgetWake() }.buttonStyle(.link).font(.caption)
                } else {
                    sleepButton("Try again")
                }
            }
        }
    }

    private func chip(_ title: String, chosen: Bool, height: CGFloat = 36, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Text(title)
                .font(height < 30 ? .caption.weight(.medium) : .callout.weight(.medium))
                .foregroundStyle(chosen ? .white : .primary)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(
                    chosen ? AnyShapeStyle(Self.accent) : AnyShapeStyle(.quaternary.opacity(0.6)),
                    in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func windowRow(_ window: WindowRef) -> some View {
        let chosen = model.trigger == .window(window)
        let front = window == model.windows.first
        return Button {
            model.trigger = .window(window)
        } label: {
            HStack(spacing: 9) {
                if let icon = NSRunningApplication(processIdentifier: window.pid)?.icon {
                    Image(nsImage: icon).resizable().frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(window.title.isEmpty ? window.app : window.title)
                        .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                    Text(front ? "\(window.app) · front window" : window.app)
                        .font(.caption).opacity(0.75)
                }
            }
            .foregroundStyle(chosen ? .white : .primary)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 10)
            .background(
                chosen ? AnyShapeStyle(Self.accent) : AnyShapeStyle(.quaternary.opacity(0.6)),
                in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(window.title.isEmpty ? window.app : window.title), \(window.app)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func settingField(_ prompt: String, text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .textFieldStyle(.plain)
            .font(.callout)
            .autocorrectionDisabled()
            .padding(8)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    private func sleepButton(_ title: String) -> some View {
        Button(action: model.sleep) {
            Label(title, systemImage: "moon.stars.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Self.accent, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }

    private func status(_ text: String) -> some View {
        Text(text)
            .font(.title3.weight(.semibold))
            .monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Dragging this view moves the window it is in.
struct DragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

final class FloatingPanel: NSPanel, NSWindowDelegate {
    private static let originKey = "panelOrigin"

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(model: SleepModel) {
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
        backgroundColor = .clear
        contentView = NSHostingView(rootView: SleepPanel(model: model) { [weak self] in self?.orderOut(nil) })
        delegate = self
    }

    /// Remember where the panel was dragged to.
    func windowDidMove(_ notification: Notification) {
        UserDefaults.standard.set(NSStringFromPoint(frame.origin), forKey: Self.originKey)
    }

    /// Show the panel where it was last left, or under the menu bar icon the
    /// first time or when that spot is no longer on a screen.
    func place(under button: NSStatusBarButton?) {
        if let saved = UserDefaults.standard.string(forKey: Self.originKey) {
            let spot = NSRect(origin: NSPointFromString(saved), size: frame.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersection(spot).height >= 120 }) {
                setFrameOrigin(spot.origin)
                return
            }
        }
        anchor(to: button)
    }

    func anchor(to button: NSStatusBarButton?) {
        guard let host = button?.window, let screen = host.screen ?? NSScreen.main else {
            center()
            return
        }
        let bounds = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let x = min(max(bounds.minX, host.frame.midX - frame.width / 2), bounds.maxX - frame.width)
        setFrameTopLeftPoint(NSPoint(x: x, y: bounds.maxY))
    }
}
