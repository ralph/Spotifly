//
//  VolumeNormalization.swift
//  Spotifly
//
//  Whether Soloist brings songs to one loudness, and to which
//

import Foundation

/// Soloist's `--volume-normalization`, by its own names, without `auto`: that keeps whatever was
/// chosen last, which the app would have no way to show.
nonisolated enum VolumeNormalization: String, CaseIterable {
    case off
    case quiet
    case normal
    case loud

    static let key = "soloistVolumeNormalization"

    /// The stored choice, and `normal`, Spotify's own default, before there is one.
    static var stored: VolumeNormalization {
        UserDefaults.standard.string(forKey: key).flatMap(VolumeNormalization.init) ?? .normal
    }

    var title: String {
        switch self {
        case .off: String(localized: "soloist.normalization.off")
        case .quiet: String(localized: "soloist.normalization.quiet")
        case .normal: String(localized: "soloist.normalization.normal")
        case .loud: String(localized: "soloist.normalization.loud")
        }
    }
}
