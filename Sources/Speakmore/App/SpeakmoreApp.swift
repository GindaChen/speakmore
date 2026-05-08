import SwiftUI
import KeyboardShortcuts
import Carbon.HIToolbox
import AppKit

/// macOS dictation app with Siri-like overlay.
/// - Dock icon + main window for settings/history
/// - fn key triggers overlay + recording (intercepted via CGEventTap)
/// - On stop: copies transcript to clipboard + pastes at cursor
@main
struct SpeakmoreApp: App {
    @State private var engine = TranscriptionEngine()
    @State private var apiKey: String = SpeakmoreConfig.dictationApiKey
    @State private var language: String = SpeakmoreConfig.selectedLanguage
    @AppStorage("onboardingComplete") private var onboardingComplete = false
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            if onboardingComplete {
                MainView(engine: engine, apiKey: $apiKey, language: $language)
                    .frame(minWidth: 500, minHeight: 400)
                    .onAppear {
                        AppDelegate.sharedEngine = engine
                    }
            } else {
                OnboardingView(onComplete: {
                    // Reload API key in case it was set during onboarding
                    apiKey = SpeakmoreConfig.dictationApiKey
                    onboardingComplete = true
                })
            }
        }
        .windowResizability(.contentMinSize)
    }

    init() {
        SpeakmoreConfig.bootstrapFromEnvironmentIfNeeded()
        AppDelegate.sharedEngine = engine
    }
}

// MARK: - AppDelegate

