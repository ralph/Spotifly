//
//  IntentValues.swift
//  Spotifly
//
//  What the actions in the Shortcuts app take and return.
//

import AppIntents

nonisolated enum MusicKind: String, AppEnum {
    case song, album, artist, playlist

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "intent.kind"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .song: "intent.kind.song",
        .album: "intent.kind.album",
        .artist: "intent.kind.artist",
        .playlist: "intent.kind.playlist",
    ]

    var searchKind: SearchKind {
        switch self {
        case .song: .tracks
        case .album: .albums
        case .artist: .artists
        case .playlist: .playlists
        }
    }
}

nonisolated enum PlaybackAction: String, AppEnum {
    case playPause, play, pause, next, previous

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "intent.control.action"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .playPause: "intent.control.play_pause",
        .play: "intent.control.play",
        .pause: "intent.control.pause",
        .next: "intent.control.next",
        .previous: "intent.control.previous",
    ]

    func command(isPlaying: Bool) -> ToolCommand {
        switch self {
        case .playPause: isPlaying ? .pause : .resume
        case .play: .resume
        case .pause: .pause
        case .next: .next
        case .previous: .previous
        }
    }
}

/// What an action found or what plays, for the next action of a shortcut.
struct MusicItem: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "intent.item"

    @Property(title: "intent.name")
    var name: String

    @Property(title: "intent.kind.artist")
    var artist: String?

    @Property(title: "intent.kind.album")
    var album: String?

    @Property(title: "intent.link")
    var link: URL?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: LocalizedStringResource(verbatim: name), subtitle: artist.map(LocalizedStringResource.init(verbatim:)))
    }

    init() {}

    private init(name: String, artist: String?, album: String?, uri: String) {
        self.name = name
        self.artist = artist
        self.album = album
        link = SpotifyURI.webURL(uri).flatMap(URL.init(string:))
    }

    init(_ match: ToolAnswer.Match) {
        self.init(name: match.name, artist: match.artist, album: match.album, uri: match.uri)
    }

    /// Nil until the track's metadata has loaded.
    init?(_ playback: ToolAnswer.Playback) {
        guard let name = playback.name else { return nil }
        self.init(name: name, artist: playback.artist, album: playback.album, uri: playback.uri)
    }
}

/// Why an action failed, in the user's language: the Shortcuts app shows an error's words only with
/// this conformance.
nonisolated struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let localizedStringResource: LocalizedStringResource

    static let nothingPlays = IntentFailure(localizedStringResource: "intent.error.nothing_plays")

    static func noMatch(_ name: String) -> IntentFailure {
        IntentFailure(localizedStringResource: "intent.error.no_match \(name)")
    }

    static func notALink(_ text: String) -> IntentFailure {
        IntentFailure(localizedStringResource: "intent.error.not_a_link \(text)")
    }
}

nonisolated extension IntentFailure {
    /// `name` is what was looked for.
    init(_ error: any Error, name: String) {
        self = switch error {
        case PlaybackRefusal.soloistNotSetUp: Self(localizedStringResource: "soloist.set_up_message")
        case PlaybackRefusal.noActiveDevice: Self(localizedStringResource: "intent.error.no_active_device")
        case PlaybackRefusal.volumeFixed: Self(localizedStringResource: "intent.error.volume_fixed")
        case let failure as ToolAnswer.Failure:
            switch failure.code {
            case ToolAnswer.Failure.notSignedIn.code: Self(localizedStringResource: "intent.error.not_signed_in")
            case "no_match": .noMatch(name)
            case "no_such_device": Self(localizedStringResource: "intent.error.no_such_device \(name)")
            default: Self(localizedStringResource: LocalizedStringResource(verbatim: failure.message))
            }
        // The app's own errors have the user's language already.
        default: Self(localizedStringResource: LocalizedStringResource(verbatim: error.localizedDescription))
        }
    }
}

private nonisolated extension LocalizedStringResource {
    /// Text that is not a key, such as a song's name, where App Intents takes only a resource.
    init(verbatim text: String) {
        self.init(String.LocalizationValue(stringLiteral: text))
    }
}
