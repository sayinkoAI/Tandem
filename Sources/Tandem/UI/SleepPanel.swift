import AppKit
import SwiftUI

struct SleepPanel: View {
    static let size = CGSize(width: 340, height: 560)
    private static let accent = LinearGradient(
        colors: [Color(red: 0.37, green: 0.33, blue: 0.89), Color(red: 0.29, green: 0.24, blue: 0.78)],
        startPoint: .leading, endPoint: .trailing)

    @Bindable var model: SleepModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Tandem").font(.title3.weight(.semibold))
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Close")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Wake after").font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    ForEach(Trigger.timers) { trigger in
                        let chosen = model.trigger == trigger
                        Button {
                            model.trigger = trigger
                        } label: {
                            Text(trigger.label)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(chosen ? .white : .primary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    chosen ? AnyShapeStyle(Self.accent) : AnyShapeStyle(.quaternary.opacity(0.6)),
                                    in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .disabled(model.busy)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Wake message").font(.subheadline.weight(.semibold))
                TextField("No message. Skydive is only reopened.", text: $model.message, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...4)
                    .padding(10)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
                    .disabled(model.busy)
                Text(
                    model.sendsMessage
                        ? "Pasted and sent once after Skydive reopens." : "Skydive reopens with no text."
                )
                .font(.caption).foregroundStyle(.secondary)
            }

            if model.sendsMessage {
                Toggle(isOn: $model.continuePastPause) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Continue past Skydive’s usage pause").font(.callout)
                        Text("Can spend credits beyond the pause.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(model.busy)
            }

            if model.sendsMessage && !model.hasAccess {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sending the message needs Accessibility access.")
                        .font(.caption)
                    Button("Open Accessibility Settings") { Skydive.promptForAccess() }
                }
            }

            action

            if !model.busy {
                Button("Check Skydive’s composer") { model.check() }
                    .buttonStyle(.link).font(.caption)
            }

            if !model.log.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(model.log.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .task {
            while !Task.isCancelled {
                model.refreshAccess()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @ViewBuilder private var action: some View {
        switch model.stage {
        case .idle:
            sleepButton(model.trigger.summary)
        case .quitting:
            status("Quitting Skydive…")
        case .asleep(let until):
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
                    status("Asleep · waking in \(left / 60):\(String(format: "%02d", left % 60))")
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
                sleepButton("Try again")
            }
        }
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

final class FloatingPanel: NSPanel {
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
