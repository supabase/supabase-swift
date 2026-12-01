//
//  LoopbackHTTPServer.swift
//  TestHelpers
//
//  Created by Guilherme Souza on 30/11/26.
//

// cspell:ignore setsockopt REUSEADDR socklen sockaddr getsockname pollfd POLLIN revents NOSIGPIPE NOSIGNAL recv RCVTIMEO timeval usec EINTR EAGAIN SNDTIMEO

import ConcurrencyExtras
package import Foundation

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Musl)
  import Musl
#elseif canImport(Android)
  import Android
#endif

/// An HTTP/1.1 server on `127.0.0.1` with POSIX sockets, so a test can drive a real `URLSession`
/// on every platform. Each instance listens on its own port, so two instances are two origins.
///
/// It serves one connection at a time and closes each one after the response. Stop it with
/// ``stop()``; the listening thread and its reads poll, so it exits within about 50 ms, even
/// while a client is connected. A response that is still being sent can delay the exit by one
/// send timeout, about 1 s, because the send loop checks for a stop between sends.
package final class LoopbackHTTPServer: Sendable {
  package struct Request: Sendable {
    package let method: String
    package let path: String
    /// Header values, keyed by the lowercased header name.
    package let headers: [String: String]
  }

  package struct Response: Sendable {
    package var status: Int
    package var headers: [String: String]
    package var body: Data

    package init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
      self.status = status
      self.headers = headers
      self.body = body
    }
  }

  package let port: Int
  private let socketFD: Int32
  private let isStopped = LockIsolated(false)
  private let received = LockIsolated<[Request]>([])

  /// Every request the server read, in order.
  package var requests: [Request] { received.value }

  package var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

  package init(handler: @escaping @Sendable (Request) -> Response) throws {
    let fd = socket(AF_INET, Self.streamType, 0)
    guard fd >= 0 else { throw Self.error("socket") }

    var reuse: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

    var address = sockaddr_in()
    #if canImport(Darwin)
      address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = 0
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { pointer in
        bind(fd, pointer, length) == 0 && listen(fd, 16) == 0
          && getsockname(fd, pointer, &length) == 0
      }
    }
    guard bound else {
      close(fd)
      throw Self.error("bind")
    }

    socketFD = fd
    port = Int(UInt16(bigEndian: address.sin_port))

    let thread = Thread { [socketFD, isStopped, received] in
      Self.acceptLoop(
        socketFD: socketFD, isStopped: isStopped, received: received, handler: handler)
    }
    thread.name = "supabase.tests.loopback-http-\(port)"
    thread.start()
  }

  deinit {
    stop()
  }

  /// Stops accepting connections. The listening thread closes the socket on its next poll.
  package func stop() {
    isStopped.setValue(true)
  }

  private static var streamType: Int32 {
    #if canImport(Glibc)
      Int32(SOCK_STREAM.rawValue)
    #elseif canImport(Musl) || canImport(Android)
      Int32(SOCK_STREAM)
    #else
      SOCK_STREAM
    #endif
  }

  private static func error(_ call: String) -> any Error {
    NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: ["call": call])
  }

  private static func acceptLoop(
    socketFD: Int32,
    isStopped: LockIsolated<Bool>,
    received: LockIsolated<[Request]>,
    handler: @Sendable (Request) -> Response
  ) {
    defer { close(socketFD) }
    while !isStopped.value {
      var descriptor = pollfd(fd: socketFD, events: Int16(POLLIN), revents: 0)
      guard poll(&descriptor, 1, 50) > 0, !isStopped.value else { continue }
      let connection = accept(socketFD, nil, nil)
      guard connection >= 0 else { continue }
      defer { close(connection) }
      // Reads wake every 50 ms to check `isStopped`, so a client that stalls or trickles data
      // cannot keep the thread running after `stop()`.
      var timeout = timeval(tv_sec: 0, tv_usec: 50_000)
      setsockopt(
        connection, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
      // A client that stops reading cannot block `send` for more than a second either.
      var sendTimeout = timeval(tv_sec: 1, tv_usec: 0)
      setsockopt(
        connection, SOL_SOCKET, SO_SNDTIMEO, &sendTimeout, socklen_t(MemoryLayout<timeval>.size))
      #if canImport(Darwin)
        var noSignal: Int32 = 1
        setsockopt(
          connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
      #endif
      guard let request = readRequest(from: connection, isStopped: isStopped) else { continue }
      received.withValue { $0.append(request) }
      write(handler(request), to: connection, isStopped: isStopped)
    }
  }

  /// One `recv`, retried after each 50 ms timeout until data, end of stream, or `stop()`.
  private static func receive(
    _ connection: Int32, into buffer: inout [UInt8], upTo limit: Int,
    isStopped: LockIsolated<Bool>
  ) -> Int {
    while !isStopped.value {
      let count = recv(connection, &buffer, limit, 0)
      if count < 0, errno == EAGAIN || errno == EINTR { continue }
      return count
    }
    return -1
  }

  private static func readRequest(from connection: Int32, isStopped: LockIsolated<Bool>)
    -> Request?
  {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    let separator = Data("\r\n\r\n".utf8)
    while data.range(of: separator) == nil {
      let count = receive(connection, into: &buffer, upTo: buffer.count, isStopped: isStopped)
      guard count > 0 else { return nil }
      data.append(contentsOf: buffer[0..<count])
    }
    guard let headEnd = data.range(of: separator),
      let head = String(data: data[..<headEnd.lowerBound], encoding: .utf8)
    else { return nil }

    var lines = head.components(separatedBy: "\r\n")
    let requestLine = lines.removeFirst().split(separator: " ")
    guard requestLine.count >= 2 else { return nil }
    var headers: [String: String] = [:]
    for line in lines {
      guard let colon = line.firstIndex(of: ":") else { continue }
      let name = line[..<colon].lowercased()
      headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }

    // Drain a declared body so closing the socket does not reset the connection mid-upload.
    var remaining =
      (headers["content-length"].flatMap(Int.init) ?? 0)
      - (data.count - headEnd.upperBound)
    while remaining > 0 {
      let count = receive(
        connection, into: &buffer, upTo: min(buffer.count, remaining), isStopped: isStopped)
      guard count > 0 else { break }
      remaining -= count
    }
    guard !isStopped.value else { return nil }

    return Request(
      method: String(requestLine[0]), path: String(requestLine[1]), headers: headers)
  }

  private static func write(
    _ response: Response, to connection: Int32, isStopped: LockIsolated<Bool>
  ) {
    var head = "HTTP/1.1 \(response.status) Status\r\n"
    var headers = response.headers
    headers["Content-Length"] = String(response.body.count)
    headers["Connection"] = "close"
    for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
      head += "\(name): \(value)\r\n"
    }
    head += "\r\n"
    let bytes = Data(head.utf8) + response.body
    #if canImport(Darwin)
      let flags: Int32 = 0
    #else
      let flags = Int32(MSG_NOSIGNAL)
    #endif
    bytes.withUnsafeBytes { raw in
      var offset = 0
      while offset < raw.count, !isStopped.value {
        let sent = send(connection, raw.baseAddress! + offset, raw.count - offset, flags)
        guard sent > 0 else { return }
        offset += sent
      }
    }
  }
}
