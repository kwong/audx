import SwiftUI

extension Notification.Name {
    static let dismissPopover = Notification.Name("dismissPopover")
}

class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}

private extension Bundle {
    var audxVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }
}

private let idleTimeoutRange: ClosedRange<Double> = 0...30

private func normalizedIdleTimeoutMinutes(_ value: Double) -> Double {
    min(max(round(value), idleTimeoutRange.lowerBound), idleTimeoutRange.upperBound)
}

private func idleTimeoutDisplayText(_ value: Double) -> String {
    let normalizedValue = Int(normalizedIdleTimeoutMinutes(value))
    if normalizedValue == 0 {
        return "Never"
    }
    let unitLabel = normalizedValue == 1 ? "min" : "mins"
    return "\(normalizedValue) \(unitLabel)"
}

@main
struct audxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()

    var body: some Scene {
        // No SwiftUI scenes — everything is managed manually via NSStatusItem + NSPopover
        // Settings window is shown on demand via AppState.showSettingsWindow()
        Settings { EmptyView() }
    }
}

struct PopoverContentView: View {
    @ObservedObject var appState: AppState
    
    @AppStorage("idleTimeoutMinutes") private var idleTimeoutMinutes: Double = 15.0
    @AppStorage("shortcutName") private var shortcutName: String = "⌘ \\"

    private var normalizedIdleTimeout: Double {
        normalizedIdleTimeoutMinutes(idleTimeoutMinutes)
    }

    private var sliderValue: Binding<Double> {
        Binding<Double>(
            get: { normalizedIdleTimeout },
            set: { idleTimeoutMinutes = normalizedIdleTimeoutMinutes($0) }
        )
    }

    private var appVersion: String { Bundle.main.audxVersion }
    
