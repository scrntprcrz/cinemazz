import AVFoundation
import Combine
import Foundation
import UIKit
import VLCKit

@MainActor
final class PlaybackModel: ObservableObject {
    @Published private(set) var avPlayer: AVPlayer?
    @Published private(set) var vlcPlayer: VLCMediaPlayer?
    @Published private(set) var files: [TorrentFile] = []
    @Published private(set) var torrentStatus = TorrentStatus()
    @Published private(set) var title = "Preparando reproducción"
    @Published private(set) var error: String?
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var seekableEnd = 0.0
    @Published private(set) var playing = false
    @Published private(set) var waiting = false
    @Published private(set) var completed = false

    private var source: StreamSource?
    private var selectedFile: TorrentFile?
    private weak var tracks: PlaybackTracks?
    private var fingerprint: VideoFingerprint?
    private var torrent: TorrentSession?
    private var server: TorrentHTTPServer?
    private var playbackURL: URL?
    private var statsTask: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var didLogPlayback = false
    private var didLogSwarm = false
    private var intendsToPlay = false
    private var furthestPlayed = 0.0
    private var stallMonitor = PlaybackStallMonitor()
    private var sceneActive = true
    private var loggedOutput = false

    var hasPlayer: Bool { avPlayer != nil || vlcPlayer != nil }

    func open(_ source: StreamSource, tracks: PlaybackTracks) async {
        guard self.source == nil else { return }
        self.source = source
        self.tracks = tracks
        Diagnostics.event("player", "abrir \(source.isTorrent ? "magnet" : "HTTPS") · índice \(source.fileIndex.map(String.init) ?? "automático")")
        do {
            guard let url = source.url, source.isPlayable else { throw TorrentError.invalidMagnet }
            if source.isTorrent {
                title = "Buscando metadatos del magnet"
                let session = TorrentSession()
                torrent = session
                statsTask = Task { [weak self] in
                    while !Task.isCancelled {
                        if let status = try? await session.status() { self?.torrentStatus = status }
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
                let available = try await session.open(magnet: url).filter(\.isVideo)
                guard !available.isEmpty else { throw TorrentError.noVideo }
                Diagnostics.event("player", "metadatos: \(available.count) archivos de video")
                if let wanted = source.fileIndex, let chosen = available.first(where: { $0.index == wanted }) {
                    await select(chosen)
                } else if available.count == 1, let only = available.first {
                    await select(only)
                } else {
                    files = available.sorted { $0.size > $1.size }
                }
            } else {
                playbackURL = url
                startPlayer(url, preferVLC: ["mkv", "avi", "webm", "ts", "m2ts"].contains(url.pathExtension.lowercased()))
            }
        } catch {
            releaseTorrent()
            if !Task.isCancelled {
                self.error = error.localizedDescription
                let detail = error as NSError
                Diagnostics.event("player", "falló \(detail.domain):\(detail.code)")
            }
        }
    }

    func select(_ file: TorrentFile) async {
        guard let torrent, playbackURL == nil else { return }
        files = []
        title = "Descargando el búfer inicial"
        do {
            try await torrent.prepare(file: file)
            try Task.checkCancellation()
            let bridge = try TorrentHTTPServer(session: torrent, file: file)
            server = bridge
            let url = try await bridge.start()
            try Task.checkCancellation()
            playbackURL = url
            selectedFile = file
            torrentStatus = try await torrent.status()
            Diagnostics.event("player", "búfer inicial \(torrentStatus.contiguous)/\(file.size) B · \(torrentStatus.peers) pares")
            startPlayer(url, preferVLC: !["mp4", "m4v", "mov"].contains(file.suffix))
        } catch {
            releaseTorrent()
            if !Task.isCancelled {
                self.error = error.localizedDescription
                let detail = error as NSError
                Diagnostics.event("player", "falló \(detail.domain):\(detail.code)")
            }
        }
    }

    private func startPlayer(_ url: URL, preferVLC: Bool) {
        intendsToPlay = true
        stallMonitor.reset()
        if preferVLC {
            startVLC(url)
        } else {
            let item = AVPlayerItem(url: url)
            item.preferredForwardBufferDuration = 12
            let player = AVPlayer(playerItem: item)
            avPlayer = player
            tracks?.bind(item)
            player.play()
        }
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.sample()
                try? await Task.sleep(for: .milliseconds(180))
            }
        }
    }

    private func startVLC(_ url: URL) {
        stallMonitor.reset()
        avPlayer?.pause()
        avPlayer = nil
        let player = VLCMediaPlayer()
        guard let media = VLCMedia(url: url) else {
            error = "El reproductor no pudo abrir esta fuente."
            return
        }
        media.addOption(":network-caching=1200")
        player.media = media
        vlcPlayer = player
        tracks?.bind(player)
        player.play()
    }

    func togglePlay() {
        if completed {
            completed = false
            seek(to: 0)
            intendsToPlay = true
        } else {
            intendsToPlay.toggle()
        }
        applyPlayIntent()
    }

    func seek(to requested: Double) {
        guard requested.isFinite, duration > 0 else { return }
        let limit = torrent == nil ? duration : min(duration, max(position, seekableEnd))
        let time = max(0, min(requested, limit))
        if let avPlayer {
            avPlayer.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        } else if let player = vlcPlayer, player.isSeekable {
            player.time = VLCTime(int: Int32(min(time * 1_000, Double(Int32.max))))
        } else {
            return
        }
        position = time
        Diagnostics.event("player", "barra a \(WatchRecord.timestamp(time))")
    }

