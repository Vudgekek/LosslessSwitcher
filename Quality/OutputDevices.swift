//
//  OutputDevices.swift
//  Quality
//
//  Created by Vincent Neo on 20/4/22.
//

import Combine
import CoreAudioTypes
import Foundation
import MediaRemoteAdapter
import OSLog
import SimplyCoreAudio

class OutputDevices: ObservableObject {
    static let shared = OutputDevices()

    @Published var selectedOutputDevice: AudioDevice?
    @Published var defaultOutputDevice: AudioDevice?
    @Published var outputDevices = [AudioDevice]() {
        didSet { syncSelectedOutputDevice() }
    }
    @Published var currentSampleRate: Float64?
    @Published var currentBitDepth: Int?
    @Published private(set) var enableBitDepthDetection = Defaults.shared.userPreferBitDepthDetection
    @Published var isFlashing = false

    private let coreAudio = SimplyCoreAudio()

    private var changesCancellable: AnyCancellable?
    private var defaultChangesCancellable: AnyCancellable?
    private var outputSelectionCancellable: AnyCancellable?
    private var enableBitDepthDetectionCancellable: AnyCancellable?
    private var logStreamerCancellable: AnyCancellable?
    private var heartbeatCancellable: AnyCancellable?
    private var distributedNotificationObservers: [NSObjectProtocol] = []

    private let processQueue = DispatchQueue(label: "processQueue", qos: .userInitiated)

    private var previousSampleRate: Float64?
    private var previousBitDepth: Int?
    private var previousTrack: MediaTrack?
    private var currentTrack: MediaTrack?

    private var sampleRateJustChanged = false
    private var lastSampleRateChangeDate = Date()
    private var sampleRateStableSince = Date()
    private var pendingDowngradeStat: CMPlayerStats?
    private var pendingDowngradeDetectedAt: Date?

    private init() {
        outputDevices = coreAudio.allOutputDevices
        defaultOutputDevice = coreAudio.defaultOutputDevice
        syncSelectedOutputDevice()
        getDeviceSampleRate()

        changesCancellable = NotificationCenter.default.publisher(for: .deviceListChanged).sink { [weak self] _ in
            guard let self else { return }
            self.outputDevices = self.coreAudio.allOutputDevices
        }

        defaultChangesCancellable = NotificationCenter.default.publisher(for: .defaultOutputDeviceChanged).sink { [weak self] _ in
            guard let self else { return }
            self.defaultOutputDevice = self.coreAudio.defaultOutputDevice
            self.getDeviceSampleRate()
        }

        outputSelectionCancellable = $selectedOutputDevice.sink { [weak self] _ in
            self?.getDeviceSampleRate()
        }

        enableBitDepthDetectionCancellable = Defaults.shared.$userPreferBitDepthDetection.sink { [weak self] newValue in
            self?.enableBitDepthDetection = newValue
        }

        LogStreamer.shared.start()
        logStreamerCancellable = LogStreamer.shared.$latestStats
            .dropFirst()
            .receive(on: processQueue)
            .sink { [weak self] _ in
                self?.switchLatestSampleRate()
            }

        startHeartbeat()
        startMusicAppMonitoring()
    }

    deinit {
        LogStreamer.shared.stop()
        changesCancellable?.cancel()
        defaultChangesCancellable?.cancel()
        outputSelectionCancellable?.cancel()
        enableBitDepthDetectionCancellable?.cancel()
        logStreamerCancellable?.cancel()
        heartbeatCancellable?.cancel()
        distributedNotificationObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
    }

    func getDeviceSampleRate() {
        let device = selectedOutputDevice ?? defaultOutputDevice
        guard let sampleRate = device?.nominalSampleRate else { return }
        updateSampleRate(sampleRate, bitDepth: currentPhysicalBitDepth(for: device))
    }

