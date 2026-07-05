import AppKit
import Foundation
import SwiftUI

enum WorkMode: String, CaseIterable, Identifiable {
    case basic
    case lid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .basic: return "开盖防睡眠"
        case .lid: return "合盖继续工作"
        }
    }

    var icon: String {
        switch self {
        case .basic: return "sun.max"
        case .lid: return "laptopcomputer"
        }
    }

    var detail: String {
        switch self {
        case .basic: return "不改系统设置，适合临时跑任务。"
        case .lid: return "会请求管理员授权，停止时恢复。"
        }
    }
}

struct RunState {
    var isRunning = false
    var pid: Int32?
    var mode: WorkMode?
    var disablesleepEnabled = false
    var systemAssertionActive = false
    var clamshellClosed = false
}

@MainActor
final class PowerController: ObservableObject {
    @Published var selectedMode: WorkMode = .basic
    @Published var state = RunState()
    @Published var isBusy = false
    @Published var message = "准备就绪"

    private var supportDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/合盖继续工作工具", isDirectory: true)
    }

    private var pidURL: URL { supportDir.appendingPathComponent("caffeinate.pid") }
    private var modeURL: URL { supportDir.appendingPathComponent("mode.txt") }
    private var sleepURL: URL { supportDir.appendingPathComponent("sleep_before.txt") }
    private var lidTimer: Timer?
    private var lastClamshellClosed: Bool?
    private var displaySleepIssuedForCurrentClosure = false

    init() {
        refresh()
        startLidMonitor()
    }

    func refresh(updateMessage: Bool = true) {
        ensureSupportDir()
        let savedPID = readPID()
        let running = savedPID.map { isProcessAlive($0) } ?? false
        let savedMode = readMode()
        state = RunState(
            isRunning: running,
            pid: running ? savedPID : nil,
            mode: running ? savedMode : nil,
            disablesleepEnabled: currentDisablesleep(),
            systemAssertionActive: systemAssertionActive(),
            clamshellClosed: currentClamshellClosed()
        )
        if !running {
            try? FileManager.default.removeItem(at: pidURL)
        }
        if updateMessage {
            message = running ? "正在运行" : "准备就绪"
        }
    }

    func start() {
        guard !isBusy else { return }
        isBusy = true
        message = "正在启动..."
        defer { isBusy = false }

        if state.isRunning {
            message = "已经在运行"
            refresh(updateMessage: false)
            return
        }

        if selectedMode == .lid {
            do {
                try setLidModePower(true)
                if !currentDisablesleep() || !currentSystemSleepDisabled() {
                    throw NSError(
                        domain: "KeepAwake",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "系统没有确认合盖睡眠关闭和系统睡眠关闭，合盖模式未生效。"]
                    )
                }
            } catch {
                message = "未开启合盖模式：\(error.localizedDescription)"
                refresh(updateMessage: false)
                return
            }
        }

        do {
            let pid = try launchBackgroundProcess(for: selectedMode)
            Thread.sleep(forTimeInterval: 0.2)
            guard isProcessAlive(pid) else {
                throw NSError(
                    domain: "KeepAwake",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "后台防睡眠进程没有保持运行。"]
                )
            }
            try write("\(pid)", to: pidURL)
            try write(selectedMode.rawValue, to: modeURL)
            refresh(updateMessage: false)
            if selectedMode == .lid && !state.disablesleepEnabled {
                throw NSError(
                    domain: "KeepAwake",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "启动后复查失败，系统仍未确认合盖睡眠关闭。"]
                )
            }
            message = selectedMode == .lid ? "已确认：合盖继续工作已启动" : "已确认：开盖防睡眠已启动"
            handleLidStateTick()
        } catch {
            try? FileManager.default.removeItem(at: pidURL)
            try? FileManager.default.removeItem(at: modeURL)
            if selectedMode == .lid && currentDisablesleep() {
                message = "后台标记失败，但合盖防睡眠已开启。请点“停止并恢复”。"
            } else {
                message = "启动失败：\(error.localizedDescription)"
            }
            refresh(updateMessage: false)
        }
    }

    func stop() {
        guard !isBusy else { return }
        isBusy = true
        message = "正在停止..."
        let modeBeforeStop = state.mode ?? readMode()
        defer { isBusy = false }

        if let pid = readPID(), isProcessAlive(pid) {
            _ = run("/bin/kill", ["\(pid)"])
        }

        try? FileManager.default.removeItem(at: pidURL)

        if modeBeforeStop == .lid || currentDisablesleep() {
            do {
                try setLidModePower(false)
                try? FileManager.default.removeItem(at: modeURL)
                refresh(updateMessage: false)
                message = "已停止并恢复睡眠"
            } catch {
                message = "已停止进程，但恢复睡眠失败：\(error.localizedDescription)"
                refresh(updateMessage: false)
                return
            }
        } else {
            try? FileManager.default.removeItem(at: modeURL)
            refresh(updateMessage: false)
            message = "已停止"
        }
    }

    private func launchBackgroundProcess(for mode: WorkMode) throws -> Int32 {
        let command: String
        switch mode {
        case .basic:
            command = "/usr/bin/nohup /usr/bin/caffeinate -dimsu >/dev/null 2>&1 & echo $!"
        case .lid:
            command = "/usr/bin/nohup /bin/sleep 2147483647 >/dev/null 2>&1 & echo $!"
        }
        let result = run("/bin/zsh", ["-c", command])
        if result.code != 0 {
            throw NSError(
                domain: "KeepAwake",
                code: Int(result.code),
                userInfo: [NSLocalizedDescriptionKey: result.output.trimmingCharacters(in: .whitespacesAndNewlines)]
            )
        }
        guard let pid = Int32(result.output.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw NSError(
                domain: "KeepAwake",
                code: 5,
                userInfo: [NSLocalizedDescriptionKey: "没有拿到后台进程 PID。"]
            )
        }
        return pid
    }

    private func setLidModePower(_ enabled: Bool) throws {
        let script: String
        if enabled {
            saveOriginalSleepSettingIfNeeded()
            script = "do shell script \"/usr/bin/pmset -a disablesleep 1 sleep 0\" with administrator privileges"
        } else {
            let savedSleep = readSavedSleepSetting() ?? 1
            script = "do shell script \"/usr/bin/pmset -a sleep \(savedSleep) disablesleep 0\" with administrator privileges"
        }
        let result = run("/usr/bin/osascript", ["-e", script])
        if result.code != 0 {
            throw NSError(
                domain: "KeepAwake",
                code: Int(result.code),
                userInfo: [NSLocalizedDescriptionKey: result.output.trimmingCharacters(in: .whitespacesAndNewlines)]
            )
        }
        if !enabled {
            try? FileManager.default.removeItem(at: sleepURL)
        }
    }

    private func currentDisablesleep() -> Bool {
        let outputs = [
            run("/usr/bin/pmset", ["-g"]).output,
            run("/usr/bin/pmset", ["-g", "custom"]).output
        ]
        return outputs.contains { output in
            output.split(separator: "\n").contains { line in
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                return (parts.first == "disablesleep" || parts.first == "SleepDisabled") && parts.last == "1"
            }
        }
    }

    private func systemAssertionActive() -> Bool {
        let output = run("/usr/bin/pmset", ["-g", "assertions"]).output
        return output.contains("caffeinate") || output.contains("PreventUserIdleSystemSleep")
    }

    private func currentSystemSleepDisabled() -> Bool {
        currentSystemSleepMinutes() == 0
    }

    private func currentSystemSleepMinutes() -> Int? {
        let output = run("/usr/bin/pmset", ["-g"]).output
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.first == "sleep", parts.count >= 2 {
                return Int(parts[1])
            }
        }
        return nil
    }

    private func saveOriginalSleepSettingIfNeeded() {
        guard FileManager.default.fileExists(atPath: sleepURL.path) == false else { return }
        guard let minutes = currentSystemSleepMinutes() else { return }
        try? write("\(minutes)", to: sleepURL)
    }

    private func readSavedSleepSetting() -> Int? {
        guard let text = try? String(contentsOf: sleepURL, encoding: .utf8) else { return nil }
        return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func startLidMonitor() {
        lidTimer?.invalidate()
        lidTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleLidStateTick()
            }
        }
    }

    private func handleLidStateTick() {
        let closed = currentClamshellClosed()
        let mode = state.mode ?? readMode()
        let shouldManageDisplay = state.isRunning && mode == .lid

        if shouldManageDisplay && closed && displaySleepIssuedForCurrentClosure == false {
            displaySleepIssuedForCurrentClosure = true
            _ = run("/usr/bin/pmset", ["displaysleepnow"])
            message = "检测到合盖，已关闭显示器"
        }

        if lastClamshellClosed == true && closed == false {
            displaySleepIssuedForCurrentClosure = false
            if shouldManageDisplay {
                message = "已开盖，显示器由系统恢复"
            }
        }

        lastClamshellClosed = closed
        if state.clamshellClosed != closed {
            refresh(updateMessage: false)
        }
    }

    private func currentClamshellClosed() -> Bool {
        let output = run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "4"]).output
        return output.split(separator: "\n").contains { line in
            line.contains("\"AppleClamshellState\" = Yes")
        }
    }

    private func isProcessAlive(_ pid: Int32) -> Bool {
        run("/bin/kill", ["-0", "\(pid)"]).code == 0
    }

    private func run(_ path: String, _ args: [String]) -> (code: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (1, error.localizedDescription)
        }
    }

    private func ensureSupportDir() {
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
    }

    private func readPID() -> Int32? {
        guard let text = try? String(contentsOf: pidURL, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func readMode() -> WorkMode? {
        guard let text = try? String(contentsOf: modeURL, encoding: .utf8) else { return nil }
        return WorkMode(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func write(_ text: String, to url: URL) throws {
        ensureSupportDir()
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

struct ContentView: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        VStack(spacing: 20) {
            HeaderBar()
            HeroStatus()
            ModeControl()
            MainControl()
            StatusStrip()
            FooterNote()
        }
        .padding(26)
        .frame(width: 500)
        .background(AppTheme.background)
        .task {
            controller.refresh()
        }
    }
}

enum AppTheme {
    static let background = Color(red: 0.95, green: 0.95, blue: 0.94)
    static let ink = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let muted = Color(red: 0.43, green: 0.43, blue: 0.45)
    static let panel = Color.white.opacity(0.86)
    static let line = Color.black.opacity(0.08)
    static let green = Color(red: 0.07, green: 0.48, blue: 0.30)
    static let blue = Color(red: 0.08, green: 0.28, blue: 0.72)
    static let amber = Color(red: 0.72, green: 0.43, blue: 0.08)
    static let red = Color(red: 0.74, green: 0.18, blue: 0.14)
}

struct HeaderBar: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        HStack(spacing: 12) {
            AppIconMark()

            VStack(alignment: .leading, spacing: 4) {
                Text("合盖继续工作")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(AppTheme.ink)
                Text(headerSubtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.muted)
            }

            Spacer()

            Button {
                controller.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(IconButtonStyle())
            .help("刷新状态")
        }
    }

    private var headerSubtitle: String {
        if controller.state.isRunning {
            return controller.state.mode == .lid ? "合盖运行中" : "开盖防睡眠中"
        }
        if controller.state.disablesleepEnabled {
            return "合盖睡眠已关闭"
        }
        return "准备就绪"
    }
}

struct AppIconMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.black, Color(red: 0.16, green: 0.18, blue: 0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "power.circle.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 48, height: 48)
        .shadow(color: .black.opacity(0.14), radius: 12, x: 0, y: 6)
    }
}

struct HeroStatus: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(0.12))
                    .frame(width: 92, height: 92)
                Circle()
                    .stroke(statusColor.opacity(0.22), lineWidth: 1)
                    .frame(width: 92, height: 92)
                Image(systemName: statusIcon)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(spacing: 7) {
                Text(title)
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(AppTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(AppTheme.muted)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .glassPanel()
    }

    private var title: String {
        if controller.state.isRunning {
            return controller.state.mode == .lid ? "合盖可运行" : "保持唤醒"
        }
        if controller.state.disablesleepEnabled {
            return "待恢复"
        }
        return "未启动"
    }

    private var subtitle: String {
        if controller.state.isRunning {
            return controller.state.mode == .lid ? "系统不睡眠，显示器可熄灭" : "电脑保持运行，显示器保持可用"
        }
        if controller.state.disablesleepEnabled {
            return "合盖睡眠仍关闭，可继续开始或恢复"
        }
        return controller.message
    }

    private var statusIcon: String {
        if controller.state.isRunning {
            return controller.state.mode == .lid ? "laptopcomputer.and.arrow.down" : "bolt.fill"
        }
        return controller.state.disablesleepEnabled ? "exclamationmark.circle.fill" : "power"
    }

    private var statusColor: Color {
        if controller.state.isRunning {
            return controller.state.mode == .lid ? AppTheme.blue : AppTheme.green
        }
        return controller.state.disablesleepEnabled ? AppTheme.amber : AppTheme.muted
    }
}

