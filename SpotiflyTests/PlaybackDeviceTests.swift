//
//  PlaybackDeviceTests.swift
//  SpotiflyTests
//
//  How this Mac's session registers on Spotify Connect, and where a play goes.
//

import Foundation
@testable import Spotifly
import Testing

struct HiddenDeviceTests {
    /// As the web player registers when it cannot play: Soloist plays for this Mac. Measured on
    /// 2026-09-29: a device registered this way got the cluster back, and the cluster did not
    /// list it.
    @Test func `this Mac's session registers hidden, and not as a player`() async {
        let deviceId = "spotifly_test"
        let controller = SpircController(
            deviceInfo: DeviceInfo(deviceId: deviceId, deviceName: "Spotifly"),
            dealerConnection: DealerConnection(endpoint: "127.0.0.1:1", credentials: spotifyCredentials(), spclientHost: "", deviceId: deviceId),
        )
        let device = await controller.buildDevice().deviceInfo

        #expect(!device.canPlay)
        #expect(!device.capabilities.canBePlayer)
        #expect(device.capabilities.hidden)
    }
}

/// One at a time: they share the player.
@MainActor
@Suite(.serialized)
struct PlaybackDeviceTests {
    private let model = PlaybackViewModel.shared

    /// Until Soloist is ready, the device that plays takes a play, so a phone still plays while
    /// Soloist starts, or before it is set up.
    @Test func `with Soloist not ready, a play goes to the active device`() throws {
        #expect(try model.playbackDevice(activeDeviceId: "phone", soloistIsSetUp: true, soloistReadyId: nil) == "phone")
        #expect(try model.playbackDevice(activeDeviceId: "phone", soloistIsSetUp: false, soloistReadyId: nil) == "phone")
    }

    @Test func `with nothing active and Soloist not set up, the play asks for Soloist`() {
        model.needsSoloist = false
        defer { model.needsSoloist = false }

        #expect(throws: PlaybackRefusal.soloistNotSetUp) {
            try model.playbackDevice(activeDeviceId: nil, soloistIsSetUp: false, soloistReadyId: nil)
        }
        #expect(!model.needsSoloist, "Only the window's own controls open the alert")
        model.show(.soloistNotSetUp)
        #expect(model.needsSoloist)
    }

    /// Unlike a play, the volume never goes on to Soloist.
    @Test func `with nothing active there is no volume to set`() async {
        await #expect(throws: PlaybackRefusal.noActiveDevice) {
            try await model.setVolume(percent: 40)
        }
    }

    /// Also when it reports the volume again that it had before the drag.
    @Test func `a dragged volume shows until the device reports one`() async throws {
        defer { PlayerModel.shared.apply(PlayerSnapshot()) }
        func report(_ percent: Int) async throws {
            let phone = Device(id: "phone", name: "Phone", type: "smartphone", isActive: true, isRestricted: false, volumePercent: percent)
            PlayerModel.shared.apply(PlayerSnapshot(devices: [phone], activeDeviceId: "phone", clusterRevision: percent))
            // The view model hears of it a moment later.
            try await Task.sleep(for: .milliseconds(100))
        }

        try await report(40)
        model.setVolumeFromSlider(0.5)
        #expect(model.sliderVolume == 0.5)
        // Of a step before, on its way while the drag went on.
        try await report(45)
        #expect(model.sliderVolume == 0.5)
        try await report(50)
        try await report(40)
        #expect(model.sliderVolume == 0.4)
    }
}
