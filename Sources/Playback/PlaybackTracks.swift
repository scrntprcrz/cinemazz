import AVFoundation
import Combine
import Foundation
import VLCKit

@MainActor
final class PlaybackTracks: ObservableObject {
    struct Track: Identifiable, Equatable {
        let id: String
        let name: String
        let language: MediaLanguage?
        var forced = false
    }

    @Published private(set) var audio: [Track] = []
    @Published private(set) var embedded: [Track] = []
    @Published private(set) var audioID: String?
    @Published private(set) var subtitleID: String?
    @Published private(set) var external: SubtitleCandidate?
    @Published private(set) var delay = 0.0
    @Published private(set) var audioDelay = 0.0

    private var preferences = LanguagePreferences()
    private weak var item: AVPlayerItem?
    private weak var vlc: VLCMediaPlayer?
    private var audioGroup: AVMediaSelectionGroup?
    private var subtitleGroup: AVMediaSelectionGroup?
    private var options: [String: AVMediaSelectionOption] = [:]
    private var document: SubtitleDocument?
    private var sourceID = ""
    private var discovery: Task<Void, Never>?
    private var manualAudio = false
    private var manualSubtitles = false
    private var automaticAudioRank = Int.max
    private var automaticSubtitleRank = Int.max

    var canAdjust: Bool { external != nil || (vlc != nil && subtitleID != nil) }
    var canAdjustAudio: Bool { vlc != nil && audioID != nil }

    func configure(_ preferences: LanguagePreferences, sourceID: String) {
        self.preferences = preferences
        self.sourceID = sourceID
    }

    func bind(_ item: AVPlayerItem) {
        clearBackend()
        self.item = item
        discovery = Task { [weak self, weak item] in
            guard let item else { return }
            async let audio = try? item.asset.loadMediaSelectionGroup(for: .audible)
            async let subtitles = try? item.asset.loadMediaSelectionGroup(for: .legible)
            let (audible, legible) = await (audio, subtitles)
            guard let self, self.item === item, !Task.isCancelled else { return }
            self.audioGroup = audible
            self.subtitleGroup = legible
            self.audio = self.list(audible, prefix: "audio")
            self.embedded = self.list(legible, prefix: "sub")
            self.audioID = self.current(audible, prefix: "audio")
            self.subtitleID = self.current(legible, prefix: "sub")
            if self.external != nil { self.disableEmbedded() }
            self.autoselect()
        }
    }

    func bind(_ vlc: VLCMediaPlayer) {
        clearBackend()
        self.vlc = vlc
    }

    func refreshVLC() {
        guard let vlc else { return }
        let audioTracks = vlc.audioTracks
        let subtitleTracks = vlc.textTracks
        let currentAudio = ordered(audioTracks.map { track($0, prefix: "audio") }, preferences.audio)
        let currentSubtitles = ordered(subtitleTracks.map { track($0, prefix: "sub") }, preferences.subtitles)
        if audio != currentAudio { audio = currentAudio }
        if embedded != currentSubtitles { embedded = currentSubtitles }
        let playingAudio = audioTracks.first(where: \.isSelected).map { "audio:" + $0.trackId }
        let playingSub = subtitleTracks.first(where: \.isSelected).map { "sub:" + $0.trackId }
        if audioID != playingAudio { audioID = playingAudio }
        if external != nil {
            if playingSub != nil { vlc.deselectAllTextTracks() }
            if subtitleID != nil { subtitleID = nil }
        } else if subtitleID != playingSub {
            subtitleID = playingSub
            loadDelay()
        }
        autoselect()
    }

    func chooseAudio(_ track: Track) { selectAudio(track, manual: true) }

    func chooseSubtitle(_ track: Track) {
        manualSubtitles = true
        external = nil
        document = nil
        selectEmbedded(track)
    }

    func subtitlesOff() {
        manualSubtitles = true
        external = nil
        document = nil
        disableEmbedded()
        delay = 0
    }

    func useExternal(_ choice: SubtitleCandidate, document: SubtitleDocument) {
        manualSubtitles = true
        disableEmbedded()
        self.document = document
        external = choice
        loadDelay()
    }

    func text(at position: Double) -> String {
        document?.text(at: position, delay: delay) ?? ""
    }

    func setDelay(_ value: Double) {
        guard canAdjust, let key = offsetKey else { return }
        guard value.isFinite else { return }
        delay = min(120, max(-120, value))
        Diagnostics.event("subtitulos", "desfase \(delay) s")
        if external == nil { vlc?.currentVideoSubTitleDelay = Int(delay * 1_000_000) }
        var offsets = UserDefaults.standard.dictionary(forKey: "subtitleDelays") as? [String: Double] ?? [:]
        if delay == 0 {
            offsets.removeValue(forKey: key)
        } else {
            if offsets.count >= 120, offsets[key] == nil, let first = offsets.keys.sorted().first {
                offsets.removeValue(forKey: first)
            }
            offsets[key] = delay
        }
        UserDefaults.standard.set(offsets, forKey: "subtitleDelays")
    }

