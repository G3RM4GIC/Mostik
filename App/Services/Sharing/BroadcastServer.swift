import Foundation
import Network

/// A tiny web server on this device. People in the same Wi-Fi or on the phone's hotspot
/// scan a QR code and follow the translation in their browser, without installing anything.
///
/// Nothing leaves the local network. The address contains a random key,
/// so only people who received the code can open the page.
final class BroadcastServer: @unchecked Sendable {
    enum State: Equatable {
        case stopped
        case starting
        case running(URL)
        case failed(String)
    }

    /// Called on the main queue.
    var onStateChange: ((State) -> Void)?
    var onViewerCountChange: ((Int) -> Void)?

    private let queue = DispatchQueue(label: "mostik.broadcast")
    private var listener: NWListener?
    private var viewers: [ObjectIdentifier: NWConnection] = [:]
    private var key = ""
    private var latest = Data("{}".utf8)
    private var heartbeat: DispatchSourceTimer?
    private let title: String

    init(title: String) {
        self.title = title
    }

    // MARK: Control

    func start() {
        queue.async { self.startListening() }
    }

    func stop() {
        queue.async {
            self.stopListening()
            self.report(.stopped)
        }
    }

    /// Sends new content to every open page and keeps it for people who join later.
    func publish(_ json: Data) {
        queue.async {
            self.latest = json
            let event = Self.event(json)
            for viewer in self.viewers.values { self.send(event, to: viewer) }
        }
    }

    private func startListening() {
        guard listener == nil else { return }
        guard Self.localAddress() != nil else {
            report(.failed(String(localized: "Connect to a Wi-Fi network first, or turn on your personal hotspot.")))
            return
        }
        report(.starting)
        key = Self.makeKey()
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                self?.listenerChanged(state)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            report(.failed(error.localizedDescription))
        }
    }

    private func stopListening() {
        heartbeat?.cancel()
        heartbeat = nil
        listener?.cancel()
        listener = nil
        viewers.values.forEach { $0.cancel() }
        viewers.removeAll()
        reportViewers()
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port, let address = Self.localAddress(),
                  let url = URL(string: "http://\(address):\(port.rawValue)/\(key)")
            else {
                report(.failed(String(localized: "Connect to a Wi-Fi network first, or turn on your personal hotspot.")))
                return
            }
            startHeartbeat()
            report(.running(url))
        case .failed(let error):
            stopListening()
            report(.failed(error.localizedDescription))
        default:
            break
        }
    }

    // MARK: Requests

    private func accept(_ connection: NWConnection) {
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.remove(connection)
            default: break
            }
        }
        connection.start(queue: queue)
        receive(from: connection, collected: Data())
    }

    private func receive(from connection: NWConnection, collected: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var collected = collected
            if let data { collected.append(data) }
            if let end = collected.range(of: Data("\r\n\r\n".utf8)) {
                self.answer(collected[..<end.lowerBound], on: connection)
            } else if isComplete || error != nil || collected.count > 16_384 {
                connection.cancel()
            } else {
                self.receive(from: connection, collected: collected)
            }
        }
    }

    private func answer(_ header: Data, on connection: NWConnection) {
        let firstLine = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            respond(status: "405 Method Not Allowed", type: "text/plain", body: Data(), on: connection)
            return
        }
        let path = parts[1].split(separator: "?").first.map(String.init) ?? "/"
        switch path {
        case "/\(key)":
            respond(status: "200 OK", type: "text/html; charset=utf-8", body: Data(BroadcastPage.html(title: title).utf8), on: connection)
        case "/\(key)/events":
            openStream(on: connection)
        default:
            respond(status: "404 Not Found", type: "text/plain", body: Data("Not found".utf8), on: connection)
        }
    }

    private func respond(status: String, type: String, body: Data, on connection: NWConnection) {
        let header = """
        HTTP/1.1 \(status)\r
        Content-Type: \(type)\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        Referrer-Policy: no-referrer\r
        X-Content-Type-Options: nosniff\r
        Connection: close\r
        \r

        """
        connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    /// Keeps the connection open and pushes every change as a server-sent event.
    private func openStream(on connection: NWConnection) {
        let header = """
        HTTP/1.1 200 OK\r
        Content-Type: text/event-stream; charset=utf-8\r
        Cache-Control: no-store\r
        Connection: keep-alive\r
        X-Accel-Buffering: no\r
        \r

        """
        viewers[ObjectIdentifier(connection)] = connection
        reportViewers()
        send(Data(header.utf8) + Data("retry: 2000\n\n".utf8) + Self.event(latest), to: connection)
        watchForClosing(connection)
    }

    /// A browser sends nothing more on this connection, so any answer means that it was closed.
    private func watchForClosing(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            guard let self else { return }
            if isComplete || error != nil {
                connection.cancel()
                self.remove(connection)
            } else {
                self.watchForClosing(connection)
            }
        }
    }

    private func send(_ data: Data, to connection: NWConnection) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error != nil, let self else { return }
            connection.cancel()
            self.remove(connection)
        })
    }

    private func remove(_ connection: NWConnection) {
        guard viewers.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
        reportViewers()
    }

    /// A regular comment line keeps routers from closing quiet connections.
    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for viewer in self.viewers.values { self.send(Data(": keep-alive\n\n".utf8), to: viewer) }
        }
        timer.resume()
        heartbeat = timer
    }

    // MARK: Helpers

    private func report(_ state: State) {
        DispatchQueue.main.async { self.onStateChange?(state) }
    }

    private func reportViewers() {
        let count = viewers.count
        DispatchQueue.main.async { self.onViewerCountChange?(count) }
    }

    private static func event(_ json: Data) -> Data {
        Data("data: ".utf8) + json + Data("\n\n".utf8)
    }

    /// Ten random characters without look-alikes, so the address can also be typed.
    private static func makeKey() -> String {
        let characters = Array("abcdefghjkmnpqrstuvwxyz23456789")
        return String((0..<10).map { _ in characters.randomElement()! })
    }

    /// The device's address in the Wi-Fi (en0) or in its own hotspot (bridge100).
    static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }

        var found: [String: String] = [:]
        var pointer = list
        while let entry = pointer {
            defer { pointer = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
            )
            if result == 0 { found[name] = host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } }
        }
        if let wifi = found["en0"] { return wifi }
        return found.first { $0.key.hasPrefix("bridge") || $0.key.hasPrefix("en") }?.value
    }
}