class AppDelegate: NSObject, NSApplicationDelegate {
    static var sharedEngine: TranscriptionEngine?
    static weak var shared: AppDelegate?
    static var followMouseScreen: Bool {
        get { UserDefaults.standard.bool(forKey: "followMouseScreen") }
        set { UserDefaults.standard.set(newValue, forKey: "followMouseScreen") }
    }
    static var panelPlacement: PanelPlacement {
        get {
            PanelPlacement(rawValue: UserDefaults.standard.string(forKey: "panelPlacement") ?? "") ?? .topRight
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "panelPlacement")
        }
    }
    static var unifiedPanelWidth: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "unifiedPanelWidth")).clamped(to: 0...1000, fallback: 400)
    }
    static var unifiedPanelHeight: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "unifiedPanelHeight")).clamped(to: 0...1000, fallback: 180)
    }
    /// Height of the unified panel when in secretary mode (typically taller)
    static var unifiedSecretaryHeight: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "unifiedSecretaryHeight")).clamped(to: 0...1000, fallback: 300)
    }
    /// Returns the current unified panel height based on active mode
    static var currentUnifiedHeight: CGFloat {
        (sharedEngine?.isSecretaryMode == true) ? unifiedSecretaryHeight : unifiedPanelHeight
    }
    static var secretaryPanelWidth: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "secretaryPanelWidth")).clamped(to: 0...1000, fallback: 400)
    }
    static var secretaryPanelHeight: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "secretaryPanelHeight")).clamped(to: 0...1000, fallback: 180)
    }
    static var workersPanelWidth: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "workersPanelWidth")).clamped(to: 0...1000, fallback: 400)
    }
    static var workersPanelHeight: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "workersPanelHeight")).clamped(to: 0...1000, fallback: 300)
    }
    static var taskOutputPanelWidth: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "taskOutputPanelWidth")).clamped(to: 0...1000, fallback: 400)
    }
    static var taskOutputPanelHeight: CGFloat {
        CGFloat(UserDefaults.standard.double(forKey: "taskOutputPanelHeight")).clamped(to: 0...1000, fallback: 300)
    }

    // ElevenLabs STT knobs (configurable from Settings tab)
    static var vadSilenceThreshold: Double = 2.0
    static var vadThreshold: Double = 0.4
    static var minSpeechDuration: Double = 100

    private var unifiedPanel: NSPanel?
    private var secretaryPanel: NSPanel?
    private var backgroundAgentsPanel: NSPanel?
    private var taskDetailPanels: [String: NSPanel] = [:]
    /// Spawned agent panels keyed by persona ID
    private var spawnedPanels: [String: NSPanel] = [:]
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    // Modifier single-tap tracking
    private var rightCmdDown = false
    private var rightOptDown = false
    private var rightShiftDown = false
    private var otherKeyWhileModifier = false
    // Timestamps for press duration check (distinguishes tap vs hold)
    private var rightCmdPressTime: CFAbsoluteTime = 0
    private var rightOptPressTime: CFAbsoluteTime = 0
    private var rightShiftPressTime: CFAbsoluteTime = 0
    static var sharedTapDuration: CFAbsoluteTime = UserDefaults.standard.double(forKey: "tapDurationMs") > 0
        ? UserDefaults.standard.double(forKey: "tapDurationMs") / 1000.0 : 0.2
    private var maxTapDuration: CFAbsoluteTime { AppDelegate.sharedTapDuration }

    // Right Cmd raw flag: NX_DEVICERCMDKEYMASK
    private let kRightCmdMask: UInt64  = 0x10
    // Right Option raw flag: NX_DEVICERALTKEYMASK
    private let kRightOptMask: UInt64  = 0x40
    // Right Shift raw flag: NX_DEVICERSHIFTKEYMASK
    private let kRightShiftMask: UInt64 = 0x04

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // Show tooltips after 200ms instead of the default ~1.5s
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 100])
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        createUnifiedPanel()
        createSecretaryPanel()
        createBackgroundAgentsPanel()
        setupKeyEventTap()
        setupCustomShortcuts()

        // Listen for toggle requests
        NotificationCenter.default.addObserver(
            forName: .toggleAgentPanel,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            if let persona = notif.userInfo?["persona"] as? AgentPersona {
                self?.toggleSpawnedPanel(for: persona)
            }
        }
        NotificationCenter.default.addObserver(
            forName: .openSecretaryTaskPanel,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            if let taskId = notif.userInfo?["taskId"] as? String {
                self?.showSecretaryTaskPanel(taskId: taskId)
            }
        }
        NotificationCenter.default.addObserver(
            forName: .toggleWorkersPanelVisibility,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let panel = self?.backgroundAgentsPanel else { return }
            if panel.isVisible { panel.orderOut(nil) } else { panel.orderFront(nil) }
        }
        NotificationCenter.default.addObserver(
            forName: .toggleSecretaryPanelVisibility,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let panel = self?.secretaryPanel else { return }
            if panel.isVisible { panel.orderOut(nil) } else { panel.orderFront(nil) }
        }

    }

    private func setupCustomShortcuts() {
        KeyboardShortcuts.onKeyUp(for: .toggleDictation) { [weak self] in
            self?.toggleDictation()
        }
        KeyboardShortcuts.onKeyUp(for: .togglePolish) { [weak self] in
            self?.togglePolish()
        }
        KeyboardShortcuts.onKeyUp(for: .cancelDictation) { [weak self] in
            self?.cancelDictation()
        }
        KeyboardShortcuts.onKeyUp(for: .toggleAgentMode) { [weak self] in
            self?.toggleAgentMode()
        }
    }

    // MARK: - Panel Grid Layout
    //
    // Grid anchored by the selected placement within the current screen.
    //   Col 0 = Unified panel (dictation + agent)
    //   Col 1+ = Spawned agents

    private let gridCellW: CGFloat = 290
    private let gridCellH: CGFloat = 250
    private let gridGap: CGFloat = 8
    private let gridPadding: CGFloat = 16
    /// Max columns before wrapping to next row
    private let gridMaxCols: Int = 5

    /// Calculate the frame for a grid position (row, col) based on the chosen anchor.
    private func gridFrame(
        row: Int,
        col: Int,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        on screen: NSScreen? = nil
    ) -> NSRect {
        guard let screen = screen ?? NSScreen.main else { return .zero }
        let w = width ?? gridCellW
        let h = height ?? gridCellH
        let origin = primaryOrigin(
            placement: Self.panelPlacement,
            unifiedSize: NSSize(width: w, height: h),
            on: screen
        )
        let horizontalSign = horizontalDirection(for: Self.panelPlacement)
        let verticalSign = verticalDirection(for: Self.panelPlacement)
        let x = origin.x + (horizontalSign * CGFloat(col) * (w + gridGap))
        let y = origin.y + (verticalSign * CGFloat(row) * (h + gridGap))
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private func primaryOrigin(
        placement: PanelPlacement,
        unifiedSize: NSSize,
        on screen: NSScreen
    ) -> CGPoint {
        let frame = screen.visibleFrame
        switch placement {
        case .topLeft:
            return CGPoint(
                x: frame.minX + gridPadding,
                y: frame.maxY - gridPadding - unifiedSize.height
            )
        case .topRight:
            return CGPoint(
                x: frame.maxX - gridPadding - unifiedSize.width,
                y: frame.maxY - gridPadding - unifiedSize.height
            )
        case .bottomLeft:
            return CGPoint(
                x: frame.minX + gridPadding,
                y: frame.minY + gridPadding
            )
        case .bottomRight:
            return CGPoint(
                x: frame.maxX - gridPadding - unifiedSize.width,
                y: frame.minY + gridPadding
            )
        case .center:
            return CGPoint(
                x: frame.midX - (unifiedSize.width / 2),
                y: frame.midY - (unifiedSize.height / 2)
            )
        }
    }

    private func horizontalDirection(for placement: PanelPlacement) -> CGFloat {
        switch placement {
        case .topLeft, .bottomLeft:
            return 1
        case .topRight, .bottomRight, .center:
            return -1
        }
    }

    private func verticalDirection(for placement: PanelPlacement) -> CGFloat {
        switch placement {
        case .topLeft, .topRight, .center:
            return -1
        case .bottomLeft, .bottomRight:
            return 1
        }
    }

    // MARK: - Unified Panel (grid 0,0)

    private func createUnifiedPanel() {
        let frame = gridFrame(
            row: 0,
            col: 0,
            width: Self.unifiedPanelWidth,
            height: Self.unifiedPanelHeight
        )

        let panel = ResizablePanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 10, height: 10)
        panel.maxSize = NSSize(width: 2000, height: 2000)

        let hostingView = NSHostingView(
            rootView: UnifiedPanelView(engine: AppDelegate.sharedEngine!)
        )
        panel.contentView = hostingView
        panel.orderOut(nil)

        unifiedPanel = panel
    }

    private func showPanel() {
        repositionPrimaryPanels()
        unifiedPanel?.orderFront(nil)
        if AppDelegate.sharedEngine?.isSecretaryMode == true {
            secretaryPanel?.orderFront(nil)
        } else {
            secretaryPanel?.orderOut(nil)
        }
    }

    private func hidePanel() {
        // If pinned, keep it visible
        if AppDelegate.sharedEngine?.overlayPinned == true { return }
        unifiedPanel?.orderOut(nil)
        secretaryPanel?.orderOut(nil)
    }

    /// Force-hide regardless of pin state
    private func forceHidePanel() {
        unifiedPanel?.orderOut(nil)
        secretaryPanel?.orderOut(nil)
    }

    private func createSecretaryPanel() {
        let unifiedFrame = gridFrame(
            row: 0,
            col: 0,
            width: Self.unifiedPanelWidth,
            height: Self.unifiedPanelHeight
        )
        let secretaryWidth = Self.secretaryPanelWidth
        let secretaryHeight = Self.secretaryPanelHeight
        let frame = NSRect(
            x: unifiedFrame.maxX - secretaryWidth,
            y: unifiedFrame.minY - gridGap - secretaryHeight,
            width: secretaryWidth,
            height: secretaryHeight
        )

        let panel = ResizablePanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 10, height: 10)
        panel.maxSize = NSSize(width: 2000, height: 2000)

        let hostingView = NSHostingView(
            rootView: SecretaryPanelView(engine: AppDelegate.sharedEngine!)
        )
        panel.contentView = hostingView
        panel.orderOut(nil)

        secretaryPanel = panel
    }

    private func createBackgroundAgentsPanel() {
        let unifiedFrame = gridFrame(
            row: 0,
            col: 0,
            width: Self.unifiedPanelWidth,
            height: Self.unifiedPanelHeight
        )
        let panelWidth = Self.workersPanelWidth
        let panelHeight = Self.workersPanelHeight
        let frame = NSRect(
            x: unifiedFrame.minX - gridGap - panelWidth,
            y: unifiedFrame.maxY - panelHeight,
            width: panelWidth,
            height: panelHeight
        )

        let panel = ResizablePanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 10, height: 10)
        panel.maxSize = NSSize(width: 2000, height: 2000)

        let hostingView = NSHostingView(
            rootView: BackgroundAgentsPanelView(engine: AppDelegate.sharedEngine!)
        )
        panel.contentView = hostingView
        panel.orderOut(nil)

        backgroundAgentsPanel = panel
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
    }

    private func preferredPrimaryScreen() -> NSScreen? {
        Self.followMouseScreen ? screenUnderMouse() : (unifiedPanel?.screen ?? NSScreen.main)
    }

    func repositionPrimaryPanels() {
        let targetScreen = preferredPrimaryScreen()
        guard let screen = targetScreen else { return }

        if let unifiedPanel = unifiedPanel {
            let currentSize = unifiedPanel.frame.size
            let newFrame = gridFrame(
                row: 0,
                col: 0,
                width: currentSize.width,
                height: currentSize.height,
                on: screen
            )
            unifiedPanel.setFrame(newFrame, display: false)
        }

        if let secretaryPanel = secretaryPanel {
            let currentSize = secretaryPanel.frame.size
            let unifiedSize = unifiedPanel?.frame.size ?? NSSize(width: 320, height: 280)
            let unifiedFrame = gridFrame(
                row: 0,
                col: 0,
                width: unifiedSize.width,
                height: unifiedSize.height,
                on: screen
            )
            let secretaryOrigin = secretaryPanelOrigin(
                placement: Self.panelPlacement,
                unifiedFrame: unifiedFrame,
                panelSize: currentSize
            )
            let newFrame = NSRect(
                x: secretaryOrigin.x,
                y: secretaryOrigin.y,
                width: currentSize.width,
                height: currentSize.height
            )
            secretaryPanel.setFrame(newFrame, display: false)
        }
    }

    func applyPanelPreferences() {
        if let unifiedPanel {
            unifiedPanel.setContentSize(NSSize(width: Self.unifiedPanelWidth, height: Self.currentUnifiedHeight))
        }
        if let secretaryPanel {
            secretaryPanel.setContentSize(NSSize(width: Self.secretaryPanelWidth, height: Self.secretaryPanelHeight))
        }
        for (_, panel) in taskDetailPanels {
            resizePanelKeepingCenter(
                panel,
                to: NSSize(width: Self.taskOutputPanelWidth, height: Self.taskOutputPanelHeight)
            )
        }
        repositionPrimaryPanels()
    }

    private func resizePanelKeepingCenter(_ panel: NSPanel, to size: NSSize) {
        let current = panel.frame
        let newFrame = NSRect(
            x: current.midX - (size.width / 2),
            y: current.midY - (size.height / 2),
            width: size.width,
            height: size.height
        )
        panel.setFrame(newFrame, display: true)
    }

    private func backgroundPanelOrigin(
        placement: PanelPlacement,
        unifiedFrame: NSRect,
        panelSize: NSSize
    ) -> CGPoint {
        switch placement {
        case .topLeft, .bottomLeft:
            return CGPoint(x: unifiedFrame.maxX + gridGap, y: unifiedFrame.maxY - panelSize.height)
        case .topRight, .bottomRight, .center:
            return CGPoint(x: unifiedFrame.minX - gridGap - panelSize.width, y: unifiedFrame.maxY - panelSize.height)
        }
    }

    private func secretaryPanelOrigin(
        placement: PanelPlacement,
        unifiedFrame: NSRect,
        panelSize: NSSize
    ) -> CGPoint {
        switch placement {
        case .topLeft, .topRight, .center:
            return CGPoint(x: unifiedFrame.maxX - panelSize.width, y: unifiedFrame.minY - gridGap - panelSize.height)
        case .bottomLeft, .bottomRight:
            return CGPoint(x: unifiedFrame.maxX - panelSize.width, y: unifiedFrame.maxY + gridGap)
        }
    }

    // MARK: - Spawned Agent Panels (grid: fill from col 1, then wrap down)

    /// Next grid slot for a spawned panel.
    private func nextSpawnSlot() -> (row: Int, col: Int) {
        // Spawned panels start at col 1 (col 0 = unified panel)
        let index = spawnedPanels.count
        let availableCols = gridMaxCols - 1  // cols 1..gridMaxCols-1
        let row = index / availableCols
        let col = 1 + (index % availableCols)
        return (row, col)
    }

    private func toggleSpawnedPanel(for persona: AgentPersona) {
        // If already open, close it
        if let existing = spawnedPanels[persona.id] {
            if existing.isVisible {
                existing.orderOut(nil)
            } else {
                existing.orderFront(nil)
            }
            return
        }

        // Spawn a new panel
        let slot = nextSpawnSlot()
        let frame = gridFrame(row: slot.row, col: slot.col, width: 280, height: 220)

        let panel = ResizablePanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 10, height: 10)
        panel.maxSize = NSSize(width: 2000, height: 2000)

        let personaId = persona.id
        let hostingView = NSHostingView(
            rootView: SpawnedAgentPanelView(persona: persona) { [weak self] in
                self?.closeSpawnedPanel(personaId)
            }
        )
        panel.contentView = hostingView
        panel.orderFront(nil)

        spawnedPanels[persona.id] = panel
        print("[App] Spawned \(persona.name) at grid (\(slot.row), \(slot.col))")
    }

    private func closeSpawnedPanel(_ personaId: String) {
        spawnedPanels[personaId]?.orderOut(nil)
        spawnedPanels.removeValue(forKey: personaId)
    }

    private func showSecretaryTaskPanel(taskId: String) {
        if let existing = taskDetailPanels[taskId] {
            existing.orderFront(nil)
            return
        }

        let screenFrame = (preferredPrimaryScreen() ?? NSScreen.main)?.visibleFrame ?? .zero
        let panelWidth = Self.taskOutputPanelWidth
        let panelHeight = Self.taskOutputPanelHeight
        let frame = NSRect(
            x: screenFrame.midX - (panelWidth / 2),
            y: screenFrame.midY - (panelHeight / 2),
            width: panelWidth,
            height: panelHeight
        )

        let panel = ResizablePanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.minSize = NSSize(width: 10, height: 10)
        panel.maxSize = NSSize(width: 2000, height: 2000)

        let hostingView = NSHostingView(
            rootView: SecretaryTaskOutputPanelView(
                engine: AppDelegate.sharedEngine!,
                taskId: taskId
            ) { [weak self] in
                self?.closeSecretaryTaskPanel(taskId)
            }
        )
        panel.contentView = hostingView
        panel.orderFront(nil)
        taskDetailPanels[taskId] = panel
    }

    private func closeSecretaryTaskPanel(_ taskId: String) {
        taskDetailPanels[taskId]?.orderOut(nil)
        taskDetailPanels.removeValue(forKey: taskId)
    }

    // MARK: - CGEventTap (Right Cmd / Right Option / Right Shift / ESC)
    //
    // Detects single-tap of Right Command (toggle dictation),
    // Right Command + / (run all secretary tasks),
    // Right Option (toggle dictation/secretary mode), Right Shift (commit current context),
    // Right Option + . (toggle pin),
    // and ESC (cancel dictation).

    private func setupKeyEventTap() {
        let mask: CGEventMask =
            (1 << CGEventType.flagsChanged.rawValue) |
            (1 << CGEventType.keyDown.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
                guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
                let appDelegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
                return appDelegate.handleKeyEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            print("[App] CGEventTap FAILED")
            promptAccessibilityPermission()
            return
        }

        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// CGEventTap callback for the global modifier-only shortcuts and ESC.
    private func handleKeyEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // Re-enable if disabled by system
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }

        // --- keyDown: ESC and modifier chords ---
        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

            // ESC → cancel dictation
            if keyCode == 53 {
                if let engine = AppDelegate.sharedEngine, !engine.isIdle {
                    otherKeyWhileModifier = true
                    DispatchQueue.main.async { self.cancelDictation() }
                    return nil
                }
            }

            // Right Cmd + M → new session
            if keyCode == 46 && rightCmdDown {
                otherKeyWhileModifier = true
                DispatchQueue.main.async { self.newSession() }
                return nil
            }

            // Right Cmd + , → open Speakmore settings (keyCode 43 = comma)
            if keyCode == 43 && rightCmdDown {
                otherKeyWhileModifier = true
                DispatchQueue.main.async { self.openSettings() }
                return nil
            }

            // Right Cmd + / → run all secretary tasks
            // keyCode 44 = / (slash)
            if keyCode == 44 && rightCmdDown {
                otherKeyWhileModifier = true
                DispatchQueue.main.async { self.runAllSecretaryTasks() }
                return nil
            }

            // Right Opt + . → toggle pin
            // keyCode 47 = . (period)
            if keyCode == 47 && rightOptDown {
                otherKeyWhileModifier = true
                DispatchQueue.main.async { self.toggleOverlayPin() }
                return nil
            }

            // Any key while modifier held → not a single tap
            otherKeyWhileModifier = true
            return Unmanaged.passUnretained(event)
        }

        // --- flagsChanged: detect Right Cmd, Right Option, Right Shift single taps ---
        guard type == .flagsChanged else {
            return Unmanaged.passUnretained(event)
        }

        let rawFlags = event.flags.rawValue
        let deviceFlags = rawFlags & 0xFF  // NX device-dependent bits

        // Debug: log all flags changes
        print("[Keys] flagsChanged rawFlags=0x\(String(rawFlags, radix: 16)) deviceFlags=0x\(String(deviceFlags, radix: 16)) cmd=\(rightCmdDown) opt=\(rightOptDown) shift=\(rightShiftDown) chord=\(otherKeyWhileModifier)")

        // If any modifier key changes while another is already held → chord, not single tap
        let anyModHeld = rightCmdDown || rightOptDown || rightShiftDown

        // Right Command
        let rightCmdNow = (deviceFlags & UInt64(kRightCmdMask)) != 0
        if rightCmdNow && !rightCmdDown {
            rightCmdDown = true
            rightCmdPressTime = CFAbsoluteTimeGetCurrent()
            if anyModHeld { otherKeyWhileModifier = true } else { otherKeyWhileModifier = false }
            print("[Keys] Right Cmd DOWN, chord=\(otherKeyWhileModifier)")
        } else if !rightCmdNow && rightCmdDown {
            rightCmdDown = false
            let held = CFAbsoluteTimeGetCurrent() - rightCmdPressTime
            print("[Keys] Right Cmd UP, chord=\(otherKeyWhileModifier), held=\(String(format: "%.0fms", held * 1000))")
            if !otherKeyWhileModifier && held < maxTapDuration {
                DispatchQueue.main.async { self.toggleDictation() }
                return nil
            }
        }

        // Right Option → toggle dictation/secretary mode (only if panel is on)
        let rightOptNow = (deviceFlags & UInt64(kRightOptMask)) != 0
        if rightOptNow && !rightOptDown {
            rightOptDown = true
            rightOptPressTime = CFAbsoluteTimeGetCurrent()
            if anyModHeld { otherKeyWhileModifier = true } else { otherKeyWhileModifier = false }
            print("[Keys] Right Opt DOWN, chord=\(otherKeyWhileModifier)")
        } else if !rightOptNow && rightOptDown {
            rightOptDown = false
            let held = CFAbsoluteTimeGetCurrent() - rightOptPressTime
            print("[Keys] Right Opt UP, chord=\(otherKeyWhileModifier), held=\(String(format: "%.0fms", held * 1000))")
            if !otherKeyWhileModifier && held < maxTapDuration {
                // Toggle mode if the panel is active or pinned
                if let engine = AppDelegate.sharedEngine, !engine.isIdle || engine.overlayPinned {
                    DispatchQueue.main.async { self.toggleAgentMode() }
                    return nil
                }
            }
        }

        // Right Shift → explicit commit
        let rightShiftNow = (deviceFlags & UInt64(kRightShiftMask)) != 0
        if rightShiftNow && !rightShiftDown {
            rightShiftDown = true
            rightShiftPressTime = CFAbsoluteTimeGetCurrent()
            if anyModHeld { otherKeyWhileModifier = true } else { otherKeyWhileModifier = false }
            print("[Keys] Right Shift DOWN, chord=\(otherKeyWhileModifier)")
        } else if !rightShiftNow && rightShiftDown {
            rightShiftDown = false
            let held = CFAbsoluteTimeGetCurrent() - rightShiftPressTime
            print("[Keys] Right Shift UP, chord=\(otherKeyWhileModifier), held=\(String(format: "%.0fms", held * 1000))")
            if !otherKeyWhileModifier && held < maxTapDuration {
                DispatchQueue.main.async { self.commitCurrentContext() }
                return nil
            }
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Actions

    private func toggleDictation() {
        guard let engine = AppDelegate.sharedEngine else { return }

        if engine.isIdle {
            print("[App] → starting dictation")
            showPanel()
            let lang = SpeakmoreConfig.selectedLanguage
            engine.toggle(
                apiKey: SpeakmoreConfig.dictationApiKey,
                language: lang == "auto" ? nil : lang
            )
        } else if engine.isRecording {
            print("[App] → stopping dictation")
            engine.stopRecording()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.hidePanel()
            }
        }
    }

    private func togglePolish() {
        PolishService.isEnabled.toggle()
        UserDefaults.standard.set(PolishService.isEnabled, forKey: "polishEnabled")
        print("[App] Polish \(PolishService.isEnabled ? "ON" : "OFF")")
    }

    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        // Find the main app window (any window that's not our floating panel)
        if let w = NSApp.windows.first(where: { !($0 is ResizablePanel) && $0.canBecomeMain }) {
            w.makeKeyAndOrderFront(nil)
            print("[App] Opened settings")
        } else {
            // If the main window was closed, re-open it
            NSApp.sendAction(Selector(("newWindowForTab:")), to: nil, from: nil)
            print("[App] Re-opened settings window")
        }
    }

    private func toggleAgentMode() {
        guard let engine = AppDelegate.sharedEngine else { return }
        engine.togglePrimaryMode()
        print("[App] Mode → \(engine.interactionMode.rawValue)")
        showPanel()
    }

    private func commitCurrentContext() {
        guard let engine = AppDelegate.sharedEngine, engine.isRecording else { return }
        // Commit any partial text
        engine.commitPendingTranscript()
        if engine.isSecretaryMode {
            engine.secretaryService.requestExecutionCommit()
            showPanel()
            print("[App] Secretary explicit commit")
        } else {
            print("[App] Early commit")
        }
        // In agent mode, also send to agent immediately
        if engine.isAgentMode {
            engine.sendCommittedSegmentToAgent()
        }
    }

    private func toggleOverlayPin() {
        guard let engine = AppDelegate.sharedEngine else { return }
        engine.overlayPinned.toggle()
        if engine.overlayPinned {
            showPanel()
        } else if engine.isIdle {
            forceHidePanel()
        }
        print("[App] Overlay pin \(engine.overlayPinned ? "ON" : "OFF")")
    }

    private func runAllSecretaryTasks() {
        guard let engine = AppDelegate.sharedEngine else { return }
        engine.secretaryService.executeAllPending()
        showPanel()
        print("[App] Run all secretary tasks")
    }

    private func cancelDictation() {
        guard let engine = AppDelegate.sharedEngine, !engine.isIdle else { return }
        print("[App] → cancelling dictation")
        engine.cancelRecording()
        forceHidePanel()
    }

    private func newSession() {
        guard let engine = AppDelegate.sharedEngine else { return }
        if engine.isAgentMode {
            // Commit any pending speech, then reset agent conversation
            engine.commitPendingTranscript()
            engine.agentService.reset()
            print("[App] New agent session")
        } else if engine.isSecretaryMode {
            // Clear both the visible transcript and secretary context/tasks
            engine.commitPendingTranscript()
            engine.store.reset()
            engine.secretaryService.reset()
            print("[App] New secretary session")
        } else {
            // Commit any partial text so it's preserved in history, then clear
            engine.commitPendingTranscript()
            engine.store.reset()
            print("[App] New dictation session")
        }
    }

    // MARK: - Load API Key

    /// Open System Settings → Accessibility and show alert
    private func promptAccessibilityPermission() {
        // First check WITHOUT prompting
        let trusted = AXIsProcessTrusted()
        if trusted {
            print("[App] Already trusted for accessibility ✓")
            return
        }
        // Not trusted — show the system prompt once
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        print("[App] Accessibility permission requested — grant and restart the app")
    }

    deinit {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), src, .commonModes)
        }
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>, fallback: CGFloat) -> CGFloat {
        if self == 0 { return fallback }
        if self < range.lowerBound { return range.lowerBound }
        if self > range.upperBound { return range.upperBound }
        return self
    }
}
