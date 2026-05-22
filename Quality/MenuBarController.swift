//
//  MenuBarController.swift
//  LosslessSwitcher
//
//  Created by Vincent Neo on 18/6/25.
//

final class MenuBarController {
    let outputDevices: OutputDevices
    private var mrController: MediaRemoteController

    init() {
        let outputDevices = OutputDevices.shared
        self.outputDevices = outputDevices
        self.mrController = MediaRemoteController(outputDevices: outputDevices)
    }
}
