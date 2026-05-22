//
//  SampleRatePolicy.swift
//  LosslessSwitcher
//

import Foundation

struct PolicyResult {
    let shouldApply: Bool
    let stat: CMPlayerStats?
    let bypassDowngradeProtection: Bool
    let reason: String
}

final class SampleRatePolicy {
    static let shared = SampleRatePolicy()

    private(set) var lastTrackChangeDate = Date.distantPast
    private(set) var lastKnownTrackID: String?
    private(set) var lastKnownTrackName: String?

    private var currentTrackPlayedTime: TimeInterval = 0
    private var lastPlaybackSnapshot: Date?
    private var isMusicPlaying = false

    private var pendingNextTrackStat: CMPlayerStats?
    private var pendingNextTrackStatLastSeen: Date?

    private var pendingMusicDowngradeStat: CMPlayerStats?
    private var pendingMusicDowngradeDetectedAt: Date?

    private var lastProcessedGeneration: UInt64 = 0

    private init() {}

    @discardableResult
    func updateMusicState(isPlaying: Bool, trackID: String?, trackName: String?) -> Bool {
        let wasPlaying = self.isMusicPlaying
        self.isMusicPlaying = isPlaying

        if !wasPlaying && isPlaying {
            self.lastPlaybackSnapshot = Date()
        } else if wasPlaying && !isPlaying {
            if let snapshot = self.lastPlaybackSnapshot {
                self.currentTrackPlayedTime += Date().timeIntervalSince(snapshot)
                self.lastPlaybackSnapshot = nil
            }
        }

        var didChangeTrack = false

        if let trackID, let knownID = lastKnownTrackID, trackID != knownID {
            handleTrackChange(newID: trackID, newName: trackName)
            didChangeTrack = true
        } else if let trackName, let knownName = lastKnownTrackName, trackName != knownName {
            handleTrackChange(newID: trackID, newName: trackName)
            didChangeTrack = true
        } else if lastKnownTrackID == nil && lastKnownTrackName == nil {
            handleTrackChange(newID: trackID, newName: trackName)
            didChangeTrack = true
        }

        if !didChangeTrack {
            if trackID != nil && lastKnownTrackID == nil {
                lastKnownTrackID = trackID
            }
            if trackName != nil && lastKnownTrackName == nil {
                lastKnownTrackName = trackName
            }
        }

        return didChangeTrack
    }

    func effectivePlayedTime() -> TimeInterval {
        var played = currentTrackPlayedTime
        if isMusicPlaying, let snapshot = lastPlaybackSnapshot {
            played += Date().timeIntervalSince(snapshot)
        }
        return played
    }

    func evaluate(currentHz: Float64, latestStat: CMPlayerStats) -> PolicyResult {
        let playedTime = effectivePlayedTime()
        let inTrackChangeWindow = playedTime < AppConfig.Music.trackChangeWindow

        if !inTrackChangeWindow {
            if abs(latestStat.sampleRate - currentHz) > 100,
               pendingNextTrackStatLastSeen.map({ latestStat.date > $0 }) ?? true {
                pendingNextTrackStat = latestStat
                pendingNextTrackStatLastSeen = latestStat.date
            }
            return PolicyResult(shouldApply: false, stat: nil, bypassDowngradeProtection: false, reason: "Locked after track-change window")
        }

        if let pending = pendingNextTrackStat {
            pendingNextTrackStat = nil
            pendingNextTrackStatLastSeen = nil
            return PolicyResult(shouldApply: true, stat: pending, bypassDowngradeProtection: true, reason: "Apply pre-buffered rate")
        }

        if latestStat.date < lastTrackChangeDate {
            return PolicyResult(shouldApply: false, stat: nil, bypassDowngradeProtection: false, reason: "Stale log")
        }

        let currentGeneration = LogStreamer.shared.statGeneration
        let isNewStat = currentGeneration != lastProcessedGeneration
        lastProcessedGeneration = currentGeneration

        let isMusicStat = isMusicProcess(latestStat.processName) || latestStat.processName == nil
        let justChangedTrack = Date().timeIntervalSince(lastTrackChangeDate) < 3.0

        if isMusicStat || isMusicPlaying {
            if latestStat.sampleRate > currentHz + 100 {
                pendingMusicDowngradeStat = nil
                pendingMusicDowngradeDetectedAt = nil
                return PolicyResult(shouldApply: true, stat: latestStat, bypassDowngradeProtection: true, reason: "Immediate upgrade")
            }

            if latestStat.sampleRate < currentHz - 100 {
                if justChangedTrack {
                    return PolicyResult(shouldApply: true, stat: latestStat, bypassDowngradeProtection: true, reason: "Immediate downgrade on track change")
                }

                let isNewPending = pendingMusicDowngradeStat == nil || abs((pendingMusicDowngradeStat?.sampleRate ?? 0) - latestStat.sampleRate) > 1
                if isNewPending || isNewStat {
                    pendingMusicDowngradeStat = latestStat
                    pendingMusicDowngradeDetectedAt = Date()
                    return PolicyResult(shouldApply: false, stat: nil, bypassDowngradeProtection: false, reason: "Start downgrade confirmation")
                }

                if let detectedAt = pendingMusicDowngradeDetectedAt,
                   Date().timeIntervalSince(detectedAt) >= AppConfig.Music.downgradeConfirmWindow {
                    pendingMusicDowngradeStat = nil
                    pendingMusicDowngradeDetectedAt = nil
                    return PolicyResult(shouldApply: true, stat: latestStat, bypassDowngradeProtection: false, reason: "Downgrade confirmed")
                }

                return PolicyResult(shouldApply: false, stat: nil, bypassDowngradeProtection: false, reason: "Confirming downgrade")
            }

            pendingMusicDowngradeStat = nil
            pendingMusicDowngradeDetectedAt = nil
        }

        return PolicyResult(shouldApply: true, stat: latestStat, bypassDowngradeProtection: false, reason: "Standard")
    }

    private func handleTrackChange(newID: String?, newName: String?) {
        lastKnownTrackID = newID
        lastKnownTrackName = newName
        currentTrackPlayedTime = 0
        lastPlaybackSnapshot = isMusicPlaying ? Date() : nil
        lastTrackChangeDate = Date()
        pendingMusicDowngradeStat = nil
        pendingMusicDowngradeDetectedAt = nil
    }
}
