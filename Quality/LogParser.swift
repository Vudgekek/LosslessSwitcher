//
//  LogParser.swift
//  LosslessSwitcher
//

import Foundation

protocol LogParser {
    var identifier: String { get }
    func parse(line: String, currentTrackName: String?) -> CMPlayerStats?
}

struct CoreAudioParser: LogParser {
    let identifier = "CoreAudio"

    private static let sampleRateRegex = try? NSRegularExpression(pattern: #"ch,\s*([0-9]+)\s*Hz"#)
    private static let bitDepthRegex = try? NSRegularExpression(pattern: #"from\s*(\d+)-bit\s*source"#)

    func parse(line: String, currentTrackName: String?) -> CMPlayerStats? {
        guard line.contains("ACAppleLosslessDecoder.cpp"), line.contains("Input format:") else { return nil }

        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        var sampleRate: Double?
        var bitDepth: Int?

        if let match = Self.sampleRateRegex?.firstMatch(in: line, options: [], range: range),
           let rateRange = Range(match.range(at: 1), in: line) {
            sampleRate = Double(line[rateRange])
        }

        if let match = Self.bitDepthRegex?.firstMatch(in: line, options: [], range: range),
           let depthRange = Range(match.range(at: 1), in: line) {
            bitDepth = Int(line[depthRange])
        }

        guard let sampleRate, let bitDepth else { return nil }
        var stat = CMPlayerStats(sampleRate: sampleRate, bitDepth: bitDepth, date: Date(), priority: 5)
        stat.processName = extractProcessName(from: line)
        if isMusicProcess(stat.processName) {
            stat.trackName = currentTrackName
        }
        return stat
    }
}

struct CoreMediaParser: LogParser {
    let identifier = "CoreMedia"

    private static let fpfsRateRegex = try? NSRegularExpression(pattern: #"\[SampleRate\s*([0-9]+)\]"#)
    private static let fpfsDepthRegex = try? NSRegularExpression(pattern: #"\[BitDepth\s*(\d+)\]"#)
    private static let audioQueueRateRegex = try? NSRegularExpression(pattern: #"sampleRate:\s*([0-9.]+)"#)

    func parse(line: String, currentTrackName: String?) -> CMPlayerStats? {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)

        if line.contains("fpfs_ReportAudioPlaybackThroughFigLog") {
            var sampleRate: Double?
            var bitDepth: Int?

            if let match = Self.fpfsRateRegex?.firstMatch(in: line, options: [], range: range),
               let rateRange = Range(match.range(at: 1), in: line) {
                sampleRate = Double(line[rateRange])
            }

            if let match = Self.fpfsDepthRegex?.firstMatch(in: line, options: [], range: range),
               let depthRange = Range(match.range(at: 1), in: line) {
                bitDepth = Int(line[depthRange])
            }

            if let sampleRate {
                var stat = CMPlayerStats(sampleRate: sampleRate, bitDepth: bitDepth ?? 24, date: Date(), priority: 2)
                stat.processName = extractProcessName(from: line)
                if isMusicProcess(stat.processName) {
                    stat.trackName = currentTrackName
                }
                return stat
            }
        }

        if line.contains("Creating AudioQueue"),
           let match = Self.audioQueueRateRegex?.firstMatch(in: line, options: [], range: range),
           let rateRange = Range(match.range(at: 1), in: line),
           let sampleRate = Double(line[rateRange]) {
            var stat = CMPlayerStats(sampleRate: sampleRate, bitDepth: 24, date: Date(), priority: 2)
            stat.processName = extractProcessName(from: line)
            if isMusicProcess(stat.processName) {
                stat.trackName = currentTrackName
            }
            return stat
        }

        return nil
    }
}

private func extractProcessName(from line: String) -> String? {
    if let bracket = line.range(of: "[") {
        let preamble = line[..<bracket.lowerBound]
        return preamble.components(separatedBy: .whitespaces).last { !$0.isEmpty }
    }
    return nil
}

func isMusicProcess(_ name: String?) -> Bool {
    guard let name = name?.lowercased() else { return false }
    return name == "music" || name == "itunes"
}
