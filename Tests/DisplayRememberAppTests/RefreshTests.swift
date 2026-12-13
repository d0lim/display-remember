import DisplayRememberAppSupport
import XCTest
@testable import DisplayRememberApp
@testable import DisplayRememberCore

/// Inventory that a test can change, fail, or hold while the model reads it on its worker queue.
private final class FakeInventory: @unchecked Sendable {
    private let lock = NSLock()
    private var displays: [DisplaySnapshot]
    private var failures = 0
    private var held: DispatchSemaphore?
    private var count = 0

    init(_ displays: [DisplaySnapshot]) { self.displays = displays }

    var reads: Int { lock.withLock { count } }
    func set(_ displays: [DisplaySnapshot]) { lock.withLock { self.displays = displays } }
    func fail(_ times: Int) { lock.withLock { failures = times } }
    /// The next read returns the displays as they are now, but only after the semaphore is signaled.
    func holdNextRead() -> DispatchSemaphore {
        let semaphore = DispatchSemaphore(value: 0)
        lock.withLock { held = semaphore }
        return semaphore
    }

    func read() throws -> [DisplaySnapshot] {
        let (result, semaphore, fails): ([DisplaySnapshot], DispatchSemaphore?, Bool) = lock.withLock {
            count += 1
            defer { held = nil }
            if failures > 0 { failures -= 1; return (displays, held, true) }
            return (displays, held, false)
        }
        semaphore?.wait()
        if fails { throw DisplayRememberError("Displays changed during inventory; retry after connections settle.") }
        return result
    }
}

