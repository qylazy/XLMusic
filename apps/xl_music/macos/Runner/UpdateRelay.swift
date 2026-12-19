import Foundation
import Network

/// Sparkle 2 accepts only HTTP(S) feeds. Serve one in-memory appcast and one
/// fixed attachment on an ephemeral, loopback-only listener. Never interpolate
/// the signed GitHub URL into Sparkle's diagnostics, archives or preferences.
final class UpdateRelay {
  let release: UpdateRelease
  private let listener: NWListener
  private let configuration: URLSessionConfiguration
  private var token: String?
  private let prefix = UUID().uuidString
  private var clients: [ObjectIdentifier: NWConnection] = [:]
  private var started: ((Bool) -> Void)?
  private var transfer: UpdateTransfer?
  private var stopped = false
  private(set) var feedURL: URL?
  private(set) var archiveURL: URL?

  init(_ release: UpdateRelease, token: String? = nil, configuration: URLSessionConfiguration = .ephemeral) throws {
    guard release.requiresCredential == (token != nil), token?.isEmpty != true
    else { throw UpdateInstaller.Failure.credential }
    self.release = release
    self.configuration = configuration
    self.token = token
    let parameters = NWParameters.tcp
    parameters.requiredInterfaceType = .loopback
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    listener = try NWListener(using: parameters)
  }

  func start(_ completion: @escaping (Bool) -> Void) {
    started = completion
    listener.newConnectionHandler = { [weak self] connection in
      guard let self, !self.stopped else { return connection.cancel() }
      self.accept(connection)
    }
    listener.stateUpdateHandler = { [weak self] state in
      guard let self, !self.stopped else { return }
      switch state {
      case .ready:
        guard let port = self.listener.port,
              let base = URL(string: "http://127.0.0.1:\(port.rawValue)/\(self.prefix)/")
        else { return self.stop() }
        self.feedURL = base.appendingPathComponent("appcast.xml")
        self.archiveURL = base.appendingPathComponent(self.release.filename)
        let callback = self.started
        self.started = nil
        callback?(true)
      case .failed, .cancelled:
        self.stop()
      default: break
      }
    }
    listener.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      if self?.started != nil { self?.stop() }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1800) { [weak self] in self?.stop() }
  }

  func stop() {
    guard !stopped else { return }
    stopped = true
    listener.cancel()
    for client in clients.values { client.cancel() }
    clients.removeAll()
    transfer?.stop()
    transfer = nil
    token = nil
    feedURL = nil
    archiveURL = nil
    let callback = started
    started = nil
    callback?(false)
  }

  deinit { stop() }

  private func accept(_ connection: NWConnection) {
    guard clients.count < 4,
          case .hostPort(.ipv4(let host), _) = connection.endpoint,
          host == .loopback
    else { return connection.cancel() }
    let id = ObjectIdentifier(connection)
    clients[id] = connection
    connection.start(queue: .main)
    receive(connection, buffer: Data())
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
      if let connection, self?.clients[id] === connection {
        self?.clients.removeValue(forKey: id)
        connection.cancel()
      }
    }
  }

  private func receive(_ connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 8192 - buffer.count) {
      [weak self] data, _, complete, error in
      let id = ObjectIdentifier(connection)
      guard let self, self.clients[id] === connection else { return connection.cancel() }
      guard let data, !data.isEmpty, error == nil else {
        self.clients.removeValue(forKey: id)
        return connection.cancel()
      }
      let request = buffer + data
      if !complete && request.count < 8192 && request.range(of: Data("\r\n\r\n".utf8)) == nil {
        return self.receive(connection, buffer: request)
      }
      self.clients.removeValue(forKey: id)
      self.respond(connection, request: request)
    }
  }

  private func respond(_ connection: NWConnection, request: Data) {
    guard let feedURL, let archiveURL,
          let headers = String(data: request, encoding: .ascii)?.components(separatedBy: "\r\n"),
          let line = headers.first, let port = feedURL.port,
          headers.filter({ $0.lowercased().hasPrefix("host:") }).map({ $0.lowercased() })
            == ["host: 127.0.0.1:\(port)"]
    else { return connection.cancel() }
    if line == "GET \(feedURL.path) HTTP/1.1" {
      let data = release.appcast(archive: archiveURL)
      let header = Self.headers(type: "application/rss+xml", length: data.count)
      connection.send(content: header + data, completion: .contentProcessed { _ in connection.cancel() })
    } else if line == "GET \(archiveURL.path) HTTP/1.1", transfer == nil {
      let transfer = UpdateTransfer(connection: connection, release: release)
      self.transfer = transfer
      transfer.start(configuration, token: token)
      token = nil
    } else {
      connection.cancel()
    }
  }

  static func headers(type: String, length: Int) -> Data {
    Data(("HTTP/1.1 200 OK\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\n"
      + "Cache-Control: no-store\r\nConnection: close\r\n\r\n").utf8)
  }
}