    var body: some View {
        VStack(spacing: 0) {
            // Device List with Liquid styling
            ExpandedDeviceListView(
                audioManager: appState.audioManager,
                bluetoothManager: appState.bluetoothManager
            )
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 8)
            
            Divider().padding(.horizontal, 12)
            
            // BT Device Idle Timeout
            VStack(alignment: .leading, spacing: 8) {
                Text("BT Device Idle Timeout: \(idleTimeoutDisplayText(normalizedIdleTimeout))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.secondary)
                CustomSlider(value: sliderValue, maxValue: idleTimeoutRange.upperBound)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            
            Divider().padding(.horizontal, 12)
            
            // Bottom actions
            HStack(spacing: 8) {
                // Shortcut hint
                Text(shortcutName)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.gray.opacity(0.15))
                    )

                Text("v\(appVersion)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundColor(.secondary.opacity(0.75))
                
                Spacer()
                
                Button("Settings...") {
                    NotificationCenter.default.post(name: .dismissPopover, object: nil)
                    appState.showSettingsWindow()
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .font(.system(size: 12))
                
                Text("·").foregroundColor(.secondary)
                
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .font(.system(size: 12))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 300)
    }
}

class NoFocusRingHostingController<Content: View>: NSHostingController<Content> {
    override func viewDidLayout() {
        super.viewDidLayout()
        stripFocusRings(from: view)
    }
    
    private func stripFocusRings(from view: NSView) {
        view.focusRingType = .none
        for subview in view.subviews {
            stripFocusRings(from: subview)
        }
    }
}


class AppState: NSObject, ObservableObject {
    let audioManager = AudioManager()
    let bluetoothManager = BluetoothManager()
    let policyStore = IdleDisconnectPolicyStore()
    let idleManager = IdleManager()
    
    var statusItem: NSStatusItem!
    var popover: NSPopover!
    
    override init() {
        super.init()
        
        idleManager.audioManager = audioManager
        idleManager.bluetoothManager = bluetoothManager
        idleManager.policyStore = policyStore
        policyStore.onPolicyChanged = { [weak self] in
            self?.idleManager.reconcilePolicyChanges()
        }
        idleManager.start()
        
        // Create the status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
        }
        updateMenuBarIcon()
        observeAppearanceChanges()
        
        // Create the popover
        popover = NSPopover()
        popover.contentSize = NSSize(width: 300, height: 400)
        popover.behavior = .transient
        popover.animates = true
        let hostingController = NoFocusRingHostingController(rootView: PopoverContentView(appState: self))
        popover.contentViewController = hostingController
        
        // Wire the global hotkey
        HotKeyManager.shared.onHotKeyPressed = { [weak self] in
            self?.togglePopover(nil)
        }
        
        let savedKeyCode = UserDefaults.standard.integer(forKey: "shortcutKeyCode")
        let savedMods = UserDefaults.standard.integer(forKey: "shortcutModifiers")
        
        let initialCode = savedKeyCode == 0 && UserDefaults.standard.object(forKey: "shortcutKeyCode") == nil ? UInt16(42) : UInt16(savedKeyCode)
        let initialMods = savedMods == 0 && UserDefaults.standard.object(forKey: "shortcutModifiers") == nil ? NSEvent.ModifierFlags.command : NSEvent.ModifierFlags(rawValue: UInt(savedMods))
        
        HotKeyManager.shared.register(keyCode: initialCode, modifiers: initialMods)
        
        // Listen for dismiss notifications from keyboard events
        NotificationCenter.default.addObserver(forName: .dismissPopover, object: nil, queue: .main) { [weak self] _ in
            self?.popover.performClose(nil)
        }
    }
    
    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // Suppress the default blue focus ring on the hosting view
            if let view = popover.contentViewController?.view {
                view.focusRingType = .none
                view.window?.makeKey()
            }
        }
    }
    
    private var appearanceObserver: NSKeyValueObservation?
    
    private func observeAppearanceChanges() {
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.updateMenuBarIcon() }
        }
    }
    
    func updateMenuBarIcon() {
        guard let button = statusItem.button else { return }
        button.image = makeMenuBarIcon(dark: false)
        button.image?.isTemplate = true
    }
    
    private func makeMenuBarIcon(dark: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let cx = rect.midX
            let cy = rect.midY

            let strokeColor: NSColor = .black
            strokeColor.setStroke()
            strokeColor.setFill()

            let lineW: CGFloat = 1.8

            // Headband - semicircle arc across the top
            let bandRadius: CGFloat = 6.0
            let bandCenter = NSPoint(x: cx, y: cy - 0.5)
            let headband = NSBezierPath()
            headband.appendArc(withCenter: bandCenter,
                               radius: bandRadius,
                               startAngle: 0, endAngle: 180, clockwise: false)
            headband.lineWidth = lineW
            headband.lineCapStyle = .round
            headband.stroke()

            // Left ear cup - rounded rect hanging from left end of band
            let earW: CGFloat = 3.5
            let earH: CGFloat = 5.5
            let leftX = bandCenter.x - bandRadius
            let leftEar = NSBezierPath(roundedRect: NSRect(x: leftX - earW/2, y: bandCenter.y - earH, width: earW, height: earH),
                                        xRadius: 1.4, yRadius: 1.4)
            leftEar.lineWidth = lineW
            leftEar.stroke()

            // Right ear cup - rounded rect hanging from right end of band
            let rightX = bandCenter.x + bandRadius
            let rightEar = NSBezierPath(roundedRect: NSRect(x: rightX - earW/2, y: bandCenter.y - earH, width: earW, height: earH),
                                         xRadius: 1.4, yRadius: 1.4)
            rightEar.lineWidth = lineW
            rightEar.stroke()

            return true
        }
        image.isTemplate = true
        image.size = size
        return image
    }
    
    private var settingsWindow: NSWindow?
    
    func showSettingsWindow() {
        if let existing = settingsWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        
        let controller = NSHostingController(
            rootView: SettingsView(
                appState: self,
                idleManager: idleManager,
                bluetoothManager: bluetoothManager,
                policyStore: policyStore
            )
        )
        let window = NSWindow(contentViewController: controller)
        window.title = "audx Settings"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 440, height: 540))
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct BluetoothPolicyRowItem: Identifiable {
    let id: String
    let name: String
    let isConnected: Bool
    let isPaired: Bool
    let multipointStatus: MultipointStatus?
}

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var idleManager: IdleManager
    @ObservedObject var bluetoothManager: BluetoothManager
    @ObservedObject var policyStore: IdleDisconnectPolicyStore
    
    @AppStorage("idleTimeoutMinutes") private var idleTimeoutMinutes: Double = 15.0
    @AppStorage("showIdleWarnings") private var showIdleWarnings: Bool = true
    @AppStorage("shortcutKeyCode") private var shortcutKeyCode: Int = 42
    @AppStorage("shortcutModifiers") private var shortcutModifiers: Int = Int(NSEvent.ModifierFlags.command.rawValue)
    @AppStorage("shortcutName") private var shortcutName: String = "⌘ \\"

    private var normalizedIdleTimeout: Double {
        normalizedIdleTimeoutMinutes(idleTimeoutMinutes)
    }

    private var sliderValue: Binding<Double> {
        Binding<Double>(
            get: { normalizedIdleTimeout },
            set: { idleTimeoutMinutes = normalizedIdleTimeoutMinutes($0) }
        )
    }

    private var appVersion: String { Bundle.main.audxVersion }

    private var disconnectWarningBinding: Binding<Bool> {
        Binding(
            get: { showIdleWarnings },
            set: { idleManager.setDisconnectWarningsEnabled($0) }
        )
    }

    private var notificationStatusText: String {
        switch idleManager.notificationAuthorizationState {
        case .notDetermined:
            return "Allow notifications to show idle warnings"
        case .denied:
            return "Notifications are off in System Settings"
        case .authorized:
            return ""
        }
    }

    private var showsTestNotificationButton: Bool {
        idleManager.notificationAuthorizationState == .authorized && showIdleWarnings
    }

    private var devicePolicyItems: [BluetoothPolicyRowItem] {
        let paired = bluetoothManager.pairedAudioDevices
        let pairedAddresses = Set(paired.map(\.id))

        let pairedItems = paired.map { device in
            BluetoothPolicyRowItem(
                id: device.id,
                name: device.name,
                isConnected: device.isConnected,
                isPaired: true,
                multipointStatus: device.multipointStatus
            )
        }

        let unpairedOverrides = policyStore.savedPolicies.values
            .filter { !pairedAddresses.contains($0.address) }
            .sorted { $0.lastKnownName.localizedCaseInsensitiveCompare($1.lastKnownName) == .orderedAscending }
            .map { entry in
                BluetoothPolicyRowItem(
                    id: entry.address,
                    name: entry.lastKnownName,
                    isConnected: false,
                    isPaired: false,
                    multipointStatus: nil
                )
            }

        return pairedItems + unpairedOverrides
    }

    private func policyBinding(for item: BluetoothPolicyRowItem) -> Binding<IdleDisconnectPolicy> {
        Binding(
            get: { policyStore.policy(for: item.id) },
            set: { policyStore.setPolicy($0, for: item.id, deviceName: item.name) }
        )
    }
    
    var body: some View {
        ZStack {
            // Liquid glass background — adapts to system theme
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .ignoresSafeArea()
            
            ScrollView {
                VStack(spacing: 12) {
                    
                    // Header
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(width: 36, height: 36)
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary.opacity(0.7))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("audx (v\(appVersion))")
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundColor(.primary)
                            Text("Settings")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 4)
                    
                    // — Card 1: BT Idle Timeout —
                    SettingsCard {
                        SettingsCardHeader(
                            icon: "antenna.radiowaves.left.and.right",
                            iconColor: Color(red: 0.2, green: 0.6, blue: 1.0),
                            title: "BT Device Idle Timeout"
                        )
                        
                        Divider()
                            .padding(.horizontal, -16)
                        
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Timeout")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(idleTimeoutDisplayText(normalizedIdleTimeout))
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.primary.opacity(0.9))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule().fill(Color.primary.opacity(0.1))
                                    )
                            }
                            CustomSlider(value: sliderValue, maxValue: idleTimeoutRange.upperBound)
                                .padding(.top, 2)
                        }
                        
                        Divider()
                            .padding(.horizontal, -16)
                        
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Disconnect warning")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.primary.opacity(0.85))
                                    Text("Show a notification before disconnecting")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: disconnectWarningBinding)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .disabled(idleManager.isUpdatingNotificationPermission)
                            }

                            if idleManager.notificationAuthorizationState == .denied {
                                WarningCallout(text: notificationStatusText)

                                Button("Enable Notifications") {
                                    idleManager.openNotificationSettings()
                                }
                                .buttonStyle(GreenPillButtonStyle())
                            } else if idleManager.notificationAuthorizationState == .notDetermined {
                                Text(notificationStatusText)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }

                            if showsTestNotificationButton {
                                Button("Test Notification") {
                                    idleManager.sendTestIdleNotification()
                                }
                                .buttonStyle(DarkPillButtonStyle())
                            }
                        }

                        Divider()
                            .padding(.horizontal, -16)

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Keep multipoint devices connected")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.primary.opacity(0.85))
                                Text("Skip idle disconnect for detected multipoint devices")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $policyStore.keepMultipointConnected)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }

                    // — Card 2: Bluetooth Devices —
                    SettingsCard {
                        SettingsCardHeader(
                            icon: "headphones",
                            iconColor: Color(red: 0.25, green: 0.72, blue: 0.52),
                            title: "Bluetooth Devices"
                        )

                        Divider()
                            .padding(.horizontal, -16)

                        if devicePolicyItems.isEmpty {
                            Text("No paired Bluetooth audio devices")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(devicePolicyItems.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 {
                                        Divider()
                                    }

                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(item.name)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .foregroundColor(.primary.opacity(0.85))
                                                    .lineLimit(1)

                                                if item.isConnected {
                                                    Circle()
                                                        .fill(Color.green)
                                                        .frame(width: 6, height: 6)
                                                }
                                            }

                                            Text(item.multipointStatus?.displayName ?? "Unpaired")
                                                .font(.system(size: 11))
                                                .foregroundColor(.secondary)
                                        }

                                        Spacer()

                                        Picker("", selection: policyBinding(for: item)) {
                                            ForEach(IdleDisconnectPolicy.allCases) { policy in
                                                Text(policy.displayName).tag(policy)
                                            }
                                        }
                                        .labelsHidden()
                                        .pickerStyle(.menu)
                                        .frame(width: 136)
                                    }
                                }
                            }
                        }
                    }
                    
                    // — Card 2: Global Shortcut —
                    SettingsCard {
                        SettingsCardHeader(
                            icon: "command.square.fill",
                            iconColor: Color(red: 0.6, green: 0.4, blue: 1.0),
                            title: "Global Shortcut"
                        )
                        
                        Divider()
                            .padding(.horizontal, -16)
                        
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Open device menu")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.primary.opacity(0.85))
                                Text("Must include ⌘, ⌥, or ⌃")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            ShortcutRecorderView(
                                recordedKeyCode: Binding(
                                    get: { UInt16(shortcutKeyCode) },
                                    set: { shortcutKeyCode = Int($0) }
                                ),
                                recordedModifiers: Binding(
                                    get: { NSEvent.ModifierFlags(rawValue: UInt(shortcutModifiers)) },
                                    set: { shortcutModifiers = Int($0.rawValue) }
                                ),
                                recordedName: $shortcutName,
                                onShortcutRecorded: { keyCode, modifiers in
                                    HotKeyManager.shared.register(keyCode: keyCode, modifiers: modifiers)
                                }
                            )
                        }
                    }
                    
                    Spacer(minLength: 16)
                }
            }
        }
        .frame(width: 440, height: 540)
        .onAppear {
            idleManager.refreshNotificationAuthorizationStatus()
            bluetoothManager.refreshDevices()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            idleManager.refreshNotificationAuthorizationStatus()
            bluetoothManager.refreshDevices()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            idleManager.refreshNotificationAuthorizationStatus()
            bluetoothManager.refreshDevices()
        }
    }
}

