import Foundation

struct PlaybackStallMonitor {
    private var lastActivity: TimeInterval?
    private var lastPosition = 0.0
    private var lastDownloaded: Int64 = 0
    private var started = false

    mutating func reset() { lastActivity = nil }

    mutating func stalled(now: TimeInterval, position: Double, downloaded: Int64,
                          playing: Bool, requested: Bool, active: Bool, completed: Bool) -> Bool {
        defer { lastPosition = position; lastDownloaded = downloaded }
        if lastActivity == nil { lastActivity = now }
        if !requested || !active || completed { lastActivity = now; return false }
        if downloaded > lastDownloaded { lastActivity = now }
        if playing && position > lastPosition + 0.02 { lastActivity = now; started = true }
        return now - (lastActivity ?? now) >= (started ? 60 : 45)
    }
}