final class RefreshTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func display(x: Int = 0) -> [DisplaySnapshot] {
        let main = DisplaySnapshot(id: 1, uuid: "main", name: "Main",
            identity: HardwareIdentity(vendor: 1, product: 1, serialText: "MAIN"),
            settings: DisplaySettings(width: 1920, height: 1080, refreshRate: 60))
        let side = DisplaySnapshot(id: 2, uuid: "side", name: "Side",
            identity: HardwareIdentity(vendor: 1, product: 2, serialText: "SIDE"),
            settings: DisplaySettings(width: 1920, height: 1080, refreshRate: 60, x: x, y: 0))
        return x == 0 ? [main] : [main, side]
    }

    @MainActor
    private func makeModel(_ inventory: FakeInventory, preferences: AppPreferences? = nil) throws -> AppModel {
        let engine = try DisplayPlacerEngine(executableURL: URL(fileURLWithPath: "/usr/bin/false"))
        let preferences = preferences ?? AppPreferences(defaults: nil)
        preferences.language = .english
        return AppModel(interactive: false, preferences: preferences, profileDirectory: directory,
            refreshRetryDelay: 0.01, makeService: { DisplayService(engine: engine, inventory: inventory.read) })
    }

    @MainActor
    private func wait(_ what: String, until condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out waiting until \(what)") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @MainActor
    func testDisplayChangeDuringARefreshIsNotLost() async throws {
        let inventory = FakeInventory(display(x: 1920))
        let model = try makeModel(inventory)
        let hold = inventory.holdNextRead()
        model.refresh()
        try await wait("the first read starts") { inventory.reads == 1 }
        inventory.set(display(x: -1920))
        model.refreshAutomatically()
        hold.signal()
        try await wait("the model shows the new position") { model.displays.last?.settings.x == -1920 }

        let secondHold = inventory.holdNextRead()
        let reads = inventory.reads
        try await wait("the model is idle") { !model.busy }
        model.refresh()
        try await wait("the second read starts") { inventory.reads > reads }
        inventory.set(display())
        model.refreshAutomatically()
        secondHold.signal()
        try await wait("the status counts one display") { model.status == "1 display connected" }
    }

    @MainActor
    func testTransientFailureAfterADisplayChangeRecoversWithoutAnAlert() async throws {
        let inventory = FakeInventory(display(x: 1920))
        let model = try makeModel(inventory)
        inventory.fail(2)
        model.refreshAutomatically()
        try await wait("the displays appear") { model.displays.count == 2 }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.status, "2 displays connected")
    }

    @MainActor
    func testLastingFailureAfterADisplayChangeIsReportedWithoutAnAlert() async throws {
        let inventory = FakeInventory(display())
        let model = try makeModel(inventory)
        inventory.fail(100)
        model.refreshAutomatically(retries: 1)
        try await wait("the failure is reported") { !model.detail.isEmpty }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.status, "Could not complete the operation. See operation details.")
        inventory.fail(0)
        model.refreshAutomatically()
        try await wait("the failure clears") { model.detail.isEmpty }
        XCTAssertEqual(model.status, "1 display connected")
    }

    @MainActor
    func testFailedRefreshRequestedByTheUserStillOpensAnAlert() async throws {
        let inventory = FakeInventory(display())
        let model = try makeModel(inventory)
        inventory.fail(1)
        model.refresh()
        try await wait("the alert opens") { model.error != nil }
    }

    @MainActor
    func testAutomaticRefreshKeepsTheResultOfTheLastActionWhenNothingChanged() async throws {
        let inventory = FakeInventory(display(x: 1920))
        let model = try makeModel(inventory)
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        let reads = inventory.reads
        model.refreshAutomatically()
        try await wait("the refresh ends") { inventory.reads > reads && !model.busy }
        XCTAssertEqual(model.status, "Saved “Desk”")
    }

    @MainActor
    func testProfilesInASymlinkedFolderAreListedAndSelected() async throws {
        let real = directory.appendingPathComponent("real")
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        directory = link
        defer { directory = real.deletingLastPathComponent() }
        let model = try makeModel(FakeInventory(display()))
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        XCTAssertEqual(model.profiles.map(\.lastPathComponent), ["Desk.json"])
        XCTAssertEqual(model.selectedProfile, model.profiles.first)
    }

    @MainActor
    func testImportedLayoutWithAnUppercaseExtensionIsListedAndSelected() async throws {
        let profile = try ProfileBuilder.capture(name: "Desk", displays: display())
        let source = directory.appendingPathComponent("source/Desk.JSON")
        try ProfileStorage.write(profile, to: source)
        let model = try makeModel(FakeInventory(display()))
        model.importProfile(from: source)
        try await wait("the import ends") { !model.busy }
        XCTAssertEqual(model.profiles.map(\.lastPathComponent), ["Desk.json"])
        XCTAssertEqual(model.selectedProfile, model.profiles.first)
    }

    @MainActor
    func testDeletedProfileTurnsAutoRestoreOffAndNoOtherProfileReplacesIt() async throws {
        let inventory = FakeInventory(display())
        let model = try makeModel(inventory)
        for name in ["Alpha", "Desk"] {
            model.save(name: name)
            try await wait("\(name) is saved") { !model.busy }
        }
        model.autoRestore = true
        try FileManager.default.removeItem(at: directory.appendingPathComponent("Desk.json"))
        model.checkAutomatically()
        XCTAssertFalse(model.autoRestore)
        for _ in 0..<2 {
            model.refresh()
            try await wait("the refresh ends") { !model.busy }
        }
        XCTAssertEqual(model.profiles.map(\.lastPathComponent), ["Alpha.json"])
        XCTAssertNil(model.selectedProfile)
    }

    @MainActor
    func testRecoveredAutoRestoreClearsItsErrorDetails() async throws {
        let inventory = FakeInventory(display())
        let model = try makeModel(inventory)
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        model.autoRestore = true
        inventory.fail(1)
        model.checkAutomatically()
        try await wait("the check fails") { !model.busy }
        XCTAssertEqual(model.status, "Auto-restore is waiting. See operation details.")
        model.checkAutomatically()
        try await wait("the check recovers") { !model.busy }
        XCTAssertEqual(model.status, "Your saved layout is in place")
        XCTAssertEqual(model.detail, "")
    }

    @MainActor
    func testFailedActionKeepsItsDetailsWhenADisplayChangeArrivedMeanwhile() async throws {
        let inventory = FakeInventory(display(x: 1920))
        let model = try makeModel(inventory)
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        inventory.set(display())
        let hold = inventory.holdNextRead()
        let reads = inventory.reads
        model.profileAction(execute: true)
        try await wait("the restore starts") { inventory.reads > reads }
        model.refreshAutomatically()
        hold.signal()
        try await wait("the follow-up refresh ends") { model.displays.count == 1 && !model.busy }
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.detail.contains("Display set differs"), model.detail)
    }

    @MainActor
    func testRecoveredAutoRestoreClearsTheDetailsOfAFailedRefresh() async throws {
        let inventory = FakeInventory(display())
        let model = try makeModel(inventory)
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        model.autoRestore = true
        inventory.fail(1)
        model.refreshAutomatically(retries: 0)
        try await wait("the failure is reported") { model.detail.contains("retry") }
        model.checkAutomatically()
        try await wait("the check ends") { !model.busy }
        XCTAssertEqual(model.status, "Your saved layout is in place")
        XCTAssertEqual(model.detail, "")
    }

    @MainActor
    func testAutoRestoreStatusDoesNotOutliveAutoRestore() async throws {
        let model = try makeModel(FakeInventory(display()))
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        model.autoRestore = true
        model.checkAutomatically()
        try await wait("the check ends") { !model.busy }
        model.autoRestore = false
        model.refreshAutomatically()
        try await wait("the status returns to the inventory") { model.status == "1 display connected" }
    }

    @MainActor
    func testPreviewDetailsSurviveAutoRestoreChecks() async throws {
        let model = try makeModel(FakeInventory(display()))
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        model.autoRestore = true
        model.profileAction(execute: false)
        try await wait("the preview ends") { !model.busy }
        for _ in 0..<2 {
            model.checkAutomatically()
            try await wait("the check ends") { !model.busy }
        }
        XCTAssertTrue(model.detail.contains("displayplacer"), model.detail)
    }

    @MainActor
    func testSavingAfterTheSelectedProfileWasDeletedReportsTheSave() async throws {
        let model = try makeModel(FakeInventory(display()))
        model.save(name: "Desk")
        try await wait("the layout is saved") { !model.busy }
        try FileManager.default.removeItem(at: directory.appendingPathComponent("Desk.json"))
        model.save(name: "Office")
        try await wait("the second layout is saved") { !model.busy }
        XCTAssertEqual(model.status, "Saved “Office”")
        XCTAssertEqual(model.selectedProfile?.lastPathComponent, "Office.json")
    }

    @MainActor
    func testChoosingALayoutClearsTheMissingProfileNotice() async throws {
        let model = try makeModel(FakeInventory(display()))
        for name in ["Alpha", "Desk"] {
            model.save(name: name)
            try await wait("\(name) is saved") { !model.busy }
        }
        try FileManager.default.removeItem(at: directory.appendingPathComponent("Desk.json"))
        model.refresh()
        try await wait("the refresh ends") { !model.busy }
        XCTAssertEqual(model.status, "The saved layout is no longer available. Choose a layout to enable auto-restore.")
        model.selectedProfile = model.profiles.first
        XCTAssertEqual(model.status, "1 display connected")
    }
}
