import AppKit
import Observation
import WoofCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator!
    private var status: StatusItemController!
    private var animator: DogAnimator!
    private var popover: PopoverController!
    private var settingsWindow: SettingsWindowController!
    private let bark = BarkPlayer()
    private var reminderTask: Task<Void, Never>?
    private let optionKey = OptionKeyMonitor()
    private let iconUpdater = AppIconUpdater()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = SettingsStore()
        let sampler = Sampler(
            source: LibprocProcessSource(),
            grouper: AppGrouper(selfPID: getpid(), currentUID: getuid(), appInfo: BundleAppInfoProvider()),
            machine: LiveMachineStateSource()
        )
        // ProcessActions is only driven from the popover, i.e. on the main thread.
        let signaller = PosixSignaller(quitApp: { pid in
            MainActor.assumeIsolated { NSRunningApplication(processIdentifier: pid)?.terminate() ?? false }
        })
        coordinator = AppCoordinator(settings: settings, sampler: sampler, actions: ProcessActions(signaller: signaller))
        settingsWindow = SettingsWindowController(settings: settings) { [weak self] in self?.coordinator.forgetUsual() }

        status = StatusItemController()
        animator = DogAnimator(button: status.button, skin: coordinator.skin)
        iconUpdater.apply(coordinator.skin)
        popover = PopoverController(
            status: status,
            optionKey: optionKey,
            content: PopoverView(coordinator: coordinator, optionKey: optionKey) { [weak self] in
                // Leaving an alert for Settings counts as a dismissal (no-op unless popoverMode == .alert).
                self?.coordinator.popoverDismissedByUser()
                self?.popover.close()
                self?.settingsWindow.show()
            }
        )

        status.onLeftClick = { [weak self] in
            guard let self else { return }
            if !self.popover.isShown {
                self.coordinator.popoverMode = self.coordinator.alertingKeys.isEmpty ? .list : .alert
            }
            self.popover.toggle()
        }
        status.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }
        popover.onUserDismiss = { [weak self] in self?.coordinator.popoverDismissedByUser() }
        coordinator.onMoodChange = { [weak self] mood in
            if mood != .barking { self?.cancelReminders() }
            self?.refreshDog()
        }
        coordinator.onTick = { [weak self] in self?.refreshDog() }
        // The bark doesn't open the popover; a click on the barking dog opens it in alert mode.
        coordinator.onAlert = { [weak self] in
            guard let self else { return }
            self.playBark()
            self.scheduleReminders()
        }

        observeSkin()
        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.saveUsual()
    }

    /// Ticks stop while paused, so a skin change reaches the dog and app icon on its own.
    /// onChange fires before the new value lands (willSet), hence the hop before refreshing.
    private func observeSkin() {
        withObservationTracking {
            _ = coordinator.settings.skinID
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshDog()
                self?.observeSkin()
            }
        }
    }

    private func playBark() {
        guard !coordinator.settings.soundMuted, !QuietHours.contains(Date()) else { return }
        Task { [weak self] in
            guard !(await BarkFocusFilter.isSilencing()), let self else { return }
            // The Focus lookup is async; the dog may have calmed or been muted meanwhile.
            guard self.coordinator.mood == .barking, !self.coordinator.settings.soundMuted else { return }
            self.bark.play(self.coordinator.skin.barkSoundName)
        }
    }

    /// Re-barks at +10/+30/+90 s after the first bark while the dog is still in the red state.
    private func scheduleReminders() {
        reminderTask?.cancel()
        reminderTask = Task { [weak self] in
            var elapsed = 0
            for offset in [10, 30, 90] {
                try? await Task.sleep(for: .seconds(offset - elapsed))
                elapsed = offset
                guard !Task.isCancelled, let self, self.coordinator.mood == .barking else { return }
                self.playBark()
            }
        }
    }

    private func cancelReminders() {
        reminderTask?.cancel()
        reminderTask = nil
    }

    private func refreshDog() {
        animator.update(mood: coordinator.mood, skin: coordinator.skin)
        iconUpdater.apply(coordinator.skin)
        let mood = coordinator.mood
        if mood == .barking, let app = coordinator.headlineEntity()?.entity.displayName {
            status.setDescription("woofWoofCPU: barking at \(app)")
        } else {
            status.setDescription("woofWoofCPU: \(mood.rawValue)")
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let paused = coordinator.settings.isPaused(now: Date())
        if paused {
            menu.addItem(ClosureMenuItem("Resume watching") { [weak self] in self?.coordinator.resume() })
        } else {
            let pause = NSMenu()
            pause.addItem(ClosureMenuItem("For 30 minutes") { [weak self] in self?.coordinator.pause(for: 30 * 60) })
            pause.addItem(ClosureMenuItem("For 1 hour") { [weak self] in self?.coordinator.pause(for: 60 * 60) })
            pause.addItem(ClosureMenuItem("Until I resume") { [weak self] in self?.coordinator.pause(for: nil) })
            let item = NSMenuItem(title: "Pause watching", action: nil, keyEquivalent: "")
            item.submenu = pause
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let mute = ClosureMenuItem("Mute bark") { [weak self] in self?.coordinator.settings.soundMuted.toggle() }
        mute.state = coordinator.settings.soundMuted ? .on : .off
        menu.addItem(mute)
        menu.addItem(ClosureMenuItem("Settings…") { [weak self] in self?.settingsWindow.show() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("About woofWoofCPU") { Self.showAbout() })
        menu.addItem(ClosureMenuItem("Quit woofWoofCPU") { NSApp.terminate(nil) })
        return menu
    }

    /// Shown as "More about woofWoofCPU" in About once the page exists.
    private static let aboutPage: String? = nil

    private static func showAbout() {
        let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 4
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: centered]
        func text(_ string: String, link: String? = nil) -> NSAttributedString {
            var attributes = plain
            if let link { attributes[.link] = URL(string: link)! }
            return NSAttributedString(string: string, attributes: attributes)
        }
        let side = font.pointSize
        let mark = NSImage(named: "GitHubMark")!
        // Drawing handler resolves labelColor at draw time, so the mark follows dark mode.
        let tinted = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            mark.draw(in: rect)
            NSColor.labelColor.set()
            rect.fill(using: .sourceIn)
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = tinted
        attachment.bounds = CGRect(x: 0, y: -2, width: side, height: side)
        let credits = NSMutableAttributedString(attributedString: text("Mircea Militaru  "))
        credits.append(NSAttributedString(attachment: attachment))
        credits.append(text(" micmnm", link: "https://github.com/micmnm"))
        // The licence requires the bark credit to ship with the app; the long form lives on the about page.
        credits.append(text("\nBark by "))
        credits.append(text("Amada44, CC BY-SA 3.0", link: "https://commons.wikimedia.org/wiki/File:Barking_of_a_dog.ogg"))
        if let aboutPage {
            credits.append(text("\n"))
            credits.append(text("More about woofWoofCPU", link: aboutPage))
        }
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

/// NSMenuItem that runs a closure, so menus don't need @objc selectors per item.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}
