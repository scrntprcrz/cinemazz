import Foundation

enum PublicFilms {
    static let bunnyHash = "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c"

    static var sources: [StreamSource] {
        var magnet = URLComponents()
        magnet.scheme = "magnet"
        magnet.queryItems = [
            URLQueryItem(name: "xt", value: "urn:btih:\(bunnyHash)"),
            URLQueryItem(name: "dn", value: "Big Buck Bunny")
        ] + StreamSource.trackers.map { URLQueryItem(name: "tr", value: $0) }
        guard let peerOnly = magnet.url else { return [] }
        magnet.queryItems?.append(URLQueryItem(name: "ws", value: "https://webtorrent.io/torrents/"))
        var items = [
            StreamSource(id: "bunny-magnet", name: "Ver por magnet", description: "BitTorrent · 1080p · fuente web de apoyo", url: magnet.url),
            StreamSource(id: "bunny-peers", name: "Probar solo con pares", description: "BitTorrent · 1080p · depende del enjambre", url: peerOnly)
        ]
        if let text = MediaItem.sample.demoURL, let url = URL(string: text) {
            items.append(StreamSource(id: "bunny-https", name: "Ver por HTTPS", description: "MP4 · reproducción directa", url: url))
        }
        return items
    }
}
