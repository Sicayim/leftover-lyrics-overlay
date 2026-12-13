import AppKit
import CryptoKit
import Network

/// Optional: reads playback from your Spotify account via the Web API (PKCE login, your own Client ID).
@MainActor
final class SpotifyWebSource: ObservableObject {
    static let port: UInt16 = 8974
    static let redirectURI = "http://127.0.0.1:8974/callback"
    private static let refreshKey = "spotifyRefreshToken"

    @Published var loggedIn = false
    @Published var status = "Not logged in"
    var clientID = ""

    private var accessToken: String?
    private var expiry = Date.distantPast
    private var refreshToken: String? {
        didSet { UserDefaults.standard.set(refreshToken, forKey: Self.refreshKey) }
    }
    private var verifier = ""
    private var server: OAuthCallbackServer?
    private var backoffUntil = Date.distantPast
    private var last = PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "")

    init() {
        refreshToken = UserDefaults.standard.string(forKey: Self.refreshKey)
        loggedIn = refreshToken != nil
        if loggedIn { status = "Logged in" }
    }

    func login() {
        let id = clientID.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { status = "Paste your Client ID first"; return }
        verifier = Self.randomString(64)
        let challenge = Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        server?.stop()
        let srv = OAuthCallbackServer()
        do {
            try srv.start(port: Self.port) { [weak self] code in
                Task { @MainActor in await self?.finishLogin(code: code) }
            }
        } catch {
            status = "Couldn't start login listener: \(error.localizedDescription)"; return
        }
        server = srv
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: id),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: "user-read-currently-playing user-read-playback-state"),
        ]
        if let url = c.url { NSWorkspace.shared.open(url) }
        status = "Finish logging in in your browser…"
    }

    private func finishLogin(code: String?) async {
        server = nil
        guard let code else { status = "Login was cancelled"; return }
        do {
            let t = try await tokenRequest([
                "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirectURI,
                "client_id": clientID.trimmingCharacters(in: .whitespaces), "code_verifier": verifier,
            ])
            apply(t); loggedIn = true; status = "Logged in"
        } catch {
            status = "Login failed: \(error.localizedDescription)"
        }
    }

    func logout() {
        accessToken = nil; refreshToken = nil; loggedIn = false; status = "Not logged in"
    }

    private struct TokenResponse: Decodable { let access_token: String; let expires_in: Int; let refresh_token: String? }

    private func apply(_ t: TokenResponse) {
        accessToken = t.access_token
        expiry = Date().addingTimeInterval(Double(t.expires_in) - 60)
        if let r = t.refresh_token { refreshToken = r }
    }

    private func tokenRequest(_ params: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.form(params).data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw NSError(domain: "Spotify", code: code,
                          userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? "HTTP \(code)"])
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private func validToken() async -> String? {
        if let a = accessToken, Date() < expiry { return a }
        guard let r = refreshToken, !clientID.isEmpty else { return nil }
        do {
            apply(try await tokenRequest(["grant_type": "refresh_token", "refresh_token": r,
                                          "client_id": clientID.trimmingCharacters(in: .whitespaces)]))
            return accessToken
        } catch {
            if (error as NSError).code == 400 { logout(); status = "Session expired, please log in again" }
            return nil
        }
    }

    private struct CurrentlyPlaying: Decodable {
        let is_playing: Bool
        let progress_ms: Int?
        let item: Item?
        struct Item: Decodable { let id: String?; let name: String; let duration_ms: Int; let artists: [Artist]?; let album: Album? }
        struct Artist: Decodable { let name: String }
        struct Album: Decodable { let name: String }
    }

    func poll() async -> PlaybackSnapshot {
        guard loggedIn else {
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Log in to Spotify in Settings › Spotify")
        }
        if Date() < backoffUntil { return last }
        guard let token = await validToken() else {
            return PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: status)
        }
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let t0 = Date()
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let rtt = Date().timeIntervalSince(t0)
            let http = resp as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200:
                let cp = try JSONDecoder().decode(CurrentlyPlaying.self, from: data)
                guard let it = cp.item else {
                    last = PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Nothing playing (or a podcast/ad)")
                    return last
                }
                let track = TrackInfo(id: it.id ?? it.name, title: it.name, artist: it.artists?.first?.name ?? "",
                                      album: it.album?.name ?? "", durationMs: Double(it.duration_ms))
                let pos = Double(cp.progress_ms ?? 0) / 1000 + (cp.is_playing ? rtt / 2 : 0)
                last = PlaybackSnapshot(track: track, isPlaying: cp.is_playing, position: pos, status: "Connected to your Spotify account")
            case 204:
                last = PlaybackSnapshot(track: nil, isPlaying: false, position: 0, status: "Nothing playing on your account")
            case 401:
                accessToken = nil
            case 429:
                let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "5") ?? 5
                backoffUntil = Date().addingTimeInterval(wait)
            case 403:
                last = PlaybackSnapshot(track: nil, isPlaying: false, position: 0,
                                        status: "Spotify refused access (403). Developer apps need a Premium account, and your account must be added under User Management in the dashboard.")
            default: break
            }
        } catch {
            last.status = "Network error: \(error.localizedDescription)"
        }
        return last
    }

    private static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    private static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func form(_ p: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return p.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&")
    }
}

/// Tiny local HTTP listener that catches Spotify's login redirect.
final class OAuthCallbackServer: @unchecked Sendable {
    private var listener: NWListener?

    func start(port: UInt16, onCode: @escaping (String?) -> Void) throws {
        let l = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)
        l.newConnectionHandler = { [weak self] conn in
            conn.start(queue: .main)
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let parts = (req.components(separatedBy: "\r\n").first ?? "").split(separator: " ")
                let path = parts.count > 1 ? String(parts[1]) : ""
                let comps = URLComponents(string: "http://127.0.0.1" + path)
                let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value
                let ok = code != nil
                let body = """
                <html><body style="font-family:-apple-system;background:#0b0b0f;color:#fff;text-align:center;padding-top:90px">
                <h2 style="text-shadow:0 0 18px #fff">\(ok ? "Connected to Spotify ✓" : "Login didn't finish")</h2>
                <p style="opacity:.7">You can close this tab and go back to Lyrics Overlay.</p></body></html>
                """
                let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                if path.hasPrefix("/callback") {
                    onCode(code)
                    self?.stop()
                }
            }
        }
        l.start(queue: .main)
        listener = l
    }

    func stop() { listener?.cancel(); listener = nil }
}
