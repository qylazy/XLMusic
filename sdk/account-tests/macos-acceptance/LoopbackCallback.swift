import Darwin
import Foundation

enum LoopbackCallback {
  static func run() throws {
    let client = try tcpSocket()
    defer { close(client) }
    let (accepted, port) = try connectAndAccept(client)
    defer { close(accepted) }

    let clientStream = FileHandle(fileDescriptor: client)
    let callback = FileHandle(fileDescriptor: accepted)
    let request = Data((
      "GET /callback?code=synthetic-code&state=synthetic-state HTTP/1.1\r\n"
        + "Host: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n"
    ).utf8)
    try clientStream.write(contentsOf: request)
    try checked("shutdown client") { shutdown(client, SHUT_WR) }
    try require(try callback.readToEnd() == request, "The sandboxed listener did not receive the synthetic callback")

    let response = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK".utf8)
    try callback.write(contentsOf: response)
    try checked("shutdown callback") { shutdown(accepted, SHUT_WR) }
    try require(try clientStream.readToEnd() == response, "The sandboxed client did not receive the callback response")
  }

  private static func connectAndAccept(_ client: Int32) throws -> (Int32, UInt16) {
    let listener = try tcpSocket()
    defer { close(listener) }
    let loopback = inet_addr("127.0.0.1")
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr = in_addr(s_addr: loopback)
    // A zero port asks the kernel for an unused port on this interface.
    try checked("bind 127.0.0.1") {
      withSocketAddress(&address) { bind(listener, $0, $1) }
    }
    try checked("listen") { listen(listener, 1) }
    address = try localAddress(listener)
    let port = UInt16(bigEndian: address.sin_port)
    try require(address.sin_family == sa_family_t(AF_INET) && address.sin_addr.s_addr == loopback && port != 0,
                "The listener is not bound to a specific IPv4 loopback port")
    try checked("connect 127.0.0.1") {
      withSocketAddress(&address) { connect(client, $0, $1) }
    }
    let clientAddress = try localAddress(client)
    var peer = sockaddr_in()
    let accepted = try checked("accept one callback") {
      withSocketAddress(&peer) { pointer, size in
        var length = size
        return accept(listener, pointer, &length)
      }
    }
    guard peer.sin_family == sa_family_t(AF_INET), peer.sin_addr.s_addr == loopback,
          peer.sin_port == clientAddress.sin_port else {
      close(accepted)
      throw AcceptanceFailure("The listener accepted a connection from outside this test")
    }
    return (accepted, port)
  }

  private static func localAddress(_ socket: Int32) throws -> sockaddr_in {
    var address = sockaddr_in()
    try checked("getsockname") {
      withSocketAddress(&address) { pointer, size in
        var length = size
        return getsockname(socket, pointer, &length)
      }
    }
    return address
  }

  private static func tcpSocket() throws -> Int32 {
    try checked("create IPv4 TCP socket") { socket(AF_INET, SOCK_STREAM, IPPROTO_TCP) }
  }

  @discardableResult
  private static func checked(_ operation: String, _ body: () -> Int32) throws -> Int32 {
    let result = body()
    guard result >= 0 else {
      let error = errno
      throw AcceptanceFailure("\(operation) failed: \(String(cString: strerror(error))) (errno \(error))")
    }
    return result
  }

  private static func withSocketAddress(
    _ address: inout sockaddr_in, _ body: (UnsafeMutablePointer<sockaddr>, socklen_t) -> Int32
  ) -> Int32 {
    withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        body($0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
  }
}
