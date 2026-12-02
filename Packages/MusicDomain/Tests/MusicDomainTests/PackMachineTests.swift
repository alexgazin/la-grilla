import Testing
import Foundation
@testable import MusicDomain

/// 59 · Sound packs: every transition of the A8 table, the one-download slot, backoff, updates,
/// launch reconcile, and a randomized run that keeps the machine's invariants.
struct PackMachineTests {
    static let keys = SoundPack(id: "keys-full", version: 1, instruments: ["a", "b", "c"], downloadBytes: 240_000_000,
                                installBytes: 460_000_000, manifestSha256: "", minAppBuild: 59)
    static let drums = SoundPack(id: "drums-full", version: 1, instruments: ["d"], downloadBytes: 150_000_000,
                                 installBytes: 300_000_000, manifestSha256: "", minAppBuild: 59)
    static let small = SoundPack(id: "mallets-full", version: 1, instruments: ["m"], downloadBytes: 50_000_000,
                                 installBytes: 90_000_000, manifestSha256: "", minAppBuild: 59)
    static let roomy = PackContext(freeBytes: 50_000_000_000)

    static func keys(version: Int) -> SoundPack {
        SoundPack(id: keys.id, version: version, instruments: keys.instruments, downloadBytes: keys.downloadBytes,
                  installBytes: keys.installBytes, manifestSha256: "", minAppBuild: 59)
    }

    /// The machine with `pack` installed at `version`.
    static func installed(_ pack: SoundPack = keys, version: Int = 1) -> PackMachine {
        PackMachine(states: [pack.id: .installed(version: version)])
    }

    // MARK: Download path

