import AVFoundation
import SmartTubeIOSCore

// MARK: - Audio Track Selection (thin wrapper — logic lives in AudioTrackManager)

extension PlaybackViewModel {

    public func selectAudioTrack(_ track: AudioTrack?) {
        audioManager.selectAudioTrack(track)
    }

    /// Re-applies a live Settings change to `preferredAudioLanguage` for the
    /// already-loaded video without overwriting the persisted preference.
    func reapplyAudioPreferenceIfChanged(from previous: String?) {
        guard previous != settings.preferredAudioLanguage else { return }
        guard !availableAudioTracks.isEmpty else { return }
        let preferred = settings.preferredAudioLanguage
        guard
            let match = AudioTrackManager.preferredTrack(
                from: availableAudioTracks, preferred: preferred, deviceLanguages: Locale.preferredLanguages)
        else { return }
        if selectedAudioTrack?.id == match.id { return }
        audioManager.selectAudioTrack(match, persistPreference: false)
    }
}