    private func applyPlayIntent() {
        if let avPlayer {
            if intendsToPlay { avPlayer.play() } else { avPlayer.pause() }
        }
        if let vlcPlayer {
            if intendsToPlay { vlcPlayer.play() } else { vlcPlayer.pause() }
        }
    }

    private func sample() {
        let previous = position
        if let avPlayer, let item = avPlayer.currentItem {
            if item.status == .failed {
                let failure = item.error as NSError?
                Diagnostics.event("player", "AVPlayer falló \(failure?.domain ?? "AVFoundation"):\(failure?.code ?? 0), usando VLC")
                if let playbackURL { startVLC(playbackURL) }
                return
            }
            let now = avPlayer.currentTime().seconds
            position = now.isFinite ? max(0, now) : 0
            duration = item.duration.seconds.isFinite ? max(0, item.duration.seconds) : 0
            playing = avPlayer.timeControlStatus == .playing
            waiting = intendsToPlay && avPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate
            let loadedEnd = item.loadedTimeRanges
                .map(\.timeRangeValue)
                .filter { $0.start.seconds <= position + 0.25 && $0.end.seconds >= position - 0.25 }
                .map { $0.end.seconds }.filter(\.isFinite).min() ?? position
            seekableEnd = torrent == nil || torrentStatus.progress == 1 ? duration : max(position, loadedEnd - 0.5)
        } else if let vlcPlayer {
            tracks?.refreshVLC()
            if vlcPlayer.state == .error {
                if error == nil { Diagnostics.event("player", "VLC no abrió el archivo") }
                error = "El reproductor no pudo abrir esta fuente."
                waiting = false
                watcher?.cancel()
                return
            }
            playing = vlcPlayer.isPlaying
            position = max(0, Double(vlcPlayer.time.intValue) / 1_000)
            let length = Double(vlcPlayer.media?.length.intValue ?? 0) / 1_000
            if length > 0 { duration = length }
            waiting = intendsToPlay && vlcPlayer.state == .opening
            seekableEnd = torrent == nil || torrentStatus.progress == 1 ? duration : furthestPlayed
        }
        if playing { furthestPlayed = max(furthestPlayed, position) }
        if previous > 5, duration > 0, !playing, previous >= duration - 1.5,
           avPlayer != nil || vlcPlayer?.state == .stopped {
            completed = true
            intendsToPlay = false
            position = duration
        }
        if !didLogSwarm, torrentStatus.peerBytes > 0 {
            didLogSwarm = true
            Diagnostics.event("player", "P2P \(torrentStatus.peerBytes) B · \(torrentStatus.peers) pares")
        }
        if !didLogPlayback, position > 2, duration > 0 {
            didLogPlayback = true
            Diagnostics.event("player", "\(avPlayer != nil ? "AVPlayer" : "VLC") reproduciendo · \(Int(duration)) s totales · \(torrentStatus.verified)/\(torrentStatus.total) B · \(torrentStatus.peers) pares")
        }
        if !loggedOutput, playing, position > 12 {
            loggedOutput = true
            if let stats = vlcPlayer?.media?.statistics {
                Diagnostics.event("salida", "VLC · \(stats.displayedPictures) cuadros mostrados · \(stats.playedAudioBuffers) buffers de audio")
            } else if let item = avPlayer?.currentItem {
                Diagnostics.event("salida", "AVPlayer · video \(Int(item.presentationSize.width))×\(Int(item.presentationSize.height)) · reloj \(WatchRecord.timestamp(position))")
            }
        }
        let downloaded = torrentStatus.peerBytes + torrentStatus.webSeedBytes + torrentStatus.verified
        if stallMonitor.stalled(now: ProcessInfo.processInfo.systemUptime, position: position, downloaded: downloaded,
                                playing: playing, requested: intendsToPlay, active: sceneActive, completed: completed) {
            Diagnostics.event("player", "sin progreso de video ni descarga · inicio 45 s / reproducción 60 s")
            error = "Esta fuente dejó de avanzar y de recibir datos."
            playing = false
            waiting = false
            watcher?.cancel()
        }
    }

    func subtitleFingerprint() async -> VideoFingerprint {
        if let fingerprint, fingerprint.hash != nil { return fingerprint }
        let release = source?.release
        var identity = VideoFingerprint(name: selectedFile?.name ?? release?.filename ?? release?.name,
                                        size: selectedFile?.size ?? release?.bytes,
                                        hash: VideoFingerprint.validHash(release?.videoHash))
        if identity.hash == nil {
            if let torrent, let file = selectedFile {
                identity.hash = await VideoFingerprintReader.torrent(torrent, size: file.size)
            } else if let url = playbackURL, url.scheme == "https",
                      ["mp4", "mov", "m4v", "mkv", "webm", "avi"].contains(url.pathExtension.lowercased()) {
                if let actual = await VideoFingerprintReader.remote(url) { identity = actual }
                else if identity.name == nil { identity.name = url.lastPathComponent }
            }
        }
        fingerprint = identity
        return identity
    }

    func setSceneActive(_ active: Bool) {
        sceneActive = active
        stallMonitor.reset()
    }

    func stop() {
        tracks?.stop()
        watcher?.cancel()
        statsTask?.cancel()
        avPlayer?.pause()
        avPlayer?.replaceCurrentItem(with: nil)
        vlcPlayer?.stop()
        vlcPlayer?.drawable = nil
        avPlayer = nil
        vlcPlayer = nil
        releaseTorrent()
    }

    private func releaseTorrent() {
        statsTask?.cancel()
        statsTask = nil
        server?.stop()
        server = nil
        if let torrent {
            self.torrent = nil
            Task { await torrent.close() }
        }
    }
}
