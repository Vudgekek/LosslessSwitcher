//
//  SampleRateLabel.swift
//  LosslessSwitcher
//
//  Created by Vincent Neo on 23/6/25.
//

import AppKit
import SwiftUI

struct SampleRateLabel: View {
    @EnvironmentObject private var outputDevices: OutputDevices
    var compact = false

    var body: some View {
        let parts = SampleRateText.parts(sampleRateKHz: outputDevices.currentSampleRate, bitDepth: outputDevices.currentBitDepth)
        if compact {
            Image(nsImage: Self.renderCompactStatusBarImage(rate: parts.rate, bit: parts.bit, isFlashing: outputDevices.isFlashing))
        } else {
            Image(nsImage: Self.renderStatusBarImage(rate: parts.rate, bit: parts.bit, isFlashing: outputDevices.isFlashing))
        }
    }

    private static func renderStatusBarImage(rate: String, bit: String?, isFlashing: Bool) -> NSImage {
        let statusBarHeight: CGFloat = 22
        let bottomPadding: CGFloat = 3
        let rateFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let bitFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let textColor = isFlashing ? NSColor.systemGreen : NSColor.labelColor

        let attributed = NSMutableAttributedString(string: rate, attributes: [
            .font: rateFont,
            .foregroundColor: textColor
        ])

        if let bit {
            attributed.append(NSAttributedString(string: " ", attributes: [
                .font: rateFont,
                .foregroundColor: textColor
            ]))
            attributed.append(NSAttributedString(string: bit, attributes: [
                .font: bitFont,
                .foregroundColor: textColor
            ]))
        }

        let textSize = attributed.size()
        let image = NSImage(size: NSSize(width: ceil(textSize.width), height: statusBarHeight), flipped: false) { _ in
            attributed.draw(at: NSPoint(x: 0, y: bottomPadding))
            return true
        }
        image.isTemplate = !isFlashing
        return image
    }

    private static func renderCompactStatusBarImage(rate: String, bit: String?, isFlashing: Bool) -> NSImage {
        let statusBarHeight: CGFloat = 22
        let font = NSFont.systemFont(ofSize: 9, weight: .medium)
        let textColor = isFlashing ? NSColor.systemGreen : NSColor.labelColor
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]

        let rateAttr = NSAttributedString(string: rate, attributes: attrs)
        let rateSize = rateAttr.size()

        let bitAttr: NSAttributedString?
        let bitSize: NSSize
        if let bit {
            let cleanBit = bit.hasPrefix("/ ") ? String(bit.dropFirst(2)) : bit
            let attr = NSAttributedString(string: cleanBit, attributes: attrs)
            bitAttr = attr
            bitSize = attr.size()
        } else {
            bitAttr = nil
            bitSize = .zero
        }

        let maxWidth = ceil(max(rateSize.width, bitSize.width))
        let image = NSImage(size: NSSize(width: maxWidth, height: statusBarHeight), flipped: false) { _ in
            if let bitAttr {
                let totalHeight = rateSize.height + bitSize.height
                let startY = (statusBarHeight - totalHeight) / 2
                bitAttr.draw(at: NSPoint(x: 0, y: startY))
                rateAttr.draw(at: NSPoint(x: 0, y: startY + bitSize.height))
            } else {
                let startY = (statusBarHeight - rateSize.height) / 2
                rateAttr.draw(at: NSPoint(x: 0, y: startY))
            }
            return true
        }
        image.isTemplate = !isFlashing
        return image
    }
}
