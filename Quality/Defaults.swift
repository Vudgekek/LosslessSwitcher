//
//  Defaults.swift
//  Quality
//
//  Created by Vincent Neo on 23/4/22.
//

import Foundation

enum StatusBarDisplayMode: Int, CaseIterable {
    case icon = 0
    case text = 1
    case compact = 2

    var label: String {
        switch self {
        case .icon:
            return "Icon"
        case .text:
            return "Full"
        case .compact:
            return "Compact"
        }
    }
}

class Defaults: ObservableObject {
    static let shared = Defaults()

    private let kUserPreferIconStatusBarItem = "com.vincent-neo.LosslessSwitcher-Key-UserPreferIconStatusBarItem"
    private let kStatusBarDisplayMode = "com.vincent-neo.LosslessSwitcher-Key-StatusBarDisplayMode"
    private let kSelectedDeviceUID = "com.vincent-neo.LosslessSwitcher-Key-SelectedDeviceUID"
    private let kUserPreferBitDepthDetection = "com.vincent-neo.LosslessSwitcher-Key-BitDepthDetection"
    private let kUserPreferDebugMenu = "com.vincent-neo.LosslessSwitcher-Key-DebugMenu"
    private let kShellScriptPath = "KeyShellScriptPath"
    private let kUserPreferSampleRateMultiples = "PreferSampleRateMultiples"

    private init() {
        UserDefaults.standard.register(defaults: [
            kUserPreferIconStatusBarItem: true,
            kUserPreferBitDepthDetection: false,
            kUserPreferDebugMenu: false,
            kUserPreferSampleRateMultiples: false
        ])

        if let rawMode = UserDefaults.standard.object(forKey: kStatusBarDisplayMode) as? Int,
           let mode = StatusBarDisplayMode(rawValue: rawMode) {
            statusBarDisplayMode = mode
        } else {
            let oldPrefersIcon = UserDefaults.standard.object(forKey: kUserPreferIconStatusBarItem) as? Bool ?? true
            statusBarDisplayMode = oldPrefersIcon ? .icon : .text
        }

        shellScriptPath = UserDefaults.standard.string(forKey: kShellScriptPath)
        userPreferBitDepthDetection = UserDefaults.standard.bool(forKey: kUserPreferBitDepthDetection)
        userPreferDebugMenu = UserDefaults.standard.bool(forKey: kUserPreferDebugMenu)
        userPreferSampleRateMultiples = UserDefaults.standard.bool(forKey: kUserPreferSampleRateMultiples)
    }

    @Published var statusBarDisplayMode: StatusBarDisplayMode {
        willSet {
            UserDefaults.standard.set(newValue.rawValue, forKey: kStatusBarDisplayMode)
            UserDefaults.standard.set(newValue == .icon, forKey: kUserPreferIconStatusBarItem)
        }
    }

    var userPreferIconStatusBarItem: Bool {
        get { statusBarDisplayMode == .icon }
        set { statusBarDisplayMode = newValue ? .icon : .text }
    }

    var selectedDeviceUID: String? {
        get { UserDefaults.standard.string(forKey: kSelectedDeviceUID) }
        set { UserDefaults.standard.set(newValue, forKey: kSelectedDeviceUID) }
    }

    @Published var shellScriptPath: String? {
        willSet { UserDefaults.standard.setValue(newValue, forKey: kShellScriptPath) }
    }

    @Published var userPreferBitDepthDetection: Bool {
        willSet { UserDefaults.standard.set(newValue, forKey: kUserPreferBitDepthDetection) }
    }

    @Published var userPreferDebugMenu: Bool {
        willSet { UserDefaults.standard.set(newValue, forKey: kUserPreferDebugMenu) }
    }

    @Published var userPreferSampleRateMultiples: Bool {
        willSet { UserDefaults.standard.set(newValue, forKey: kUserPreferSampleRateMultiples) }
    }

    @MainActor func setPreferBitDepthDetection(newValue: Bool) {
        userPreferBitDepthDetection = newValue
    }

    @MainActor func setShellScriptPath(newValue: String?) {
        shellScriptPath = newValue
    }

    @MainActor func setPreferSampleRateMultiple(newValue: Bool) {
        userPreferSampleRateMultiples = newValue
    }
}