struct ModeControl: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        VStack(spacing: 12) {
            Picker("", selection: $controller.selectedMode) {
                ForEach(WorkMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.icon).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(controller.state.isRunning || controller.isBusy)

            HStack(spacing: 8) {
                Image(systemName: controller.selectedMode.icon)
                    .font(.system(size: 13, weight: .semibold))
                Text(controller.selectedMode.detail)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(AppTheme.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
        .glassPanel()
    }
}

struct MainControl: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        VStack(spacing: 10) {
            if controller.state.isRunning {
                Button {
                    controller.stop()
                } label: {
                    Label("停止并恢复", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(PrimaryButtonStyle(color: AppTheme.red))
                .disabled(controller.isBusy)
                .help("停止后台任务并恢复睡眠设置")
            } else {
                Button {
                    controller.start()
                } label: {
                    Label("开始", systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(PrimaryButtonStyle(color: AppTheme.ink))
                .disabled(controller.isBusy)
                .help("启动防睡眠")

                if controller.state.disablesleepEnabled {
                    Button {
                        controller.stop()
                    } label: {
                        Label("只恢复合盖睡眠", systemImage: "lock.open")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(controller.isBusy)
                    .help("关闭 SleepDisabled，恢复合盖后自动睡眠")
                }
            }

            Text(controller.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

struct StatusStrip: View {
    @EnvironmentObject private var controller: PowerController

    var body: some View {
        HStack(spacing: 8) {
            StatusPill(
                title: "防睡眠",
                value: controller.state.isRunning ? "开启" : "关闭",
                icon: "moon.zzz",
                isActive: controller.state.isRunning
            )
            StatusPill(
                title: "合盖",
                value: controller.state.disablesleepEnabled ? "可运行" : "默认",
                icon: "laptopcomputer",
                isActive: controller.state.disablesleepEnabled
            )
            StatusPill(
                title: "屏幕",
                value: displayValue,
                icon: "display",
                isActive: controller.state.isRunning && controller.state.mode == .lid
            )
        }
    }

    private var displayValue: String {
        guard controller.state.isRunning && controller.state.mode == .lid else { return "默认" }
        return controller.state.clamshellClosed ? "已熄灭" : "自动"
    }
}

struct StatusPill: View {
    let title: String
    let value: String
    let icon: String
    let isActive: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: isActive ? "checkmark.circle.fill" : icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isActive ? AppTheme.green : AppTheme.muted)
                .frame(height: 20)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppTheme.muted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .glassPanel()
    }
}

struct FooterNote: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "thermometer.medium")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.amber)
            Text("合盖运行时保持通风；完成后恢复睡眠。")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

extension View {
    func glassPanel() -> some View {
        self
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(AppTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.line, lineWidth: 1)
            )
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .background(configuration.isPressed ? color.opacity(0.82) : color)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(red: 0.10, green: 0.12, blue: 0.14))
            .background(configuration.isPressed ? Color.black.opacity(0.08) : Color.black.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(AppTheme.ink)
            .background(configuration.isPressed ? Color.black.opacity(0.08) : Color.white.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.line, lineWidth: 1)
            )
    }
}

@main
struct KeepAwakeApp: App {
    @StateObject private var controller = PowerController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .fixedSize()
                .onAppear {
                    NSWindow.allowsAutomaticWindowTabbing = false
                }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
