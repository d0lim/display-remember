import AppKit
import Combine
import Foundation
import DisplayRememberCore
import DisplayRememberAppSupport

private struct AppMessage {
    let key: String
    let arguments: [CVarArg]
    init(_ key: String, _ arguments: CVarArg...) {
        self.key = key
        self.arguments = arguments
    }
}

/// A user action's result stays until something newer concerns the user. System state is replaced freely.
private enum ReportSource { case userAction, system }

private final class RestoreEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    func invalidate() { lock.lock(); value &+= 1; lock.unlock() }
    func current() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    func isCurrent(_ candidate: UInt64) -> Bool { current() == candidate }
}

@MainActor
final class AppModel: ObservableObject {
    let preferences: AppPreferences
    let loginItem: LoginItemController
    @Published var displays: [DisplaySnapshot] = []
    @Published var selectedID: UInt32?
    @Published var profiles: [URL] = []
    @Published var selectedProfile: URL? {
        didSet {
            restoreEpoch.invalidate()
            previous = nil
            if selectedProfile != nil {
                mayPreselectProfile = false
                if message.key == Self.lostProfileKey { reportState(Self.connectedMessage(displays.count)) }
            }
            preferences.selectedProfileName = selectedProfile?.lastPathComponent
            if selectedProfile == nil { autoRestore = false }
        }
    }
    @Published private var message = AppMessage("Checking displays…")
    @Published var detail = ""
    @Published var busy = false
    @Published var autoRestore = false {
        didSet {
            restoreEpoch.invalidate()
            previous = nil
            preferences.autoRestore = autoRestore
            scheduleTimer()
        }
    }
    @Published private var errorKey: String?
    var localizer: AppLocalizer { AppLocalizer(language: preferences.language) }
    var locale: Locale { localizer.locale }
    var status: String { localizer.format(message.key, arguments: message.arguments) }
    var error: String? {
        get { errorKey.map { localizer.text($0) } }
        set { errorKey = newValue }
    }
    private let worker = DispatchQueue(label: "app.display-remember.operations")
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var previous: [DisplaySnapshot]?
    private var lastRestore = Date.distantPast
    private let restoreEpoch = RestoreEpoch()
    private var messageSource = ReportSource.system
    private var detailSource = ReportSource.system
    private var pendingRefreshRetries: Int?
    private var refreshRetry: DispatchWorkItem?
    private var mayPreselectProfile = true
    nonisolated static let refreshRetries = 5
    private let makeService: () throws -> DisplayService
    private let refreshRetryDelay: TimeInterval
    private let shouldLoadSavedProfiles: Bool
    private let interactive: Bool
    private let profileDirectoryOverride: URL?
    private var subscriptions = Set<AnyCancellable>()

    var profileDirectory: URL {
        profileDirectoryOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("display-remember/Profiles", isDirectory: true)
    }

