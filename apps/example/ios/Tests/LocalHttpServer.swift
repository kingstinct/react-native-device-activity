//
//  LocalHttpServer.swift
//  Tests
//
//  Minimal loopback HTTP/1.1 server for testing sendHttpRequest without network access.
//  Routes: /status/<code> responds with that status, /delay/<ms> waits before responding,
//  anything else responds 200.
//

import Foundation
import Network

// Set on the listener queue before `ready` is signalled, read after waiting on it
private final class StartErrorBox: @unchecked Sendable {
  var error: Error?
}

struct RecordedHttpRequest {
  let method: String
  let path: String
  let headers: [String: String]
  let body: Data

  func header(_ name: String) -> String? {
    return headers.first { $0.key.lowercased() == name.lowercased() }?.value
  }

  var jsonBody: Any? {
    return try? JSONSerialization.jsonObject(with: body)
  }

  var stringBody: String {
    return String(data: body, encoding: .utf8) ?? ""
  }
}

// State is guarded by `lock` or only touched on `queue`
final class LocalHttpServer: @unchecked Sendable {
  private let listener: NWListener
  private let queue = DispatchQueue(label: "LocalHttpServer")
  private let lock = NSLock()
  private var recorded: [RecordedHttpRequest] = []
  private(set) var port: UInt16 = 0

  init() throws {
    let parameters = NWParameters.tcp
    parameters.requiredInterfaceType = .loopback
    listener = try NWListener(using: parameters, on: .any)
  }

  var baseUrl: String {
    return "http://127.0.0.1:\(port)"
  }

  var requests: [RecordedHttpRequest] {
    lock.lock()
    defer { lock.unlock() }
    return recorded
  }

  func start() throws {
    let ready = DispatchSemaphore(value: 0)
    let startError = StartErrorBox()

    listener.stateUpdateHandler = { [weak self] state in
      switch state {
      case .ready:
        self?.port = self?.listener.port?.rawValue ?? 0
        ready.signal()
      case .failed(let error):
        startError.error = error
        ready.signal()
      default:
        break
      }
    }
    listener.newConnectionHandler = { [weak self] connection in
      self?.handle(connection: connection)
    }
    listener.start(queue: queue)

    if ready.wait(timeout: .now() + 5) == .timedOut {
      throw NSError(
        domain: "LocalHttpServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "start timed out"]
      )
    }
    if let error = startError.error {
      throw error
    }
  }

  func stop() {
    listener.cancel()
  }

  private func handle(connection: NWConnection) {
    connection.start(queue: queue)
    receive(connection: connection, buffer: Data())
  }

  private func receive(connection: NWConnection, buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
      [weak self] data, _, isComplete, error in
      guard let self = self else { return }
      var buffer = buffer
      if let data = data {
        buffer.append(data)
      }

      if let request = self.parse(buffer) {
        self.respond(to: request, on: connection)
      } else if isComplete || error != nil {
        connection.cancel()
      } else {
        self.receive(connection: connection, buffer: buffer)
      }
    }
  }

  // Returns nil until the headers and the full Content-Length body have arrived
  private func parse(_ buffer: Data) -> RecordedHttpRequest? {
    let separator = Data("\r\n\r\n".utf8)
    guard let headerEnd = buffer.range(of: separator) else { return nil }
    guard let head = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) else {
      return nil
    }

    var lines = head.components(separatedBy: "\r\n")
    let requestLine = lines.removeFirst().split(separator: " ")
    guard requestLine.count >= 2 else { return nil }

    var headers: [String: String] = [:]
    for line in lines {
      if let colon = line.firstIndex(of: ":") {
        let name = String(line[..<colon])
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        headers[name] = value
      }
    }

    let contentLength =
      Int(headers.first { $0.key.lowercased() == "content-length" }?.value ?? "0") ?? 0
    let body = buffer[headerEnd.upperBound...]
    guard body.count >= contentLength else { return nil }

    return RecordedHttpRequest(
      method: String(requestLine[0]),
      path: String(requestLine[1]),
      headers: headers,
      body: Data(body.prefix(contentLength))
    )
  }

  private func respond(to request: RecordedHttpRequest, on connection: NWConnection) {
    lock.lock()
    recorded.append(request)
    lock.unlock()

    var status = 200
    var delayMs = 0
    let parts = request.path.split(separator: "?")[0].split(separator: "/")
    if parts.count >= 2, parts[0] == "status", let code = Int(parts[1]) {
      status = code
    }
    if parts.count >= 2, parts[0] == "delay", let ms = Int(parts[1]) {
      delayMs = ms
    }

    let response = Data(
      "HTTP/1.1 \(status) Test\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok".utf8)

    queue.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
      connection.send(
        content: response,
        completion: .contentProcessed { _ in
          connection.cancel()
        })
    }
  }
}
