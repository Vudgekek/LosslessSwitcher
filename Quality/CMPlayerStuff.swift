//
//  CMPlayerStats.swift
//  Quality
//
//  Created by Vincent Neo on 19/4/22.
//

import Foundation
import Sweep

struct CMPlayerStats {
    let sampleRate: Double
    let bitDepth: Int
    let date: Date
    let priority: Int
    var processName: String? = nil
    var trackName: String? = nil
}

extension CMPlayerStats {
    var sourceLabel: String {
        if let processName, !processName.isEmpty {
            return processName
        }
        switch priority {
        case 5:
            return "CoreAudio"
        case 2:
            return "CoreMedia"
        case 1:
            return "Music"
        default:
            return "Audio"
        }
    }
}

class CMPlayerParser {
    static func parseMusicConsoleLogs(_ entries: [SimpleConsole]) -> [CMPlayerStats] {
        let kTimeDifferenceAcceptance = 5.0
        var lastDate: Date?
        var sampleRate: Double?
        var bitDepth: Int?
        var stats = [CMPlayerStats]()

        for entry in entries {
            if !entry.message.contains("audioCapabilities:") {
                continue
            }

            let date = entry.date
            let rawMessage = entry.message

            if let lastDate, abs(date.timeIntervalSince(lastDate)) > kTimeDifferenceAcceptance {
                sampleRate = nil
                bitDepth = nil
            }

            if let subSampleRate = rawMessage.firstSubstring(between: "asbdSampleRate = ", and: " kHz") {
                sampleRate = Double(String(subSampleRate))
            }

            if let subBitDepth = rawMessage.firstSubstring(between: "sdBitDepth = ", and: " bit") {
                bitDepth = Int(String(subBitDepth))
            } else if rawMessage.contains("sdBitRate") {
                bitDepth = 16
            }

            if let sampleRate, let bitDepth {
                var stat = CMPlayerStats(sampleRate: sampleRate * 1000, bitDepth: bitDepth, date: date, priority: 1)
                stat.processName = "Music"
                stats.append(stat)
                break
            }

            lastDate = date
        }

        return stats
    }

    static func parseCoreAudioConsoleLogs(_ entries: [SimpleConsole]) -> [CMPlayerStats] {
        let kTimeDifferenceAcceptance = 5.0
        var lastDate: Date?
        var sampleRate: Double?
        var bitDepth: Int?
        var stats = [CMPlayerStats]()

        for entry in entries {
            let date = entry.date
            let rawMessage = entry.message

            if let lastDate, abs(date.timeIntervalSince(lastDate)) > kTimeDifferenceAcceptance {
                sampleRate = nil
                bitDepth = nil
            }

            if rawMessage.contains("ACAppleLosslessDecoder.cpp"), rawMessage.contains("Input format:") {
                if let subSampleRate = rawMessage.firstSubstring(between: "ch, ", and: " Hz") {
                    sampleRate = Double(String(subSampleRate).trimmingCharacters(in: .whitespacesAndNewlines))
                }

                if let subBitDepth = rawMessage.firstSubstring(between: "from ", and: "-bit source") {
                    bitDepth = Int(String(subBitDepth).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }

            if let sampleRate, let bitDepth {
                var stat = CMPlayerStats(sampleRate: sampleRate, bitDepth: bitDepth, date: date, priority: 5)
                stat.processName = "Music"
                stats.append(stat)
                break
            }

            lastDate = date
        }

        return stats
    }

    static func parseCoreMediaConsoleLogs(_ entries: [SimpleConsole]) -> [CMPlayerStats] {
        let kTimeDifferenceAcceptance = 5.0
        var lastDate: Date?
        var sampleRate: Double?
        var bitDepth: Int?
        var stats = [CMPlayerStats]()

        for entry in entries {
            let date = entry.date
            let rawMessage = entry.message

            if let lastDate, abs(date.timeIntervalSince(lastDate)) > kTimeDifferenceAcceptance {
                sampleRate = nil
                bitDepth = nil
            }

            if rawMessage.contains("fpfs_ReportAudioPlaybackThroughFigLog") {
                if let subSampleRate = rawMessage.firstSubstring(between: "[SampleRate ", and: "]") {
                    sampleRate = Double(String(subSampleRate).trimmingCharacters(in: .whitespacesAndNewlines))
                }

                if let subBitDepth = rawMessage.firstSubstring(between: "[BitDepth ", and: "]") {
                    bitDepth = Int(String(subBitDepth).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }

            if rawMessage.contains("Creating AudioQueue"),
               let subSampleRate = rawMessage.firstSubstring(between: "sampleRate:", and: .end) {
                sampleRate = Double(String(subSampleRate))
                bitDepth = bitDepth ?? 24
            }

            if let sampleRate {
                var stat = CMPlayerStats(sampleRate: sampleRate, bitDepth: bitDepth ?? 24, date: date, priority: 2)
                stat.processName = "Music"
                stats.append(stat)
                break
            }

            lastDate = date
        }

        return stats
    }
}
