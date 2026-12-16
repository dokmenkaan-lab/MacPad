import SwiftUI
import UIKit

struct VMConsoleView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let vm: ManagedVM

    @State private var showLogsSheet = false
    @State private var showStopConfirm = false
    @State private var showQuickKeys = true

    private var engine: QEMUEngine {
        appState.qemuEngine
    }

    private var jit: JITCoordinator {
        appState.jitCoordinator
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    if let cgImage = engine.rfbClient.framebufferImage {
                        framebufferCanvas(cgImage: cgImage)
                    } else {
                        preBootOrStartingView
                    }

                    if showQuickKeys && engine.state == .running {
                        quickKeysBar
                    }
                }

                KeyboardCaptureView { down, keysym, qcode in
                    engine.rfbClient.sendKey(down: down, keysym: keysym, qcode: qcode)
                }
                .frame(width: 0, height: 0)
            }
            .navigationTitle(vm.configuration.vmName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        if engine.state.isActiveSession {
                            showStopConfirm = true
                        } else {
                            dismiss()
                        }
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    statusPill

                    Button {
                        showQuickKeys.toggle()
                    } label: {
                        Image(systemName: "keyboard")
                    }
                    .help("Toggle Quick-Keys Bar")

                    if engine.state == .running || engine.state == .paused {
                        Button {
                            Task { await engine.togglePause() }
                        } label: {
                            Image(systemName: engine.state == .paused ? "play.fill" : "pause.fill")
                        }
                    }

                    Menu {
                        Button {
                            Task { await engine.sendPowerdown() }
                        } label: {
                            Label("ACPI Power Down", systemImage: "power")
                        }
                        .disabled(!engine.state.isActiveSession)

                        Button {
                            Task { await engine.sendReset() }
                        } label: {
                            Label("Reset VM", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(!engine.state.isActiveSession)

                        Button(role: .destructive) {
                            Task { await engine.forceQuit() }
                        } label: {
                            Label("Force Stop QEMU", systemImage: "xmark.octagon")
                        }
                        .disabled(!engine.state.isActiveSession)

                        Divider()

                        Button {
                            showLogsSheet = true
                        } label: {
                            Label("QEMU Console Logs", systemImage: "terminal")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .alert("Stop Running VM?", isPresented: $showStopConfirm) {
                Button("Force Stop & Close", role: .destructive) {
                    Task {
                        await engine.forceQuit()
                        dismiss()
                    }
                }
                Button("Keep Running in Background", role: .cancel) {
                    dismiss()
                }
            } message: {
                Text("\(vm.configuration.vmName) is currently active in MacPad's embedded QEMU runtime.")
            }
            .sheet(isPresented: $showLogsSheet) {
                ConsoleLogSheet(logs: engine.consoleLogs, args: engine.lastLaunchArguments)
            }
            .task {
                if !engine.state.isActiveSession {
                    jit.refreshDiagnostics()
                    if jit.isCSDebugged {
                        await startVM()
                    }
                }
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor)
                .frame(width: 7, height: 7)
            Text(engine.state.label)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.12), in: Capsule())
    }

    private var statusColor: Color {
        switch engine.state {
        case .running: return .green
        case .starting, .paused, .stopping: return .orange
        case .failed: return .red
        case .idle, .stopped: return .secondary
        }
    }

    private var preBootOrStartingView: some View {
        VStack(spacing: 16) {
            Spacer()

            if case .starting = engine.state {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.25)
                Text("Booting OpenCore & macOS...")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Waiting for embedded MacPadQEMU display framebuffer...")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            } else if case .failed(let reason) = engine.state {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.orange)
                Text("Unable to Boot macOS")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)

                HStack(spacing: 12) {
                    if !jit.isCSDebugged {
                        Button {
                            Task {
                                await jit.enableJITForMacPad()
                                if jit.isCSDebugged {
                                    await startVM()
                                }
                            }
                        } label: {
                            Label("Enable Built-in JIT & Retry", systemImage: "bolt.shield.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button {
                            Task { await startVM() }
                        } label: {
                            Label("Retry Boot", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button("View Logs") {
                        showLogsSheet = true
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
            } else if !jit.isCSDebugged {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                Text("JIT Required Before Booting")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Text("Enable JIT (CS_DEBUGGED) for MacPad so the embedded QEMU TCG x86_64 engine can allocate executable translation pages.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)

                HStack(spacing: 12) {
                    Button {
                        Task {
                            await jit.enableJITForMacPad()
                            if jit.isCSDebugged {
                                await startVM()
                            }
                        }
                    } label: {
                        Label("Enable Built-in JIT & Boot macOS", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(jit.isBusy)

                    Button("Open JIT Settings") {
                        dismiss()
                        appState.selectedTab = .jit
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
            } else {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 40))
                    .foregroundStyle(.white.opacity(0.8))
                Text(vm.configuration.vmName)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                Button {
                    Task { await startVM() }
                } label: {
                    Label("Boot macOS in MacPad", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }

            Spacer()
        }
        .padding(24)
    }

    private func framebufferCanvas(cgImage: CGImage) -> some View {
        GeometryReader { geo in
            let fbSize = CGSize(width: cgImage.width, height: cgImage.height)
            let fitted = aspectFitRect(contentSize: fbSize, containerSize: geo.size)

            Image(decorative: cgImage, scale: 1.0)
                .resizable()
                .interpolation(.high)
                .frame(width: fitted.width, height: fitted.height)
                .position(x: fitted.midX, y: fitted.midY)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let pt = mapPoint(value.location, in: fitted, fbSize: fbSize)
                            engine.rfbClient.sendPointerEvent(x: pt.x, y: pt.y, buttonMask: 1)
                        }
                        .onEnded { value in
                            let pt = mapPoint(value.location, in: fitted, fbSize: fbSize)
                            engine.rfbClient.sendPointerEvent(x: pt.x, y: pt.y, buttonMask: 0)
                        }
                )
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.45)
                        .onEnded { _ in
                            let center = CGPoint(x: fitted.midX, y: fitted.midY)
                            let pt = mapPoint(center, in: fitted, fbSize: fbSize)
                            engine.rfbClient.sendPointerEvent(x: pt.x, y: pt.y, buttonMask: 4)
                            Task {
                                try? await Task.sleep(nanoseconds: 50_000_000)
                                engine.rfbClient.sendPointerEvent(x: pt.x, y: pt.y, buttonMask: 0)
                            }
                        }
                )
        }
    }

    private var quickKeysBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                quickKeyButton("Esc", keysym: 0xFF1B, qcode: 0x01)
                quickKeyButton("Tab", keysym: 0xFF09, qcode: 0x0F)
                quickKeyButton("Return", keysym: 0xFF0D, qcode: 0x1C)
                quickKeyButton("Space", keysym: 0x0020, qcode: 0x39)
                quickKeyButton("Delete", keysym: 0xFF08, qcode: 0x0E)
                Divider().frame(height: 18)
                quickKeyButton("↑", keysym: 0xFF52, qcode: 0xC8)
                quickKeyButton("↓", keysym: 0xFF54, qcode: 0xD0)
                quickKeyButton("←", keysym: 0xFF51, qcode: 0xCB)
                quickKeyButton("→", keysym: 0xFF53, qcode: 0xCD)
                Divider().frame(height: 18)
                quickKeyButton("1", keysym: 0x0031, qcode: 0x02)
                quickKeyButton("2", keysym: 0x0032, qcode: 0x03)
                quickKeyButton("3", keysym: 0x0033, qcode: 0x04)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .background(Color(white: 0.12))
    }

    private func quickKeyButton(_ title: String, keysym: UInt32, qcode: UInt32) -> some View {
        Button {
            engine.rfbClient.tapKey(keysym: keysym, qcode: qcode)
        } label: {
            Text(title)
                .font(.caption.monospaced().weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    private func startVM() async {
        let vmDir = appState.vmStore.bundleURL(for: vm)
        await engine.start(vm: vm, vmDirectory: vmDir, jitCoordinator: jit)
    }

    private func aspectFitRect(contentSize: CGSize, containerSize: CGSize) -> CGRect {
        guard contentSize.width > 0, contentSize.height > 0,
              containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / contentSize.width, containerSize.height / contentSize.height)
        let w = contentSize.width * scale
        let h = contentSize.height * scale
        let x = (containerSize.width - w) * 0.5
        let y = (containerSize.height - h) * 0.5
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func mapPoint(_ point: CGPoint, in rect: CGRect, fbSize: CGSize) -> (x: Int, y: Int) {
        let nx = max(0, min(1, (point.x - rect.minX) / max(1, rect.width)))
        let ny = max(0, min(1, (point.y - rect.minY) / max(1, rect.height)))
        return (Int(nx * fbSize.width), Int(ny * fbSize.height))
    }
}

private struct ConsoleLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    let logs: [String]
    let args: [String]

    var body: some View {
        NavigationStack {
            List {
                if !args.isEmpty {
                    Section("Launch Arguments") {
                        Text(args.joined(separator: " "))
                            .font(.caption2.monospaced())
                            .textSelection(.enabled)
                    }
                }
                Section("QEMU Output") {
                    if logs.isEmpty {
                        Text("No console output recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("QEMU Console Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct KeyboardCaptureView: UIViewRepresentable {
    let onKey: (Bool, UInt32, UInt32?) -> Void

    func makeUIView(context: Context) -> KeyResponderView {
        let view = KeyResponderView()
        view.onKey = onKey
        DispatchQueue.main.async {
            view.becomeFirstResponder()
        }
        return view
    }

    func updateUIView(_ uiView: KeyResponderView, context: Context) {
        uiView.onKey = onKey
    }

    final class KeyResponderView: UIView {
        var onKey: ((Bool, UInt32, UInt32?) -> Void)?

        override var canBecomeFirstResponder: Bool { true }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for press in presses {
                if let key = press.key, let mapped = mapKey(key) {
                    onKey?(true, mapped.keysym, mapped.qcode)
                    handled = true
                }
            }
            if !handled {
                super.pressesBegan(presses, with: event)
            }
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for press in presses {
                if let key = press.key, let mapped = mapKey(key) {
                    onKey?(false, mapped.keysym, mapped.qcode)
                    handled = true
                }
            }
            if !handled {
                super.pressesEnded(presses, with: event)
            }
        }

        private func mapKey(_ key: UIKey) -> (keysym: UInt32, qcode: UInt32?)? {
            switch key.keyCode {
            case .keyboardReturnOrEnter: return (0xFF0D, 0x1C)
            case .keyboardEscape: return (0xFF1B, 0x01)
            case .keyboardDeleteOrBackspace: return (0xFF08, 0x0E)
            case .keyboardTab: return (0xFF09, 0x0F)
            case .keyboardSpacebar: return (0x0020, 0x39)
            case .keyboardUpArrow: return (0xFF52, 0xC8)
            case .keyboardDownArrow: return (0xFF54, 0xD0)
            case .keyboardLeftArrow: return (0xFF51, 0xCB)
            case .keyboardRightArrow: return (0xFF53, 0xCD)
            case .keyboardLeftShift, .keyboardRightShift: return (0xFFE1, 0x2A)
            case .keyboardLeftControl, .keyboardRightControl: return (0xFFE3, 0x1D)
            case .keyboardLeftAlt, .keyboardRightAlt: return (0xFFE9, 0x38)
            case .keyboardLeftGUI, .keyboardRightGUI: return (0xFFEB, 0xDB)
            default:
                if let scalar = key.characters.unicodeScalars.first {
                    return (UInt32(scalar.value), nil)
                }
                return nil
            }
        }
    }
}