    func getAllStats() -> [CMPlayerStats] {
        var stats = [CMPlayerStats]()

        do {
            let coreAudioLogs = try Console.getRecentEntries(type: .coreAudio)
            stats.append(contentsOf: CMPlayerParser.parseCoreAudioConsoleLogs(coreAudioLogs))

            let musicLogs = try Console.getRecentEntries(type: .music)
            stats.append(contentsOf: CMPlayerParser.parseMusicConsoleLogs(musicLogs))

            let coreMediaLogs = try Console.getRecentEntries(type: .coreMedia)
            stats.append(contentsOf: CMPlayerParser.parseCoreMediaConsoleLogs(coreMediaLogs))
        } catch {
            Logger.hardware.error("OSLogStore fetch error: \(error, privacy: .public)")
        }

        return stats.sorted { $0.priority > $1.priority }
    }

    func switchLatestSampleRate(recursion: Bool = false) {
        let device = selectedOutputDevice ?? defaultOutputDevice
        var bestStat = LogStreamer.shared.latestStats

        if bestStat.map({ abs($0.date.timeIntervalSinceNow) > 10 }) ?? true {
            bestStat = getAllStats().first
        }

        guard let stat = bestStat else { return }
        guard isMusicProcess(stat.processName) || stat.processName == nil else { return }

        let currentHz = previousSampleRate ?? device?.nominalSampleRate ?? 0
        let result = SampleRatePolicy.shared.evaluate(currentHz: currentHz, latestStat: stat)

        if result.shouldApply, let finalStat = result.stat {
            applySampleRate(stat: finalStat, recursion: recursion, bypassDowngradeProtection: result.bypassDowngradeProtection)
        }
    }

    func trackDidChange(_ newTrack: TrackInfo) {
        previousTrack = currentTrack
        currentTrack = MediaTrack(trackInfo: newTrack)

        let trackChanged = SampleRatePolicy.shared.updateMusicState(
            isPlaying: true,
            trackID: currentTrack?.id,
            trackName: currentTrack?.title
        )
        LogStreamer.shared.updateCurrentTrackInfo(trackID: currentTrack?.id, trackName: currentTrack?.title)

        if previousTrack != currentTrack || trackChanged {
            processQueue.async { [weak self] in
                self?.switchLatestSampleRate()
            }
        }
    }

    func getFormats(bestStat: CMPlayerStats, device: AudioDevice) -> [AudioStreamBasicDescription]? {
        let streams = device.streams(scope: .output)
        return streams?.first?.availablePhysicalFormats?.compactMap { $0.mFormat }
    }

    func setFormats(device: AudioDevice?, format: AudioStreamBasicDescription?) {
        guard let device, let format else { return }
        let streams = device.streams(scope: .output)
        if streams?.first?.physicalFormat != format {
            streams?.first?.physicalFormat = format
        }
    }

    func updateSampleRate(_ sampleRate: Float64, bitDepth: Int?) {
        previousSampleRate = sampleRate
        previousBitDepth = bitDepth

        DispatchQueue.main.async {
            let readableSampleRate = sampleRate / 1000
            if self.currentSampleRate != readableSampleRate {
                self.triggerFlash()
            }
            self.currentSampleRate = readableSampleRate
            if let bitDepth, bitDepth > 0 {
                self.currentBitDepth = bitDepth
            }
        }

        runUserScript(sampleRate, bitDepth: bitDepth)
    }

    func runUserScript(_ sampleRate: Float64, bitDepth: Int?) {
        guard let scriptPath = Defaults.shared.shellScriptPath else { return }
        var arguments = [String(Int(sampleRate))]
        if let bitDepth, bitDepth > 0 {
            arguments.append(String(bitDepth))
        }

        Task.detached {
            let scriptURL = URL(fileURLWithPath: scriptPath)
            do {
                let task = try NSUserUnixTask(url: scriptURL)
                try await task.execute(withArguments: arguments)
            } catch {
                print("TASK ERR \(error)")
            }
        }
    }

    private func syncSelectedOutputDevice() {
        if let selectedOutputDevice {
            let stillExists = outputDevices.contains { $0.uid == selectedOutputDevice.uid }
            if !stillExists {
                self.selectedOutputDevice = nil
                Defaults.shared.selectedDeviceUID = nil
            }
            return
        }

        if let savedUID = Defaults.shared.selectedDeviceUID,
           let savedDevice = outputDevices.first(where: { $0.uid == savedUID }) {
            selectedOutputDevice = savedDevice
        }
    }

