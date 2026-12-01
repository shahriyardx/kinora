import Foundation
import MediaPlayer
import Combine

/// Hooks Kinora into the system: keyboard media keys, Control Center and the lock screen "Now Playing" widget.
@MainActor
final class MediaSession {
    private let app: AppModel
    private var bag = Set<AnyCancellable>()
    private var lastPush = 0.0

    init(app: AppModel) {
        self.app = app
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak app] _ in app?.player.setFlag("pause", false); return .success }
        c.pauseCommand.addTarget { [weak app] _ in app?.player.setFlag("pause", true); return .success }
        c.togglePlayPauseCommand.addTarget { [weak app] _ in app?.player.togglePause(); return .success }
        c.nextTrackCommand.addTarget { [weak app] _ in app?.playNext(); return .success }
        c.previousTrackCommand.addTarget { [weak app] _ in app?.playPrevious(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak app] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { app?.player.seek(to: e.positionTime) }
            return .success
        }
        let p = app.player
        Publishers.CombineLatest4(p.$paused, p.$duration, app.$queueIndex, app.$nowPlaying.map { $0?.path })
            .sink { [weak self] _ in DispatchQueue.main.async { self?.push() } }.store(in: &bag)
        p.$position.sink { [weak self] t in
            guard let self, abs(t - self.lastPush) > 5 else { return }
            self.push()
        }.store(in: &bag)
    }

    private func push() {
        let center = MPNowPlayingInfoCenter.default()
        guard app.nowPlaying != nil else { center.nowPlayingInfo = nil; center.playbackState = .stopped; return }
        let p = app.player
        lastPush = p.position
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: app.currentTitle.map { t in app.currentItem.map { AppModel.label(t, $0) } ?? t.name } ?? app.currentEntry?.name ?? "Kinora",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: p.position,
            MPNowPlayingInfoPropertyPlaybackRate: p.paused ? 0.0 : p.speed,
        ]
        if p.duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = p.duration }
        center.nowPlayingInfo = info
        center.playbackState = p.paused ? .paused : .playing
    }
}
