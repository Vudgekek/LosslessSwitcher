//
//  AppConfig.swift
//  Quality
//
//  Created by FantasticSkyBaby on 2026/03/13.
//

import Foundation

struct AppConfig {
    static let subsystem = "com.vincent-neo.LosslessSwitcher"

    struct Music {
        static let sessionWindow: TimeInterval = 15.0
        static let downgradeConfirmWindow: TimeInterval = 2.0
        static let trackChangeWindow: TimeInterval = 60.0
    }

    struct Switching {
        static let stabilityThresholdHz: Float64 = 1000.0
        static let stabilityCooldown: TimeInterval = 2.0
        static let upgradeRatioThreshold: Double = 1.05
        static let downgradePendingDelayLong: TimeInterval = 3.2
        static let downgradePendingDelayShort: TimeInterval = 1.2
    }

    struct LogStream {
        static let historyLimit = 5
        static let retryDelay: TimeInterval = 5.0
    }
}
