//
//  Logger.swift
//  LosslessSwitcher
//

import OSLog

extension Logger {
    static let hardware = Logger(subsystem: AppConfig.subsystem, category: "hardware")
    static let streamer = Logger(subsystem: AppConfig.subsystem, category: "log-streamer")
}
