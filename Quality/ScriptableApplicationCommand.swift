//
//  ScriptableApplicationCommand.swift
//  LosslessSwitcher
//
//  Created by Vincent Neo on 6/12/23.
//

import Cocoa

class ScriptableApplicationCommand: NSScriptCommand {
    
    override func performDefaultImplementation() -> Any? {
        guard let sampleRate = OutputDevices.shared.currentSampleRate else {
            return -1
        }
        return Int(sampleRate * 1000)
    }
}
