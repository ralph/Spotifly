//
//  PlayingQuality.swift
//  Spotifly
//
//  The quality a song really plays at, as Soloist reports it
//

import Foundation

/// `audio_quality` in Soloist's `playback_state`: what the playing song streams at, which can be
/// more than the setting asks for. Measured on 2026-12-22 with Soloist 2.1.1.4: a song Soloist
/// already holds in a higher quality, preloaded or cached, keeps it when the setting is lowered.
nonisolated struct PlayingQuality: Decodable, Equatable {
    /// `normal`, `high`, `very_high` and `lossless` were seen, and `unknown` while a song loads.
    let tier: String
    /// The source's bits per sample, for a lossless song that has loaded.
    let sourceBitDepth: Int?

    enum CodingKeys: String, CodingKey {
        case tier
        case sourceBitDepth = "source_bit_depth"
    }

    /// "Lossless · 24-bit" or "Very High (320 kbit/s)", and nil for a tier the app does not know.
    var title: String? {
        switch tier {
        case "low": AudioQuality.low.title
        case "normal": AudioQuality.normal.title
        case "high": AudioQuality.high.title
        case "very_high": AudioQuality.veryHigh.title
        case "lossless":
            if let sourceBitDepth {
                String(localized: "soloist.quality.lossless_bits \(sourceBitDepth)")
            } else {
                AudioQuality.lossless.title
            }
        default: nil
        }
    }
}

nonisolated extension AudioQuality {
    var title: String {
        switch self {
        case .automatic: String(localized: "soloist.quality.automatic")
        case .low: String(localized: "soloist.quality.low")
        case .normal: String(localized: "soloist.quality.normal")
        case .high: String(localized: "soloist.quality.high")
        case .veryHigh: String(localized: "soloist.quality.very_high")
        case .lossless: String(localized: "soloist.quality.lossless")
        }
    }
}