    private func startHeartbeat() {
        heartbeatCancellable = Timer.publish(every: 2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.processQueue.async {
                    self?.switchLatestSampleRate()
                }
            }
    }

    private func startMusicAppMonitoring() {
        let center = DistributedNotificationCenter.default()
        let handler: (Notification) -> Void = { [weak self] notification in
            self?.handleMusicNotification(notification)
        }

        distributedNotificationObservers.append(
            center.addObserver(forName: NSNotification.Name("com.apple.Music.playerInfo"), object: nil, queue: nil, using: handler)
        )
        distributedNotificationObservers.append(
            center.addObserver(forName: NSNotification.Name("com.apple.iTunes.playerInfo"), object: nil, queue: nil, using: handler)
        )
    }

    private func handleMusicNotification(_ notification: Notification) {
        guard let userInfo = notification.userInfo else { return }

        let state = userInfo["Player State"] as? String
        let isPlaying = state == "Playing"
        let trackName = (userInfo["Name"] as? String) ?? (userInfo["Title"] as? String)

        var trackID: String?
        if let persistentID = userInfo["PersistentID"] as? Int {
            trackID = String(persistentID)
        } else if let persistentID = userInfo["PersistentID"] as? String {
            trackID = persistentID
        }

        let trackChanged = SampleRatePolicy.shared.updateMusicState(isPlaying: isPlaying, trackID: trackID, trackName: trackName)
        LogStreamer.shared.updateCurrentTrackInfo(trackID: trackID, trackName: trackName)

        if trackChanged {
            processQueue.async { [weak self] in
                self?.switchLatestSampleRate()
            }
        }
    }

    private func applySampleRate(stat: CMPlayerStats, recursion: Bool, bypassDowngradeProtection: Bool = false) {
        guard let device = selectedOutputDevice ?? defaultOutputDevice,
              let supported = device.nominalSampleRates else { return }

        let sampleRate = Float64(stat.sampleRate)
        let bitDepth = Int32(stat.bitDepth)

        if let previousSampleRate {
            if abs(previousSampleRate - sampleRate) < AppConfig.Switching.stabilityThresholdHz {
                updateBitDepthIfNeeded(Int(bitDepth))
                if sampleRateJustChanged, Date().timeIntervalSince(lastSampleRateChangeDate) > 3.0 {
                    sampleRateJustChanged = false
                }
                return
            }

            if sampleRate < previousSampleRate {
                if bypassDowngradeProtection {
                    pendingDowngradeStat = nil
                    pendingDowngradeDetectedAt = nil
                } else if stat.priority >= 5 {
                    let stableDuration = Date().timeIntervalSince(sampleRateStableSince)
                    let recentTrackChange = Date().timeIntervalSince(SampleRatePolicy.shared.lastTrackChangeDate) < 3.0

                    if stableDuration <= AppConfig.Switching.stabilityCooldown || recentTrackChange {
                        pendingDowngradeStat = nil
                        pendingDowngradeDetectedAt = nil
                    } else if shouldDelayDowngrade(stat: stat, sampleRate: sampleRate, delay: AppConfig.Switching.downgradePendingDelayLong) {
                        return
                    }
                } else if shouldDelayDowngrade(stat: stat, sampleRate: sampleRate, delay: AppConfig.Switching.downgradePendingDelayShort) {
                    return
                }
            } else {
                pendingDowngradeStat = nil
                pendingDowngradeDetectedAt = nil
            }

            let upgradeRatio = sampleRate / previousSampleRate
            if upgradeRatio < AppConfig.Switching.upgradeRatioThreshold && sampleRate >= previousSampleRate {
                return
            }
        } else {
            pendingDowngradeStat = nil
            pendingDowngradeDetectedAt = nil
        }

        if sampleRate == 48000 && !recursion {
            processQueue.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.switchLatestSampleRate(recursion: true)
            }
        }