// — Reusable card container —
struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                )
        )
        .padding(.horizontal, 16)
    }
}

// — Card header with icon badge —
struct SettingsCardHeader: View {
    let icon: String
    let iconColor: Color
    let title: String
    
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(iconColor.opacity(0.18))
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(iconColor)
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.primary.opacity(0.85))
            Spacer()
        }
    }
}

// — Dark pill button style —
struct DarkPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.primary.opacity(configuration.isPressed ? 0.5 : 0.9))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.06 : 0.12))
            )
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct GreenPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white.opacity(configuration.isPressed ? 0.9 : 1.0))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(
                        Color(
                            red: configuration.isPressed ? 0.16 : 0.20,
                            green: configuration.isPressed ? 0.63 : 0.72,
                            blue: configuration.isPressed ? 0.30 : 0.38
                        )
                    )
            )
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct WarningCallout: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(red: 0.86, green: 0.56, blue: 0.15))
                .padding(.top, 1)

            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.primary.opacity(colorScheme == .dark ? 0.92 : 0.82))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.95, green: 0.66, blue: 0.18).opacity(colorScheme == .dark ? 0.20 : 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color(red: 0.88, green: 0.62, blue: 0.18).opacity(colorScheme == .dark ? 0.45 : 0.32), lineWidth: 0.8)
                )
        )
    }
}