    func setAudioDelay(_ value: Double) {
        guard canAdjustAudio, let vlc, value.isFinite else { return }
        let adjusted = min(10, max(-10, value))
        vlc.currentAudioPlaybackDelay = Int((adjusted * 1_000_000).rounded())
        audioDelay = Double(vlc.currentAudioPlaybackDelay) / 1_000_000
        Diagnostics.event("audio", "desfase \(audioDelay) s")
    }

    func stop() { clearBackend() }

    private var offsetKey: String? {
        (external?.id ?? subtitleID).map { sourceID + "|" + $0 }
    }

    private func loadDelay() {
        let offsets = UserDefaults.standard.dictionary(forKey: "subtitleDelays") as? [String: Double] ?? [:]
        let value = offsetKey.flatMap { offsets[$0] } ?? 0
        delay = canAdjust && value.isFinite ? min(120, max(-120, value)) : 0
        if external == nil { vlc?.currentVideoSubTitleDelay = Int(delay * 1_000_000) }
    }

    private func clearBackend() {
        discovery?.cancel()
        item = nil
        vlc = nil
        audioGroup = nil
        subtitleGroup = nil
        options = [:]
        audio = []
        embedded = []
        audioID = nil
        audioDelay = 0
        subtitleID = nil
        automaticAudioRank = Int.max
        automaticSubtitleRank = Int.max
    }

    private func list(_ group: AVMediaSelectionGroup?, prefix: String) -> [Track] {
        let values = (group?.options ?? []).enumerated().map { index, option in
            let id = "\(prefix):\(index)"
            options[id] = option
            let language = MediaLanguage.infer(code: option.extendedLanguageTag ?? option.locale?.identifier, title: option.displayName)
            let name = option.displayName
            return Track(id: id, name: name, language: language, forced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles))
        }
        return ordered(values, prefix == "audio" ? preferences.audio : preferences.subtitles)
    }

    private func current(_ group: AVMediaSelectionGroup?, prefix: String) -> String? {
        guard let group, let option = item?.currentMediaSelection.selectedMediaOption(in: group),
              let index = group.options.firstIndex(of: option) else { return nil }
        return "\(prefix):\(index)"
    }

    private func track(_ value: VLCMediaPlayer.Track, prefix: String) -> Track {
        let language = MediaLanguage.infer(code: value.language, title: value.trackName)
        let name = value.trackName.isEmpty ? value.trackDescription ?? language?.label ?? "Pista" : value.trackName
        let channels = value.audio?.channelsNumber ?? 0
        let display = prefix == "audio" && channels > 0 ? "\(name) · \(channels) canales" : name
        return Track(id: prefix + ":" + value.trackId, name: display, language: language,
                     forced: name.localizedCaseInsensitiveContains("forced") || name.localizedCaseInsensitiveContains("forzad"))
    }

    private func ordered(_ values: [Track], _ order: [MediaLanguage]) -> [Track] {
        values.enumerated().sorted {
            ($0.element.language?.rank(in: order) ?? 100, $0.offset) < ($1.element.language?.rank(in: order) ?? 100, $1.offset)
        }.map(\.element)
    }

    private func autoselect() {
        if !manualAudio, let best = audio.first(where: { $0.language != nil }),
           let rank = best.language?.rank(in: preferences.audio), rank < automaticAudioRank {
            automaticAudioRank = rank
            selectAudio(best, manual: false)
        }
        if !manualSubtitles, external == nil, let best = embedded.first(where: { $0.language != nil && !$0.forced }),
           let rank = best.language?.rank(in: preferences.subtitles), rank < automaticSubtitleRank {
            automaticSubtitleRank = rank
            selectEmbedded(best)
        }
    }

    private func selectAudio(_ track: Track, manual: Bool) {
        if manual { manualAudio = true }
        if let item, let audioGroup, let option = options[track.id] {
            item.select(option, in: audioGroup)
        } else if let option = vlc?.audioTracks.first(where: { "audio:" + $0.trackId == track.id }) {
            option.isSelectedExclusively = true
        }
        audioID = track.id
        Diagnostics.event("audio", "pista \(track.language?.label ?? track.name) · \(manual ? "selección manual" : "preferencias")")
    }

    private func selectEmbedded(_ track: Track) {
        if let item, let subtitleGroup, let option = options[track.id] {
            item.select(option, in: subtitleGroup)
        } else if let option = vlc?.textTracks.first(where: { "sub:" + $0.trackId == track.id }) {
            vlc?.selectTextTracks([option])
        }
        subtitleID = track.id
        loadDelay()
    }

    private func disableEmbedded() {
        if let item, let subtitleGroup { item.select(nil, in: subtitleGroup) }
        vlc?.deselectAllTextTracks()
        subtitleID = nil
    }
}