    @Test func downloadQueuesAndStartsAtOnceWhenTheSlotIsFree() {
        var machine = PackMachine()
        let effects = machine.send(.download, to: Self.keys, context: Self.roomy)
        #expect(effects == [.startDownload("keys-full")])
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0))
        #expect(machine.queue.isEmpty)
    }

    @Test func oneDownloadAtATimeAndTheQueueIsFirstInFirstOut() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        #expect(machine.send(.download, to: Self.drums, context: Self.roomy).isEmpty)
        #expect(machine.send(.download, to: Self.small, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "drums-full") == .queued && machine.state(of: "mallets-full") == .queued)
        #expect(machine.queuePosition(of: "drums-full") == 0 && machine.queuePosition(of: "mallets-full") == 1)
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        let effects = machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy)
        #expect(effects == [.verify("keys-full"), .startDownload("drums-full")], "The next pack starts while the first is checked")
        #expect(machine.state(of: "keys-full") == .verifying(fraction: 0))
        #expect(machine.state(of: "drums-full") == .downloading(fraction: 0))
        #expect(machine.queue == ["mallets-full"])
    }

    @Test func progressVerifyAndInstallReachInstalled() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.transfer(.began), to: Self.keys, context: Self.roomy)
        _ = machine.send(.transfer(.progress(0.42)), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0.42) && machine.fraction(of: "keys-full") == 0.42)
        _ = machine.send(.transfer(.progress(1.7)), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 1), "Progress is clamped")
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        #expect(machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy) == [.verify("keys-full")])
        #expect(machine.send(.verified(fraction: 0.5), to: Self.keys, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "keys-full") == .verifying(fraction: 0.5))
        #expect(machine.send(.verified(fraction: 1), to: Self.keys, context: Self.roomy) == [.install("keys-full")])
        #expect(machine.state(of: "keys-full") == .installing(done: 0, total: 3))
        #expect(machine.verifiedDownloads == ["keys-full"])
        #expect(machine.send(.installed(done: 2, total: 3), to: Self.keys, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "keys-full") == .installing(done: 2, total: 3))
        #expect(machine.availability(streaming: true).installedPacks.isEmpty, "Nothing plays full before the install ends")
        let effects = machine.send(.installed(done: 3, total: 3), to: Self.keys, context: Self.roomy)
        #expect(effects == [.discardDownload("keys-full"), .resolveInstruments, .notifyReady("keys-full")])
        #expect(machine.state(of: "keys-full") == .installed(version: 1))
        #expect(machine.availability(streaming: true) == InstrumentAvailability(installedPacks: ["keys-full": 1], streaming: true))
        #expect(machine.availability(streaming: false).streaming == false)
        #expect(machine.verifiedDownloads.isEmpty && machine.fractions.isEmpty)
    }

    // MARK: Storage and network checks

    @Test func notEnoughSpaceWaitsAndChecksAgain() {
        var machine = PackMachine()
        let free = Self.keys.requiredFreeBytes - 1_100_000_000
        #expect(machine.send(.download, to: Self.keys, context: PackContext(freeBytes: free)).isEmpty)
        #expect(machine.state(of: "keys-full") == .needsStorage(bytes: 1_100_000_000))
        #expect(Self.keys.requiredFreeBytes == 240_000_000 + 460_000_000 + 500_000_000, "Download + install + 500 MB")
        #expect(machine.send(.storageChanged, to: Self.keys, context: PackContext(freeBytes: free + 100)).isEmpty)
        #expect(machine.state(of: "keys-full") == .needsStorage(bytes: 1_099_999_900))
        #expect(machine.send(.storageChanged, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        // "Check again" is the same request.
        var other = PackMachine()
        _ = other.send(.download, to: Self.keys, context: PackContext(freeBytes: 0))
        #expect(other.send(.download, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
    }

    @Test func offlineWaitsAndStartsWhenTheNetworkComesBack() {
        var machine = PackMachine()
        let offline = PackContext(freeBytes: Self.roomy.freeBytes, online: false)
        #expect(machine.send(.download, to: Self.keys, context: offline).isEmpty)
        #expect(machine.state(of: "keys-full") == .waitingForNetwork(reason: .offline))
        #expect(machine.send(.networkChanged, to: Self.keys, context: offline).isEmpty)
        #expect(machine.send(.networkChanged, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
    }

    @Test func largePacksAskBeforeCellular() {
        var machine = PackMachine()
        let cellular = PackContext(freeBytes: Self.roomy.freeBytes, expensive: true)
        #expect(machine.send(.download, to: Self.keys, context: cellular) == [.askCellular("keys-full", bytes: 240_000_000)])
        #expect(machine.state(of: "keys-full") == .waitingForNetwork(reason: .cellular))
        // "Wait for Wi-Fi" changes nothing; Wi-Fi starts it.
        var waiting = machine
        #expect(waiting.send(.networkChanged, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        // "Use cellular" starts it and remembers the permission for this download.
        #expect(machine.send(.useCellular, to: Self.keys, context: cellular) == [.startDownload("keys-full")])
        #expect(machine.cellularApproved == ["keys-full"])
        // A small pack goes ahead on cellular without asking.
        var small = PackMachine()
        #expect(small.send(.download, to: Self.small, context: cellular) == [.startDownload("mallets-full")])
    }

    @Test func cellularPolicyWifiOnlyAndAllow() {
        let wifiOnly = PackContext(freeBytes: Self.roomy.freeBytes, expensive: true, cellular: .wifiOnly)
        var machine = PackMachine()
        #expect(machine.send(.download, to: Self.small, context: wifiOnly).isEmpty, "Wi-Fi only: no dialog, it just waits")
        #expect(machine.state(of: "mallets-full") == .waitingForNetwork(reason: .cellular))
        let allow = PackContext(freeBytes: Self.roomy.freeBytes, expensive: true, cellular: .allow)
        var allowed = PackMachine()
        #expect(allowed.send(.download, to: Self.keys, context: allow) == [.startDownload("keys-full")])
        let lowData = PackContext(freeBytes: Self.roomy.freeBytes, constrained: true)
        var constrained = PackMachine()
        #expect(constrained.send(.download, to: Self.keys, context: lowData) == [.askCellular("keys-full", bytes: 240_000_000)])
        #expect(constrained.state(of: "keys-full") == .waitingForNetwork(reason: .constrained))
        // Moving from Low Data Mode to cellular updates the reason.
        let cellular = PackContext(freeBytes: Self.roomy.freeBytes, expensive: true)
        _ = constrained.send(.networkChanged, to: Self.keys, context: cellular)
        #expect(constrained.state(of: "keys-full") == .waitingForNetwork(reason: .cellular))
        #expect(constrained.send(.useCellular, to: Self.keys, context: cellular) == [.startDownload("keys-full")])
        // "Use cellular" means nothing while offline.
        var offline = PackMachine()
        _ = offline.send(.download, to: Self.keys, context: PackContext(freeBytes: Self.roomy.freeBytes, online: false))
        #expect(offline.send(.useCellular, to: Self.keys, context: Self.roomy).isEmpty)
        #expect(offline.state(of: "keys-full") == .waitingForNetwork(reason: .offline))
    }

    @Test func aPackForANewerAppNeverDownloads() {
        let future = SoundPack(id: "choir-full", version: 1, instruments: ["x"], downloadBytes: 1, installBytes: 1, manifestSha256: "", minAppBuild: 61)
        var machine = PackMachine()
        #expect(machine.send(.download, to: future, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "choir-full") == .failed(.appUpdateRequired, retryable: false))
        #expect(machine.retryDelay(of: "choir-full") == nil)
        #expect(machine.send(.download, to: future, context: PackContext(freeBytes: Self.roomy.freeBytes, appBuild: 61)) == [.startDownload("choir-full")])
    }

    // MARK: Pause, resume, cancel

    @Test func userPauseFreesTheSlotAndResumeKeepsTheFraction() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.download, to: Self.drums, context: Self.roomy)
        _ = machine.send(.transfer(.progress(0.42)), to: Self.keys, context: Self.roomy)
        let effects = machine.send(.pause, to: Self.keys, context: Self.roomy)
        #expect(effects == [.pauseDownload("keys-full"), .startDownload("drums-full")])
        #expect(machine.state(of: "keys-full") == .paused(byUser: true) && machine.fraction(of: "keys-full") == 0.42)
        // A late progress report from the paused transfer is ignored.
        _ = machine.send(.transfer(.progress(0.43)), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .paused(byUser: true))
        #expect(machine.send(.resume, to: Self.keys, context: Self.roomy).isEmpty, "Resume waits for the slot")
        #expect(machine.state(of: "keys-full") == .queued)
        _ = machine.send(.cancel, to: Self.drums, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0.42), "It picks up where it stopped")
    }

    @Test func systemPauseKeepsTheSlot() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.download, to: Self.drums, context: Self.roomy)
        _ = machine.send(.transfer(.paused), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .paused(byUser: false))
        #expect(machine.state(of: "drums-full") == .queued, "iOS resumes it on its own; nothing else starts")
        _ = machine.send(.transfer(.progress(0.5)), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0.5))
        // The musician can pause a system-paused download too.
        _ = machine.send(.transfer(.paused), to: Self.keys, context: Self.roomy)
        #expect(machine.send(.pause, to: Self.keys, context: Self.roomy) == [.pauseDownload("keys-full"), .startDownload("drums-full")])
    }

    @Test func withoutPauseSupportPauseCancelsAndResumeStartsOver() {
        let apple = PackContext(freeBytes: Self.roomy.freeBytes, sourceSupportsPause: false)
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: apple)
        _ = machine.send(.transfer(.progress(0.3)), to: Self.keys, context: apple)
        #expect(machine.send(.pause, to: Self.keys, context: apple) == [.cancelDownload("keys-full")])
        #expect(machine.state(of: "keys-full") == .paused(byUser: true) && machine.fraction(of: "keys-full") == 0)
        // The cancelled transfer's failure is the pause itself.
        #expect(machine.send(.transferFailed(.network), to: Self.keys, context: apple).isEmpty)
        #expect(machine.send(.resume, to: Self.keys, context: apple) == [.startDownload("keys-full")])
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0))
    }

    @Test func cancelGoesBackAndDropsTheTransfer() {
        for setup in ["queued", "downloading", "paused", "waiting", "verifying", "installing", "failed"] {
            var machine = PackMachine()
            _ = machine.send(.download, to: Self.drums, context: Self.roomy)
            let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
            switch setup {
            case "queued": _ = machine.send(.download, to: Self.keys, context: Self.roomy)
            case "waiting": _ = machine.send(.download, to: Self.keys, context: PackContext(freeBytes: Self.roomy.freeBytes, online: false))
            default:
                _ = machine.send(.cancel, to: Self.drums, context: Self.roomy)
                _ = machine.send(.download, to: Self.keys, context: Self.roomy)
                if setup == "paused" { _ = machine.send(.pause, to: Self.keys, context: Self.roomy) }
                if ["verifying", "installing"].contains(setup) { _ = machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy) }
                if setup == "installing" { _ = machine.send(.verified(fraction: 1), to: Self.keys, context: Self.roomy) }
                if setup == "failed" { _ = machine.send(.transferFailed(.timeout), to: Self.keys, context: Self.roomy) }
            }
            let effects = machine.send(.cancel, to: Self.keys, context: Self.roomy)
            let transfer = ["queued", "downloading", "paused", "waiting"].contains(setup)
            let expected: [PackEffect] = transfer ? [.cancelDownload("keys-full"), .discardDownload("keys-full")] : [.discardDownload("keys-full")]
            #expect(Array(effects.prefix(2)) == expected, "\(setup)")
            #expect(machine.state(of: "keys-full") == .available, "\(setup)")
            #expect(!machine.queue.contains("keys-full") && machine.verifiedDownloads.isEmpty && machine.fraction(of: "keys-full") == 0)
        }
        // Nothing to cancel on a resting pack.
        var resting = Self.installed()
        #expect(resting.send(.cancel, to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func aCancelThatDoesNotLandKeepsDownloading() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.transfer(.progress(0.6)), to: Self.keys, context: Self.roomy)
        _ = machine.send(.cancel, to: Self.keys, context: Self.roomy)
        _ = machine.send(.cancelFailed, to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0))
        _ = machine.send(.transfer(.progress(0.7)), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0.7))
    }

    @Test func aFailedCancelAfterTheNextPackStartedPutsTheNextOneBack() {
        let apple = PackContext(freeBytes: Self.roomy.freeBytes, sourceSupportsPause: false)
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: apple)
        _ = machine.send(.download, to: Self.drums, context: apple)
        #expect(machine.send(.cancel, to: Self.keys, context: apple) == [.cancelDownload("keys-full"), .discardDownload("keys-full"), .startDownload("drums-full")])
        #expect(machine.send(.cancelFailed, to: Self.keys, context: apple) == [.cancelDownload("drums-full")])
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0) && machine.state(of: "drums-full") == .queued)
        #expect(machine.queue == ["drums-full"])
        #expect(machine.send(.cancelFailed, to: Self.keys, context: apple).isEmpty, "Only once per cancel")
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        #expect(machine.send(.transfer(.finished(files)), to: Self.keys, context: apple) == [.verify("keys-full"), .startDownload("drums-full")])
    }

    @Test func aQueuedPacksEarlyReportWaitsForTheSlot() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.download, to: Self.drums, context: Self.roomy)
        _ = machine.send(.transfer(.progress(0.2)), to: Self.drums, context: Self.roomy)
        #expect(machine.state(of: "drums-full") == .queued)
        _ = machine.send(.pause, to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "drums-full") == .downloading(fraction: 0))
        _ = machine.send(.transfer(.progress(0.3)), to: Self.drums, context: Self.roomy)
        #expect(machine.state(of: "drums-full") == .downloading(fraction: 0.3))
        // With the slot free, a queued pack's report takes it.
        var free = PackMachine(states: ["keys-full": .queued])
        _ = free.send(.transfer(.progress(0.5)), to: Self.keys, context: Self.roomy)
        #expect(free.state(of: "keys-full") == .downloading(fraction: 0.5) && free.queue.isEmpty)
    }

    // MARK: Failures and backoff

    @Test func backoffDoublesFrom30SecondsTo10Minutes() {
        #expect((1...7).map(PackMachine.backoff(attempt:)) == [30, 60, 120, 240, 480, 600, 600])
        #expect(PackMachine.backoff(attempt: 0) == 30 && PackMachine.backoff(attempt: 99) == 600)
    }

    @Test func networkFailuresRetryOnTheirOwnThenStop() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        var delays: [Double] = []
        for _ in 0..<9 {
            let effects = machine.send(.transferFailed(.network), to: Self.keys, context: Self.roomy)
            #expect(machine.state(of: "keys-full") == .failed(.network, retryable: true))
            if case .retry(let id, let seconds)? = effects.first {
                #expect(id == "keys-full" && machine.retryDelay(of: "keys-full") == seconds)
                delays.append(seconds)
            } else {
                #expect(machine.retryDelay(of: "keys-full") == nil, "Only the Retry button is left")
            }
            #expect(machine.send(.autoRetry, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        }
        #expect(delays == [30, 60, 120, 240, 480, 600, 600, 600])
        // The Retry button starts counting again.
        _ = machine.send(.transferFailed(.timeout), to: Self.keys, context: Self.roomy)
        #expect(machine.send(.download, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        #expect(machine.send(.transferFailed(.timeout), to: Self.keys, context: Self.roomy) == [.retry("keys-full", afterSeconds: 30)])
        // A stale auto-retry on a pack that is no longer failed does nothing.
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        #expect(machine.send(.autoRetry, to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func aFailedDownloadRetriesWhenTheNetworkReturns() {
        var machine = PackMachine()
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.transferFailed(.network), to: Self.keys, context: Self.roomy)
        #expect(machine.send(.networkChanged, to: Self.keys, context: PackContext(freeBytes: Self.roomy.freeBytes, online: false)).isEmpty)
        #expect(machine.send(.networkChanged, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        // Other failures wait for their timer or the button.
        _ = machine.send(.transferFailed(.unavailable), to: Self.keys, context: Self.roomy)
        #expect(machine.send(.networkChanged, to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func damagedFilesDownloadAgainTwiceThenWaitForTheButton() {
        var machine = PackMachine()
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        var retries: [PackEffect] = []
        for _ in 0..<3 {
            _ = machine.send(.download, to: Self.keys, context: Self.roomy)
            _ = machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy)
            let effects = machine.send(.verifyFailed, to: Self.keys, context: Self.roomy)
            #expect(effects.first == .discardDownload("keys-full"), "The bad files are deleted")
            #expect(machine.state(of: "keys-full") == .failed(.integrity, retryable: true))
            retries += effects.dropFirst()
            // `.download` resets the count, so use the timer path for the next attempt.
            if case .retry? = effects.last { _ = machine.send(.autoRetry, to: Self.keys, context: Self.roomy) }
            _ = machine.send(.cancel, to: Self.keys, context: Self.roomy)
        }
        #expect(retries == [.retry("keys-full", afterSeconds: 30), .retry("keys-full", afterSeconds: 30), .retry("keys-full", afterSeconds: 30)])
        // Without cancelling in between, the third integrity failure gives up.
        var strict = PackMachine()
        _ = strict.send(.download, to: Self.keys, context: Self.roomy)
        var last: [PackEffect] = []
        for _ in 0..<3 {
            _ = strict.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy)
            last = strict.send(.verifyFailed, to: Self.keys, context: Self.roomy)
            _ = strict.send(.autoRetry, to: Self.keys, context: Self.roomy)
        }
        #expect(last == [.discardDownload("keys-full")] && strict.attempts["keys-full"] == 3)
    }

    @Test func storageFailuresWaitForSpaceAndInstallWithoutDownloadingAgain() {
        var machine = PackMachine()
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy)
        _ = machine.send(.verified(fraction: 1), to: Self.keys, context: Self.roomy)
        let tight = PackContext(freeBytes: 100_000_000)
        #expect(machine.send(.installFailed(.storage), to: Self.keys, context: tight).isEmpty)
        #expect(machine.state(of: "keys-full") == .needsStorage(bytes: Self.keys.requiredInstallBytes - 100_000_000))
        #expect(machine.send(.storageChanged, to: Self.keys, context: Self.roomy) == [.install("keys-full")])
        #expect(machine.state(of: "keys-full") == .installing(done: 0, total: 3))
        // Other install failures retry the install, not the download.
        #expect(machine.send(.installFailed(.unknown), to: Self.keys, context: Self.roomy) == [.retry("keys-full", afterSeconds: 30)])
        #expect(machine.send(.autoRetry, to: Self.keys, context: Self.roomy) == [.install("keys-full")])
        // A transfer that runs out of space waits for space too.
        var transfer = PackMachine()
        _ = transfer.send(.download, to: Self.drums, context: Self.roomy)
        _ = transfer.send(.transferFailed(.storage), to: Self.drums, context: tight)
        #expect(transfer.state(of: "drums-full") == .needsStorage(bytes: Self.drums.requiredFreeBytes - 100_000_000))
    }

    @Test func installIntegrityFailureDownloadsAgain() {
        var machine = PackMachine()
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        _ = machine.send(.download, to: Self.keys, context: Self.roomy)
        _ = machine.send(.transfer(.finished(files)), to: Self.keys, context: Self.roomy)
        _ = machine.send(.verified(fraction: 1), to: Self.keys, context: Self.roomy)
        let effects = machine.send(.installFailed(.integrity), to: Self.keys, context: Self.roomy)
        #expect(effects == [.discardDownload("keys-full"), .retry("keys-full", afterSeconds: 30)])
        #expect(machine.send(.autoRetry, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
    }

    // MARK: Installed packs: remove, damage, repair, updates

    @Test func removeGoesThroughRemovingAndPlaysCoreAtOnce() {
        var machine = Self.installed()
        #expect(machine.availability(streaming: true).installedPacks == ["keys-full": 1])
        #expect(machine.send(.remove, to: Self.keys, context: Self.roomy) == [.resolveInstruments, .deleteFiles("keys-full")])
        #expect(machine.state(of: "keys-full") == .removing)
        #expect(machine.availability(streaming: true).installedPacks.isEmpty, "The song resubmits on core before the files go")
        #expect(machine.send(.download, to: Self.keys, context: Self.roomy).isEmpty, "No download while removing")
        #expect(machine.send(.removed, to: Self.keys, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "keys-full") == .available && machine.installedVersions.isEmpty)
        var available = PackMachine()
        #expect(available.send(.remove, to: Self.keys, context: Self.roomy).isEmpty)
        #expect(available.send(.removed, to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func launchReconcileFindsInstalledDamagedAndMissingPacks() {
        var machine = PackMachine()
        #expect(machine.send(.reconciled(installedVersion: 1, healthy: true), to: Self.keys, context: Self.roomy) == [.resolveInstruments])
        #expect(machine.state(of: "keys-full") == .installed(version: 1))
        #expect(machine.send(.reconciled(installedVersion: 1, healthy: false), to: Self.keys, context: Self.roomy) == [.resolveInstruments])
        #expect(machine.state(of: "keys-full") == .damaged && machine.availability(streaming: true).installedPacks.isEmpty)
        #expect(machine.send(.reconciled(installedVersion: nil, healthy: false), to: Self.keys, context: Self.roomy).isEmpty)
        #expect(machine.state(of: "keys-full") == .available)
        // A newer catalog version shows as an update.
        var update = PackMachine()
        _ = update.send(.reconciled(installedVersion: 1, healthy: true), to: Self.keys(version: 2), context: Self.roomy)
        #expect(update.state(of: "keys-full") == .updateAvailable(installed: 1, latest: 2))
        // During a download the check only records what is installed.
        var busy = PackMachine()
        _ = busy.send(.download, to: Self.keys, context: Self.roomy)
        _ = busy.send(.reconciled(installedVersion: nil, healthy: false), to: Self.keys, context: Self.roomy)
        #expect(busy.state(of: "keys-full") == .downloading(fraction: 0))
    }

    @Test func repairDeletesTheCacheAndDownloadsAgain() {
        var machine = PackMachine(states: ["keys-full": .damaged])
        #expect(machine.send(.repair, to: Self.keys, context: Self.roomy) == [.deleteFiles("keys-full"), .startDownload("keys-full")])
        #expect(machine.state(of: "keys-full") == .downloading(fraction: 0))
        // Repair without room waits for space after deleting the bad cache.
        var tight = PackMachine(states: ["keys-full": .damaged])
        #expect(tight.send(.repair, to: Self.keys, context: PackContext(freeBytes: 0)) == [.deleteFiles("keys-full")])
        #expect(tight.state(of: "keys-full") == .needsStorage(bytes: Self.keys.requiredFreeBytes))
        // Only a damaged or failed pack repairs.
        var fine = Self.installed()
        #expect(fine.send(.repair, to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func anUpdateKeepsTheOldVersionPlayingUntilTheNewOneIsInstalled() {
        var machine = Self.installed()
        let v2 = Self.keys(version: 2)
        _ = machine.send(.latestVersion(2), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .updateAvailable(installed: 1, latest: 2))
        #expect(machine.send(.download, to: v2, context: Self.roomy) == [.startDownload("keys-full")])
        #expect(machine.availability(streaming: true).installedPacks == ["keys-full": 1])
        // Cancelling the update goes back to "update available".
        _ = machine.send(.cancel, to: v2, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .updateAvailable(installed: 1, latest: 2))
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        _ = machine.send(.download, to: v2, context: Self.roomy)
        _ = machine.send(.transfer(.finished(files)), to: v2, context: Self.roomy)
        _ = machine.send(.verified(fraction: 1), to: v2, context: Self.roomy)
        #expect(machine.availability(streaming: true).installedPacks == ["keys-full": 1])
        _ = machine.send(.installed(done: 3, total: 3), to: v2, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .installed(version: 2))
        #expect(machine.availability(streaming: true).installedPacks == ["keys-full": 2])
        // A failed update still plays the old version and can be removed.
        var failed = Self.installed()
        _ = failed.send(.download, to: v2, context: Self.roomy)
        _ = failed.send(.transferFailed(.network), to: v2, context: Self.roomy)
        #expect(failed.availability(streaming: true).installedPacks == ["keys-full": 1])
        #expect(failed.send(.remove, to: v2, context: Self.roomy) == [.resolveInstruments, .deleteFiles("keys-full")])
    }

    @Test func theServerVersionMovesUpdatesBothWays() {
        var machine = Self.installed()
        _ = machine.send(.latestVersion(3), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .updateAvailable(installed: 1, latest: 3))
        _ = machine.send(.latestVersion(1), to: Self.keys, context: Self.roomy)
        #expect(machine.state(of: "keys-full") == .installed(version: 1))
        var installedOld = Self.installed()
        #expect(installedOld.send(.download, to: Self.keys(version: 2), context: Self.roomy) == [.startDownload("keys-full")],
                "An installed pack older than the catalog downloads the new version")
        var current = Self.installed()
        #expect(current.send(.download, to: Self.keys, context: Self.roomy).isEmpty)
    }

    // MARK: Launch restore

    @Test func launchRestoresFinishedAndPausedDownloads() {
        var machine = PackMachine()
        #expect(machine.send(.foundDownload, to: Self.keys, context: Self.roomy) == [.verify("keys-full")])
        #expect(machine.state(of: "keys-full") == .verifying(fraction: 0))
        var paused = PackMachine()
        #expect(paused.send(.resumable(fraction: 0.4), to: Self.keys, context: Self.roomy).isEmpty)
        #expect(paused.state(of: "keys-full") == .paused(byUser: true) && paused.fraction(of: "keys-full") == 0.4)
        #expect(paused.send(.resume, to: Self.keys, context: Self.roomy) == [.startDownload("keys-full")])
        #expect(paused.state(of: "keys-full") == .downloading(fraction: 0.4))
        var installed = Self.installed()
        #expect(installed.send(.foundDownload, to: Self.keys, context: Self.roomy).isEmpty)
        #expect(installed.send(.resumable(fraction: 0.2), to: Self.keys, context: Self.roomy).isEmpty)
    }

    @Test func staleReportsAreIgnored() {
        var machine = PackMachine()
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        for event: PackEvent in [.transfer(.progress(0.5)), .transfer(.began), .transfer(.paused), .transfer(.finished(files)), .verified(fraction: 1),
                                 .verifyFailed, .installed(done: 1, total: 1), .installFailed(.unknown), .transferFailed(.network), .pause, .resume,
                                 .storageChanged, .networkChanged, .useCellular, .cancelFailed] {
            #expect(machine.send(event, to: Self.keys, context: Self.roomy).isEmpty, "\(event)")
            #expect(machine.state(of: "keys-full") == .available, "\(event)")
        }
    }

    @Test func initialStatesDeriveInstalledVersionsAndTheQueue() {
        let machine = PackMachine(states: ["a": .installed(version: 2), "b": .updateAvailable(installed: 1, latest: 3), "c": .queued, "d": .damaged])
        #expect(machine.installedVersions == ["a": 2, "b": 1])
        #expect(machine.queue == ["c"])
        #expect(machine.availability(streaming: true).installedPacks == ["a": 2, "b": 1])
    }

    @Test func stateFlagsMatchTheDesign() {
        #expect(PackState.downloading(fraction: 0).holdsDownloadSlot && PackState.paused(byUser: false).holdsDownloadSlot)
        #expect(!PackState.paused(byUser: true).holdsDownloadSlot && !PackState.queued.holdsDownloadSlot)
        #expect(PackState.installed(version: 1).isPlayable && PackState.updateAvailable(installed: 1, latest: 2).isPlayable && !PackState.damaged.isPlayable)
        #expect(PackState.waitingForNetwork(reason: .offline).isInProgress && !PackState.installed(version: 1).isInProgress)
        #expect(PackFailure.allCases.filter { !$0.retryable } == [.appUpdateRequired])
        #expect(PackFailure.allCases.filter(\.retriesAutomatically) == [.network, .timeout, .integrity, .unavailable, .unknown])
    }

    /// Random events over three packs never break the invariants: at most one download, the queue
    /// holds exactly the queued packs, a playable pack has an installed version.
    @Test func randomEventsKeepTheInvariants() {
        var generator = SeededGenerator(seed: 59)
        let packs = [Self.keys, Self.drums, Self.small]
        let files = PackFiles(root: URL(fileURLWithPath: "/tmp"), files: [:])
        let events: [PackEvent] = [.download, .pause, .resume, .cancel, .remove, .repair, .useCellular, .transfer(.began), .transfer(.progress(0.3)),
                                   .transfer(.paused), .transfer(.finished(files)), .transferFailed(.network), .transferFailed(.storage), .cancelFailed,
                                   .verified(fraction: 0.5), .verified(fraction: 1), .verifyFailed, .installed(done: 1, total: 3), .installed(done: 3, total: 3),
                                   .installFailed(.unknown), .removed, .networkChanged, .storageChanged, .reconciled(installedVersion: 1, healthy: true),
                                   .reconciled(installedVersion: 1, healthy: false), .reconciled(installedVersion: nil, healthy: false), .latestVersion(2),
                                   .autoRetry, .foundDownload, .resumable(fraction: 0.2)]
        let contexts = [Self.roomy, PackContext(freeBytes: 0), PackContext(freeBytes: Self.roomy.freeBytes, online: false),
                        PackContext(freeBytes: Self.roomy.freeBytes, expensive: true), PackContext(freeBytes: Self.roomy.freeBytes, sourceSupportsPause: false)]
        var machine = PackMachine()
        for step in 0..<20_000 {
            let pack = packs[Int.random(in: 0..<packs.count, using: &generator)]
            let event = events[Int.random(in: 0..<events.count, using: &generator)]
            let context = contexts[Int.random(in: 0..<contexts.count, using: &generator)]
            let effects = machine.send(event, to: pack, context: context)
            let downloading = packs.filter { machine.state(of: $0.id).holdsDownloadSlot }
            #expect(downloading.count <= 1, "step \(step): \(event)")
            #expect(Set(machine.queue) == Set(packs.map(\.id).filter { machine.state(of: $0).queued }), "step \(step)")
            #expect(machine.queue.count == Set(machine.queue).count)
            for p in packs where machine.state(of: p.id).isPlayable { #expect(machine.installedVersions[p.id] != nil, "step \(step)") }
            #expect(effects.filter { if case .startDownload = $0 { true } else { false } }.count <= 1)
            if downloading.count > 1 || machine.queue.count != Set(machine.queue).count { break }
        }
    }

    /// Group C's `InstrumentAvailability(states:downloadBytes:streaming:)` for every catalog pack,
    /// plus the installed version of a pack whose update is under way.
    @Test func availabilityReportsCatalogStatesAndKeepsTheUpdatingVersion() {
        var machine = Self.installed()
        let v2 = Self.keys(version: 2)
        let packs = [v2, Self.drums]
        let resting = machine.instrumentAvailability(for: packs, streaming: true)
        #expect(resting.installedPacks == ["keys-full": 1] && resting.streaming)
        #expect(resting.packStates == ["keys-full": .installed(version: 1), "drums-full": .available])
        #expect(resting.downloadBytes == ["keys-full": 240_000_000, "drums-full": 150_000_000])
        #expect(resting == InstrumentAvailability(states: resting.packStates, downloadBytes: resting.downloadBytes, streaming: true))
        _ = machine.send(.download, to: v2, context: Self.roomy)
        let updating = machine.instrumentAvailability(for: packs, streaming: true)
        #expect(updating.state(of: "keys-full") == .downloading(fraction: 0))
        #expect(updating.installedPacks == ["keys-full": 1], "The old version plays while the update downloads")
        #expect(InstrumentResolver.resolve("piano-v2", availability: updating) == InstrumentResolver.resolve("piano-v2", availability: resting))
        var damaged = PackMachine(states: ["keys-full": .damaged])
        #expect(damaged.instrumentAvailability(for: packs, streaming: true).installedPacks.isEmpty)
        _ = damaged.send(.reconciled(installedVersion: nil, healthy: false), to: Self.keys, context: Self.roomy)
        #expect(damaged.instrumentAvailability(for: [], streaming: false) == .coreOnly)
    }

    // MARK: Catalog and settings

    @Test func theCatalogDropsBadPacksAndDefaultsOptionalFields() throws {
        let json = """
        {"format":"LGPACKS","formatVersion":1,"container":"tar","packs":[
         {"id":"keys-full","version":2,"instruments":["piano-v2"],"downloadBytes":162000000,"installBytes":900000000,
          "manifestSha256":"\(String(repeating: "a", count: 64))","minAppBuild":59,"title":{"en":"Keys","ru":"Клавишные"},"family":"keys","credits":["VCSL"],"licences":["CC0-1.0"],
          "file":"keys-full-v2.tar","sha256":"\(String(repeating: "b", count: 64))","code":"P03"},
         {"id":"keys-full","version":3,"downloadBytes":1,"installBytes":1},
         {"id":"Bad Id","version":1,"downloadBytes":1,"installBytes":1},
         {"id":"zero","version":0,"downloadBytes":1,"installBytes":1},
         {"id":"badsha","version":1,"downloadBytes":1,"installBytes":1,"manifestSha256":"XYZ"},
         {"id":"badfile","version":1,"bytes":1,"installBytes":1,"file":"../x.tar"},
         {"id":"plain","version":1,"bytes":5,"installBytes":7}]}
        """
        let catalog = try PackCatalog.decode(Data(json.utf8))
        #expect(catalog.packs.map(\.id) == ["keys-full", "plain"])
        let keys = catalog.packs[0], plain = catalog.packs[1]
        #expect(keys.version == 2 && keys.title == "Keys" && keys.coverFamily == .keys && keys.source == "VCSL" && keys.titleKey == "pack.keys-full")
        #expect(keys.title(language: "ru") == "Клавишные" && keys.archiveName == "keys-full-v2.tar" && keys.code == "P03" && keys.license == "CC0-1.0")
        #expect(throws: (any Error).self) { try PackCatalog.decode(Data(#"{"format":"OTHER","packs":[]}"#.utf8)) }
        #expect(plain.titleKey == "pack.plain" && plain.instruments.isEmpty && plain.minAppBuild == 59 && plain.manifestSha256.isEmpty)
        #expect(plain.folder == "plain/v1/")
        #expect(throws: (any Error).self) { try PackCatalog.decode(Data("{\"packs\":5}".utf8)) }
        let encoded = try PackCatalog.decode(catalog.data())
        #expect(encoded == catalog)
    }

    @Test func cellularPolicyIsRemembered() throws {
        let suite = "grilla.packs.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(CellularPolicy.load(from: defaults) == .askForLarge)
        CellularPolicy.wifiOnly.save(to: defaults)
        #expect(CellularPolicy.load(from: defaults) == .wifiOnly)
        #expect(CellularPolicy.allCases.map(\.titleKey) == ["Ask for large packs", "Wi-Fi only", "Allow"])
    }

    @Test func aSongNeedsOnlyPacksOfItsInstruments() throws {
        var project = Project.demo()
        #expect(SoundPackNeeds.packIDs(for: project).isEmpty)
        project.tracks[0].studioSound = "piano-v2"
        // The 58 piano's full version lives in the pianos pack (the light 58 bank stays its core).
        let pianos = try #require(InstrumentCatalog.entry("piano-v2")?.full?.packID)
        #expect(SoundPackNeeds.packIDs(for: project) == [pianos])
        project.tracks[2].studioSound = "piano-v2"
        #expect(SoundPackNeeds.packIDs(for: project) == [pianos], "Once each")
    }
}

private extension PackState {
    var queued: Bool { self == .queued }
}

/// SplitMix64: the same random run on every machine.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