    init(initialDisplays: [DisplaySnapshot]? = nil, interactive: Bool = true, loadSavedProfiles: Bool = true,
         preferences: AppPreferences? = nil, loginItem: LoginItemController? = nil, profileDirectory: URL? = nil,
         refreshRetryDelay: TimeInterval = 1,
         makeService: @escaping () throws -> DisplayService = { try DisplayService() }) {
        self.preferences = preferences ?? AppPreferences(defaults: interactive ? .standard : nil)
        self.loginItem = loginItem ?? LoginItemController(allowIntegration: interactive)
        self.interactive = interactive
        profileDirectoryOverride = profileDirectory
        self.refreshRetryDelay = refreshRetryDelay
        self.makeService = makeService
        shouldLoadSavedProfiles = loadSavedProfiles
        autoRestore = self.preferences.autoRestore
        reloadProfiles()
        if let initialDisplays {
            displays = initialDisplays
            selectedID = initialDisplays.first?.id
            message = Self.connectedMessage(initialDisplays.count)
        }
        self.preferences.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &subscriptions)
        self.preferences.$pollingInterval.dropFirst().removeDuplicates().sink { [weak self] interval in
            self?.restoreEpoch.invalidate()
            self?.previous = nil
            self?.scheduleTimer(interval: interval)
        }.store(in: &subscriptions)
        self.preferences.$switchLayouts.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.restoreEpoch.invalidate()
            self?.previous = nil
        }.store(in: &subscriptions)
        guard interactive else { return }
        // Reported as a follow-up so that a notice about a missing profile survives it.
        refreshAutomatically(followsOperation: true)
        scheduleTimer()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshAutomatically() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshAutomatically() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.loginItem.refresh(); self?.refreshAutomatically() }
            })
    }

    deinit {
        restoreEpoch.invalidate()
        timer?.invalidate()
        refreshRetry?.cancel()
        for observer in observers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setStatus(_ key: String) {
        message = AppMessage(key)
        messageSource = .userAction
    }

    private func report(_ message: AppMessage, detail: String, from source: ReportSource) {
        self.message = message
        self.detail = detail
        messageSource = source
        detailSource = source
    }

    /// Keeps the details of the user's last action unless there are new ones to show.
    private func reportState(_ message: AppMessage, detail: String = "") {
        self.message = message
        messageSource = .system
        guard !detail.isEmpty || detailSource == .system else { return }
        self.detail = detail
        detailSource = .system
    }

    private static let lostProfileKey = "The saved layout is no longer available. Choose a layout to enable auto-restore."
    private static let failureKey = "Could not complete the operation. See operation details."

    private static func connectedMessage(_ count: Int) -> AppMessage {
        AppMessage(count == 1 ? "%d display connected" : "%d displays connected", count)
    }

    private func scheduleTimer(interval: Double? = nil) {
        timer?.invalidate()
        timer = nil
        guard interactive, autoRestore else { return }
        let requested = interval ?? preferences.pollingInterval
        let safeInterval = AppPreferences.pollingIntervals.contains(requested) ? requested : 5
        timer = Timer.scheduledTimer(withTimeInterval: safeInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkAutomatically() }
        }
        timer?.tolerance = min(1, safeInterval * 0.1)
    }

    func reloadProfiles() {
        guard shouldLoadSavedProfiles else { return }
        // Listing by URL fails when the folder is a symlink and changes the URLs when a parent is one.
        profiles = ((try? FileManager.default.contentsOfDirectory(atPath: profileDirectory.path)) ?? []).sorted()
            .map { profileDirectory.appendingPathComponent($0) }.filter { $0.pathExtension == "json" }
        if let name = selectedProfile?.lastPathComponent ?? preferences.selectedProfileName {
            let selected = profiles.first { $0.lastPathComponent == name }
            if selected != selectedProfile { selectedProfile = selected }
            if selected == nil {
                autoRestore = false
                mayPreselectProfile = false
                preferences.selectedProfileName = nil
                setStatus(Self.lostProfileKey)
            }
        } else if mayPreselectProfile {
            // Never resume restoration with a different profile just because it sorts first.
            autoRestore = false
            selectedProfile = profiles.first
        }
    }

    private func finishOperation() {
        busy = false
        guard let retries = pendingRefreshRetries else { return }
        pendingRefreshRetries = nil
        refreshAutomatically(retries: retries, followsOperation: true)
    }

    private func perform(reportingAs source: ReportSource = .userAction, selectOnSuccess: URL? = nil, _ operation: @escaping (DisplayService) throws -> ([DisplaySnapshot], AppMessage, String)) {
        guard !busy else { return }
        busy = true
        worker.async { [weak self, makeService] in
            do {
                let result = try operation(makeService())
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.show(result.0)
                    self.report(result.1, detail: result.2, from: source)
                    if let selectOnSuccess { self.selectedProfile = selectOnSuccess }
                    self.reloadProfiles()
                    self.finishOperation()
                }
            } catch {
                DispatchQueue.main.async {
                    self?.error = Self.failureKey
                    self?.report(AppMessage(Self.failureKey), detail: error.localizedDescription, from: .userAction)
                    self?.finishOperation()
                }
            }
        }
    }

    private func show(_ current: [DisplaySnapshot]) {
        displays = current
        if !current.contains(where: { $0.id == selectedID }) { selectedID = current.first?.id }
    }

    /// Returns false when another operation is running. That operation then refreshes when it ends.
    private func beginRefresh(retries: Int) -> Bool {
        restoreEpoch.invalidate()
        previous = nil
        refreshRetry?.cancel()
        refreshRetry = nil
        if busy { pendingRefreshRetries = max(retries, pendingRefreshRetries ?? 0) }
        return !busy
    }

    func refresh() {
        guard beginRefresh(retries: Self.refreshRetries) else { return }
        perform(reportingAs: .system) { service in
            let displays = try service.inventory()
            return (displays, Self.connectedMessage(displays.count), "")
        }
    }

    /// Follows a system event instead of a user action. Displays can be unreadable for a moment while
    /// they reconnect, so a failure is retried and never opens an alert. `followsOperation` means that
    /// an operation has only just reported its result, which must survive the changes it caused.
    func refreshAutomatically(retries: Int = AppModel.refreshRetries, followsOperation: Bool = false) {
        guard beginRefresh(retries: retries) else { return }
        busy = true
        worker.async { [weak self, makeService] in
            let result = Result { try makeService().inventory() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let current):
                    if current != self.displays && !followsOperation {
                        self.messageSource = .system
                        self.detailSource = .system
                    }
                    self.show(current)
                    if self.messageSource == .system { self.reportState(Self.connectedMessage(current.count)) }
                    self.reloadProfiles()
                case .failure where self.pendingRefreshRetries != nil:
                    break
                case .failure where retries > 0:
                    let retry = DispatchWorkItem { [weak self] in
                        self?.refreshAutomatically(retries: retries - 1, followsOperation: followsOperation)
                    }
                    self.refreshRetry = retry
                    DispatchQueue.main.asyncAfter(deadline: .now() + self.refreshRetryDelay, execute: retry)
                case .failure(let error):
                    self.reportState(AppMessage(Self.failureKey), detail: error.localizedDescription)
                }
                self.finishOperation()
            }
        }
    }

    func save(name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { error = "Enter a layout name."; return }
        let safeName = label.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let url = profileDirectory.appendingPathComponent(safeName + ".json")
        perform(selectOnSuccess: url) { service in
            let profile = try service.capture(name: label)
            try ProfileStorage.write(profile, to: url)
            return (try service.inventory(), AppMessage("Saved “%@”", label), url.path)
        }
    }

    func importProfile() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let source = panel.url else { return }
        importProfile(from: source)
    }

    func importProfile(from source: URL) {
        // The panel also offers names such as Desk.JSON, but only .json files count as profiles.
        let destination = profileDirectory.appendingPathComponent(source.deletingPathExtension().lastPathComponent + ".json")
        perform(selectOnSuccess: destination) { service in
            let profile = try ProfileStorage.read(source)
            _ = try ProfileMatcher.arguments(profile: profile, displays: service.inventory())
            try ProfileStorage.write(profile, to: destination)
            return (try service.inventory(), AppMessage("Layout imported"), destination.path)
        }
    }

    func profileAction(execute: Bool) {
        guard let url = selectedProfile else { return }
        if execute { previous = nil }
        perform { service in
            let profile = try ProfileStorage.read(url)
            let displays = try service.inventory()
            let plan = try ProfileMatcher.arguments(profile: profile, displays: displays)
            if execute { try service.apply(profile) }
            return (try service.inventory(), AppMessage(execute ? "Layout restored and verified" : "Preview only · Display settings are unchanged"), DisplayService.preview(plan))
        }
    }

    func openDisplaySettings() {
        guard !busy else { return }
        // A saved profile must not undo the changes being made in System Settings.
        autoRestore = false
        let workspace = NSWorkspace.shared
        let paneURLs = [
            "x-apple.systempreferences:com.apple.Displays-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.displays"
        ]
        for address in paneURLs {
            if let url = URL(string: address), workspace.open(url) {
                setStatus("Make your changes in System Settings, then save the layout here. Auto-restore is off.")
                return
            }
        }
        error = "Could not open Displays settings. Open Apple menu → System Settings → Displays. Auto-restore is off."
    }

    func showProfiles() {
        do {
            try FileManager.default.createDirectory(at: profileDirectory, withIntermediateDirectories: true)
            NSWorkspace.shared.open(profileDirectory)
        } catch {
            self.error = "Could not complete the operation. See operation details."
            detail = error.localizedDescription
        }
    }

    /// Returns nil when the profile matches the connected displays, and throws when nothing can stand in for it.
    private nonisolated static func replacement(for profile: DisplayProfile, displays: [DisplaySnapshot],
                                                among alternatives: [URL], recentNames: [String]) throws -> URL? {
        do {
            _ = try ProfileMatcher.arguments(profile: profile, displays: displays)
            return nil
        } catch {
            let matching = alternatives.filter {
                (try? ProfileMatcher.arguments(profile: ProfileStorage.read($0), displays: displays)) != nil
            }
            for name in recentNames {
                if let recent = matching.first(where: { $0.lastPathComponent == name }) { return recent }
            }
            guard matching.count > 1 else {
                if let only = matching.first { return only }
                throw error
            }
            let names = matching.map { $0.deletingPathExtension().lastPathComponent }.joined(separator: ", ")
            throw DisplayRememberError("Several saved layouts match the connected displays: \(names). Choose one in the main window.")
        }
    }

    func checkAutomatically() {
        guard autoRestore, !busy, let url = selectedProfile else { return }
        guard FileManager.default.fileExists(atPath: url.path) else { return reloadProfiles() }
        busy = true
        let alternatives = preferences.switchLayouts ? profiles.filter { $0 != url } : []
        let recentNames = preferences.recentProfileNames
        let previousSnapshot = previous
        let canRestore = Date().timeIntervalSince(lastRestore) >= 30
        let epoch = restoreEpoch
        let generation = epoch.current()
        worker.async { [weak self, makeService] in
            do {
                let service = try makeService()
                let profile = try ProfileStorage.read(url)
                let current = try service.inventory()
                let replacement = try Self.replacement(for: profile, displays: current,
                                                       among: alternatives, recentNames: recentNames)
                let drifted = try replacement == nil && !ProfileMatcher.matches(profile: profile, displays: current)
                let shouldRestore = drifted && current == previousSnapshot && canRestore
                if shouldRestore {
                    try service.apply(profile, shouldProceed: {
                        guard epoch.isCurrent(generation) else { return false }
                        DispatchQueue.main.async { self?.lastRestore = Date() }
                        return true
                    })
                }
                let final = shouldRestore ? try service.inventory() : current
                DispatchQueue.main.async {
                    guard epoch.isCurrent(generation) else {
                        self?.pendingRefreshRetries = Self.refreshRetries
                        self?.finishOperation()
                        return
                    }
                    if let replacement { self?.selectedProfile = replacement }
                    self?.previous = final
                    self?.displays = final
                    if let replacement {
                        self?.reportState(AppMessage("Switched to “%@”", replacement.deletingPathExtension().lastPathComponent))
                    } else {
                        self?.reportState(AppMessage(shouldRestore ? "Saved layout restored automatically" : drifted ? "Waiting for displays to settle" : "Your saved layout is in place"))
                    }
                    self?.finishOperation()
                }
            } catch {
                DispatchQueue.main.async {
                    guard epoch.isCurrent(generation) else {
                        self?.pendingRefreshRetries = Self.refreshRetries
                        self?.finishOperation()
                        return
                    }
                    self?.previous = nil
                    self?.reportState(AppMessage("Auto-restore is waiting. See operation details."), detail: error.localizedDescription)
                    self?.finishOperation()
                }
            }
        }
    }
}
