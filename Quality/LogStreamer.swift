//
//  LogStreamer.swift
//  LosslessSwitcher
//

import Combine
import Foundation
import OSLog

final class LogStreamer: ObservableObject {
    static let shared = LogStreamer()

    @Published var latestStats: CMPlayerStats?
    @Published var recentTracks: [DebugTrackEntry] = []

    private var process: Process?
    private var pipe: Pipe?
    private var errorPipe: Pipe?
    private var isExplicitlyStopped = false
    private var isRestarting = false

    private(set) var statGeneration: UInt64 = 0

    private var currentTrackID: String?
    private var currentTrackName: String?
    private var currentTrackSignature: String?
    private var currentTrackStartTime: Date?

    private let parsers: [LogParser] = [CoreAudioParser(), CoreMediaParser()]

    private init() {}

    func updateCurrentTrackInfo(trackID: String?, trackName: String?) {
        DispatchQueue.main.async {
            let normalizedID = trackID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedName = trackName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let now = Date()

            let idChanged = normalizedID?.isEmpty == false && self.currentTrackID != nil && normalizedID != self.currentTrackID
            let nameChanged = normalizedName?.isEmpty == false && self.currentTrackName != nil && normalizedName != self.currentTrackName
            let isInitialTrack = self.currentTrackID == nil && self.currentTrackName == nil

            if idChanged || nameChanged || isInitialTrack {
                self.currentTrackID = normalizedID?.isEmpty == false ? normalizedID : nil
                self.currentTrackName = normalizedName?.isEmpty == false ? normalizedName : nil
                self.currentTrackStartTime = now
                self.currentTrackSignature = self.makeTrackKey(id: self.currentTrackID, name: self.currentTrackName)

                if let key = self.currentTrackSignature {
                    self.upsertTrackEntry(
                        key: key,
                        trackName: self.currentTrackName ?? "Unknown",
                        processName: "Music",
                        sampleRate: nil,
                        bitDepth: nil,
                        date: now,
                        makeCurrent: true
                    )
                }
            } else {
                var updated = false
                if self.currentTrackID == nil, normalizedID?.isEmpty == false {
                    self.currentTrackID = normalizedID
                    updated = true
                }
                if self.currentTrackName == nil, normalizedName?.isEmpty == false {
                    self.currentTrackName = normalizedName
                    updated = true
                }
                if updated {
                    self.currentTrackSignature = self.makeTrackKey(id: self.currentTrackID, name: self.currentTrackName)
                }
            }
        }
    }

    func start() {
        if isRestarting { return }
        isExplicitlyStopped = false
        stopProcess()

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "stream",
            "--predicate",
            "((subsystem == \"com.apple.coreaudio\" OR subsystem == \"com.apple.coremedia\") AND (process == \"Music\" OR process == \"iTunes\"))",
            "--style",
            "compact"
        ]

        let pipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errorPipe
        self.pipe = pipe
        self.errorPipe = errorPipe
        self.process = process

        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            if self.isExplicitlyStopped || self.isRestarting { return }

            Logger.streamer.error("[LogStreamer] Process terminated: \(proc.terminationStatus)")
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            if let errString = String(data: errData, encoding: .utf8), !errString.isEmpty {
                Logger.streamer.error("[LogStreamer] Stderr: \(errString, privacy: .public)")
            }

            self.isRestarting = true
            DispatchQueue.global().asyncAfter(deadline: .now() + AppConfig.LogStream.retryDelay) {
                self.isRestarting = false
                self.start()
            }
        }

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let output = String(data: data, encoding: .utf8) else { return }
            self?.processOutput(output)
        }

        do {
            try process.run()
            Logger.streamer.info("[LogStreamer] Music log stream started")
        } catch {
            Logger.streamer.error("[LogStreamer] Failed to run log stream: \(error, privacy: .public)")
        }
    }

    func stop() {
        isExplicitlyStopped = true
        stopProcess()
    }

    private func stopProcess() {
        pipe?.fileHandleForReading.readabilityHandler = nil
        if process?.isRunning == true {
            isRestarting = true
            process?.terminate()
            isRestarting = false
        }
        process = nil
        pipe = nil
        errorPipe = nil
    }

    private func processOutput(_ output: String) {
        for line in output.components(separatedBy: .newlines) where !line.isEmpty {
            for parser in parsers {
                guard var stat = parser.parse(line: line, currentTrackName: currentTrackName) else { continue }
                if stat.processName == nil {
                    stat.processName = "Music"
                }
                guard isMusicProcess(stat.processName) else { continue }
                appendDebugStat(stat)
                break
            }
        }
    }

    func appendDebugStat(_ stat: CMPlayerStats) {
        DispatchQueue.main.async {
            self.statGeneration += 1
            self.latestStats = stat
            self.updateTrackHistory(with: stat)
        }
    }

    private func updateTrackHistory(with stat: CMPlayerStats) {
        guard isMusicProcess(stat.processName) else { return }
        let key = currentTrackSignature ?? makeTrackKey(id: currentTrackID, name: currentTrackName) ?? (stat.trackName ?? "Unknown")
        let name = currentTrackName ?? stat.trackName ?? "Unknown"

        upsertTrackEntry(
            key: key,
            trackName: name,
            processName: stat.processName ?? "Music",
            sampleRate: stat.sampleRate,
            bitDepth: stat.bitDepth,
            date: stat.date,
            makeCurrent: true
        )
    }

    private func upsertTrackEntry(
        key: String,
        trackName: String,
        processName: String?,
        sampleRate: Double?,
        bitDepth: Int?,
        date: Date?,
        makeCurrent: Bool
    ) {
        if let index = recentTracks.firstIndex(where: { $0.id == key }) {
            var entry = recentTracks.remove(at: index)
            let playedTime = Date().timeIntervalSince(currentTrackStartTime ?? Date())
            let locked = playedTime > AppConfig.Music.trackChangeWindow && entry.sampleRate != nil

            if locked, let sampleRate, sampleRate != entry.sampleRate {
                recentTracks.insert(entry, at: index)
                return
            }

            entry.trackName = trackName
            entry.processName = processName ?? entry.processName
            if let sampleRate { entry.sampleRate = sampleRate }
            if let bitDepth, bitDepth > 0 { entry.bitDepth = bitDepth }
            if let date { entry.date = date }

            if makeCurrent {
                recentTracks.insert(entry, at: 0)
            } else {
                recentTracks.insert(entry, at: index)
            }
        } else {
            let entry = DebugTrackEntry(
                id: key,
                trackName: trackName,
                processName: processName,
                sampleRate: sampleRate,
                bitDepth: (bitDepth ?? 0) > 0 ? bitDepth : nil,
                date: date
            )
            if makeCurrent {
                recentTracks.insert(entry, at: 0)
            } else {
                recentTracks.append(entry)
            }
        }

        recentTracks = recentTracks.reduce(into: [DebugTrackEntry]()) { result, entry in
            if !result.contains(where: { $0.id == entry.id }) {
                result.append(entry)
            }
        }

        if recentTracks.count > AppConfig.LogStream.historyLimit {
            recentTracks = Array(recentTracks.prefix(AppConfig.LogStream.historyLimit))
        }
    }

    private func makeTrackKey(id: String?, name: String?) -> String? {
        if let id, !id.isEmpty, let name, !name.isEmpty { return "\(id)|\(name)" }
        if let id, !id.isEmpty { return id }
        if let name, !name.isEmpty { return name }
        return nil
    }
}