struct ShortcutRecorderView: View {
    @Binding var recordedKeyCode: UInt16
    @Binding var recordedModifiers: NSEvent.ModifierFlags
    @Binding var recordedName: String
    let onShortcutRecorded: (UInt16, NSEvent.ModifierFlags) -> Void
    
    @State private var isRecording = false
    @State private var localMonitor: Any?
    
    var body: some View {
        Button(action: {
            isRecording.toggle()
            if isRecording { startRecording() }
            else { stopRecording() }
        }) {
            Text(isRecording ? "Type Shortcut..." : recordedName)
                .frame(width: 150)
        }
        .onDisappear { stopRecording() }
    }
    
    private func startRecording() {
        // Temporarily disable global hotkey so it doesn't fire during recording
        HotKeyManager.shared.unregister()
        
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if mods.contains(.command) || mods.contains(.option) || mods.contains(.control) {
                recordedKeyCode = event.keyCode
                recordedModifiers = mods
                
                var name = ""
                if mods.contains(.control) { name += "⌃ " }
                if mods.contains(.option) { name += "⌥ " }
                if mods.contains(.shift) { name += "⇧ " }
                if mods.contains(.command) { name += "⌘ " }
                
                if let chars = event.charactersIgnoringModifiers {
                    name += chars.uppercased()
                } else {
                    name += "?"
                }
                
                recordedName = name
                onShortcutRecorded(event.keyCode, mods)
                isRecording = false
                stopRecording()
                return nil
            }
            return event
        }
    }
    
    private func stopRecording() {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }

        // Restore the current configured shortcut when recording is cancelled.
        onShortcutRecorded(recordedKeyCode, recordedModifiers)
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    let maxValue: Double
    
    var body: some View {
        GeometryReader { geometry in
            let trackHeight: CGFloat = 5
            let thumbWidth: CGFloat = 18
            let thumbHeight: CGFloat = 14
            
            let width = geometry.size.width
            let padding = thumbWidth / 2
            let trackWidth = width - thumbWidth
            let clampedValue = min(max(round(value), 0), maxValue)
            let percent = maxValue > 0 ? CGFloat(clampedValue / maxValue) : 0
            
            let thumbOffset = percent * trackWidth
            
            ZStack(alignment: .leading) {
                // Background Track
                Capsule()
                    .fill(Color.gray.opacity(0.3))
                    .frame(height: trackHeight)
                
                // Active Track
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: thumbOffset + padding, height: trackHeight)
                
                // Thumb
                Capsule()
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.3), radius: 1.5, x: 0, y: 1)
                    .frame(width: thumbWidth, height: thumbHeight)
                    .offset(x: thumbOffset)
            }
            .frame(height: thumbHeight)
            .position(x: width / 2, y: geometry.size.height / 2)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let tapX = gesture.location.x - padding
                        let newPercent = max(0, min(1, tapX / trackWidth))
                        let newValue = round(Double(newPercent) * maxValue)
                        if value != newValue {
                            value = newValue
                        }
                    }
            )
        }
        .frame(height: 24)
    }
}