/// All delegate callbacks and NWConnection completions use the main queue.
/// The request is created from the validated attachment, never from incoming
/// paths or headers. Never reuse an authenticated request for a CDN download.
private final class UpdateTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let connection: NWConnection
  let release: UpdateRelease
  private var session: URLSession?
  private var activeTask: URLSessionDataTask?
  private var received = 0
  private var pending = 0
  private var paused = false

  init(connection: NWConnection, release: UpdateRelease) {
    self.connection = connection
    self.release = release
  }

  func start(_ config: URLSessionConfiguration, token: String?) {
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.httpAdditionalHeaders = nil
    config.timeoutIntervalForRequest = 45
    config.timeoutIntervalForResource = 1200
    let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
    self.session = session
    load(release.url, token: token)
  }

  private func load(_ url: URL, token: String?) {
    guard let session else { return }
    var request = URLRequest(url: url)
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    request.setValue("XLMusic", forHTTPHeaderField: "User-Agent")
    if let token, release.requiresCredential, url == release.url {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
      request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
    }
    let task = session.dataTask(with: request)
    activeTask = task
    task.resume()
  }

  func stop() {
    session?.invalidateAndCancel()
    session = nil
    activeTask = nil
    connection.cancel()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask,
                  willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                  completionHandler: @escaping (URLRequest?) -> Void) {
    // Never accept the system's proposed redirect request. It may retain the
    // token. At most one absolute 302 from our fixed GitHub API is admissible.
    completionHandler(nil)
    guard session === self.session, task === activeTask else { return }
    guard release.requiresCredential, task.originalRequest?.url == release.url,
          response.statusCode == 302, response.url == release.url,
          let location = response.value(forHTTPHeaderField: "Location"),
          let cdn = UpdateRelease.asset(location)
    else { return stop() }
    load(cdn, token: nil)
    task.cancel()
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                  didReceive response: URLResponse,
                  completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    guard session === self.session, dataTask === activeTask else { return completionHandler(.cancel) }
    guard let http = response as? HTTPURLResponse,
          http.statusCode == 200, http.url == dataTask.originalRequest?.url,
          http.mimeType != "application/json", http.mimeType != "text/html",
          (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity",
          response.expectedContentLength == Int64(release.length) || response.expectedContentLength == NSURLSessionTransferSizeUnknown
    else {
      completionHandler(.cancel)
      return stop()
    }
    let header = UpdateRelay.headers(type: "application/octet-stream", length: release.length)
    connection.send(content: header, completion: .contentProcessed { [weak self] error in
      if error != nil { self?.stop() }
    })
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard session === self.session, dataTask === activeTask else { return }
    guard data.count <= release.length - received else { return stop() }
    received += data.count
    let size = data.count
    pending += size
    if !paused && pending > 1024 * 1024 {
      dataTask.suspend()
      paused = true
    }
    connection.send(content: data, completion: .contentProcessed { [weak self] error in
      guard let self else { return }
      if error != nil { return self.stop() }
      self.pending -= size
      if self.paused && self.pending < 256 * 1024 {
        self.paused = false
        dataTask.resume()
      }
    })
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard session === self.session, task === activeTask else { return }
    guard error == nil, received == release.length else { return stop() }
    session.finishTasksAndInvalidate()
    self.session = nil
    activeTask = nil
    connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { [weak self] _ in self?.stop() })
  }
}