        var nearest = supported.min { abs($0 - sampleRate) < abs($1 - sampleRate) }
        if Defaults.shared.userPreferSampleRateMultiples,
           let nearestSampleRate = nearest,
           nearestSampleRate != sampleRate,
           supported.contains(sampleRate / 2) {
            nearest = sampleRate / 2
        }

        guard let targetSampleRate = nearest else { return }
        let formats = getFormats(bestStat: stat, device: device) ?? []
        let matchingRateFormats = formats.filter { $0.mSampleRate == targetSampleRate }
        let targetFormat = matchingRateFormats.min {
            abs(Int32($0.mBitsPerChannel) - bitDepth) < abs(Int32($1.mBitsPerChannel) - bitDepth)
        } ?? matchingRateFormats.first

        let displayBitDepth = targetFormat.map { Int($0.mBitsPerChannel) } ?? currentPhysicalBitDepth(for: device) ?? (stat.bitDepth > 0 ? stat.bitDepth : nil)
        let rateChanged = previousSampleRate == nil || abs((previousSampleRate ?? 0) - targetSampleRate) >= AppConfig.Switching.stabilityThresholdHz
        let bitChanged = enableBitDepthDetection && previousBitDepth != displayBitDepth

        if rateChanged || bitChanged {
            debugSwitch(fromRate: previousSampleRate, fromBit: previousBitDepth, toRate: targetSampleRate, toBit: displayBitDepth, stat: stat)
        }

        sampleRateJustChanged = true
        lastSampleRateChangeDate = Date()
        sampleRateStableSince = Date()

        if enableBitDepthDetection, let targetFormat {
            setFormats(device: device, format: targetFormat)
        } else if targetSampleRate != previousSampleRate {
            device.setNominalSampleRate(targetSampleRate)
        }

        updateSampleRate(targetSampleRate, bitDepth: displayBitDepth)
    }

    private func shouldDelayDowngrade(stat: CMPlayerStats, sampleRate: Float64, delay: TimeInterval) -> Bool {
        if let pending = pendingDowngradeStat,
           abs(Double(pending.sampleRate) - sampleRate) < 1.0,
           let firstDetected = pendingDowngradeDetectedAt {
            if Date().timeIntervalSince(firstDetected) > delay {
                pendingDowngradeStat = nil
                pendingDowngradeDetectedAt = nil
                return false
            }
            return true
        }

        pendingDowngradeStat = stat
        pendingDowngradeDetectedAt = Date()
        processQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.switchLatestSampleRate()
        }
        return true
    }

    private func updateBitDepthIfNeeded(_ bitDepth: Int?) {
        guard let bitDepth, bitDepth > 0, currentBitDepth != bitDepth else { return }
        DispatchQueue.main.async {
            self.currentBitDepth = bitDepth
        }
    }

    private func currentPhysicalBitDepth(for device: AudioDevice?) -> Int? {
        guard let streams = device?.streams(scope: .output),
              let format = streams.first?.physicalFormat,
              format.mBitsPerChannel > 0 else { return nil }
        return Int(format.mBitsPerChannel)
    }

    private func triggerFlash() {
        isFlashing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.isFlashing = false
        }
    }

    private func debugSwitch(fromRate: Float64?, fromBit: Int?, toRate: Float64, toBit: Int?, stat: CMPlayerStats) {
        guard Defaults.shared.userPreferDebugMenu else { return }
        let prevRateText = fromRate.map { String(format: "%.1f", $0 / 1000.0) } ?? "-"
        let prevBitText = fromBit.map { "\($0)bit" } ?? "-"
        let newRateText = String(format: "%.1f", toRate / 1000.0)
        let newBitText = toBit.map { "\($0)bit" } ?? "-"
        let source = stat.processName.flatMap { $0.isEmpty ? nil : $0 } ?? stat.sourceLabel
        let track = stat.trackName.flatMap { $0.isEmpty ? nil : $0 } ?? "-"
        Logger.hardware.debug("Switch \(prevRateText)kHz/\(prevBitText) -> \(newRateText)kHz/\(newBitText) src=\(source, privacy: .public) pri=\(stat.priority) track=\(track, privacy: .public)")
    }
}
