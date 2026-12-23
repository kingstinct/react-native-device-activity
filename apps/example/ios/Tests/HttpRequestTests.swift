//
//  HttpRequestTests.swift
//  Tests
//

import XCTest

class HttpRequestTests: XCTestCase {
  var server: LocalHttpServer!

  override func setUpWithError() throws {
    try super.setUpWithError()
    server = try LocalHttpServer()
    try server.start()
    userDefaults?.set("Bearer secret", forKey: "HTTP_TEST_AUTH")
    userDefaults?.removeObject(forKey: LAST_HTTP_REQUEST_KEY)
    userDefaults?.removeObject(forKey: "\(LAST_HTTP_REQUEST_KEY)_test-id")
  }

  override func tearDown() {
    server.stop()
    userDefaults?.removeObject(forKey: "HTTP_TEST_AUTH")
    userDefaults?.removeObject(forKey: LAST_HTTP_REQUEST_KEY)
    userDefaults?.removeObject(forKey: "\(LAST_HTTP_REQUEST_KEY)_test-id")
    super.tearDown()
  }

  @discardableResult
  func send(
    _ path: String, _ config: [String: Any] = [:], placeholders: [String: String?] = [:]
  ) -> HttpRequestResult {
    return sendHttpRequestAndWait(
      url: server.baseUrl + path,
      config: config,
      placeholders: placeholders,
      triggeredBy: "HttpRequestTests"
    )
  }

  func testDefaultsToGet() {
    let result = send("/")
    XCTAssertEqual(result.statusCode, 200)
    XCTAssertTrue(result.success)
    XCTAssertEqual(server.requests.first?.method, "GET")
  }

  func testMethodIsHonored() {
    let result = send("/", ["method": "put"])
    XCTAssertEqual(result.statusCode, 200)
    XCTAssertEqual(server.requests.first?.method, "PUT")
  }

  func testLegacyHttpMethodAlias() {
    send("/", ["httpMethod": "DELETE"])
    XCTAssertEqual(server.requests.first?.method, "DELETE")
  }

  func testMethodWinsOverLegacyAlias() {
    send("/", ["method": "PATCH", "httpMethod": "DELETE"])
    XCTAssertEqual(server.requests.first?.method, "PATCH")
  }

  func testJsonBodyWithNestedPlaceholders() {
    send(
      "/",
      [
        "method": "POST",
        "body": [
          "state": "blocked",
          "activity": "{activityName}",
          "count": "{asNumber:count}",
          "nested": ["event": "{eventName}", "list": ["{activityName}", 1]]
        ]
      ],
      placeholders: ["activityName": "match-1", "eventName": "start", "count": "3"]
    )

    let request = server.requests.first
    XCTAssertEqual(request?.header("Content-Type"), "application/json")
    let body = request?.jsonBody as? [String: Any]
    XCTAssertEqual(body?["state"] as? String, "blocked")
    XCTAssertEqual(body?["activity"] as? String, "match-1")
    XCTAssertEqual(body?["count"] as? Double, 3)
    let nested = body?["nested"] as? [String: Any]
    XCTAssertEqual(nested?["event"] as? String, "start")
    XCTAssertEqual((nested?["list"] as? [Any])?.first as? String, "match-1")
    XCTAssertEqual((nested?["list"] as? [Any])?.last as? Int, 1)
  }

  func testContentTypeCanBeOverridden() {
    send(
      "/",
      [
        "method": "POST",
        "body": ["a": 1],
        "headers": ["content-type": "application/vnd.test+json"]
      ])
    XCTAssertEqual(server.requests.first?.header("Content-Type"), "application/vnd.test+json")
  }

  func testStringBody() {
    send(
      "/", ["method": "POST", "body": "hello {activityName}"],
      placeholders: ["activityName": "world"])
    let request = server.requests.first
    XCTAssertEqual(request?.stringBody, "hello world")
    XCTAssertEqual(request?.header("Content-Type"), "text/plain; charset=utf-8")
  }

  func testNoBodyMeansNoContentType() {
    send("/")
    XCTAssertNil(server.requests.first?.header("Content-Type"))
  }

  func testHeadersWithPlaceholdersAndUserDefaults() {
    send(
      "/",
      [
        "headers": [
          "Authorization": "{userDefaults:HTTP_TEST_AUTH}",
          "X-Activity": "{activityName}"
        ]
      ],
      placeholders: ["activityName": "match-1"]
    )
    let request = server.requests.first
    XCTAssertEqual(request?.header("Authorization"), "Bearer secret")
    XCTAssertEqual(request?.header("X-Activity"), "match-1")
  }

  func testUrlPlaceholders() {
    send(
      "/events/{activityName}?cb={callbackName}",
      placeholders: [
        "activityName": "match-1", "callbackName": "intervalDidStart"
      ])
    XCTAssertEqual(server.requests.first?.path, "/events/match-1?cb=intervalDidStart")
  }

  func testWaitsForSlowResponse() {
    let result = send("/delay/1500")
    XCTAssertEqual(result.statusCode, 200)
    XCTAssertFalse(result.timedOut)
    XCTAssertGreaterThanOrEqual(result.durationMs, 1500)
  }

  func testTimesOut() {
    let started = Date()
    let result = send("/delay/4000", ["timeoutMs": 500])
    let elapsed = Date().timeIntervalSince(started)

    XCTAssertTrue(result.timedOut)
    XCTAssertFalse(result.success)
    XCTAssertNil(result.statusCode)
    XCTAssertLessThan(elapsed, 2)
    XCTAssertGreaterThanOrEqual(elapsed, 0.5)
  }

  func testTimeoutDefaultsAndIsCapped() {
    XCTAssertEqual(httpRequestTimeoutMs(config: [:]), HTTP_REQUEST_DEFAULT_TIMEOUT_MS)
    XCTAssertEqual(
      httpRequestTimeoutMs(config: ["timeoutMs": 999_999]), HTTP_REQUEST_MAX_TIMEOUT_MS)
    XCTAssertEqual(httpRequestTimeoutMs(config: ["timeoutMs": 2500]), 2500)
    XCTAssertEqual(httpRequestTimeoutMs(config: ["timeoutMs": -1]), 1)
  }

  func testInvalidUrlsDoNotCrash() {
    for url in ["", "not a url", "ftp://example.com/file", "http://", "{missing}"] {
      let result = sendHttpRequestAndWait(
        url: url, config: [:], placeholders: [:], triggeredBy: "HttpRequestTests")
      XCTAssertFalse(result.success, url)
      XCTAssertEqual(result.error, "Invalid url", url)
    }
  }

  func testConnectionErrorIsReported() {
    let port = server.port
    server.stop()
    let result = sendHttpRequestAndWait(
      url: "http://127.0.0.1:\(port)/", config: ["timeoutMs": 3000], placeholders: [:],
      triggeredBy: "HttpRequestTests")
    XCTAssertFalse(result.success)
    XCTAssertNotNil(result.error)
  }

  func testNon2xxIsRecordedAsFailure() {
    let result = send("/status/503", ["id": "test-id"])
    XCTAssertEqual(result.statusCode, 503)
    XCTAssertFalse(result.success)

    let record = userDefaults?.dictionary(forKey: "\(LAST_HTTP_REQUEST_KEY)_test-id")
    XCTAssertEqual(record?["statusCode"] as? Int, 503)
    XCTAssertEqual(record?["success"] as? Bool, false)
  }

  func testPersistsOutcome() {
    send("/ok", ["id": "test-id", "method": "POST"])

    let record = userDefaults?.dictionary(forKey: "\(LAST_HTTP_REQUEST_KEY)_test-id")
    XCTAssertEqual(record?["statusCode"] as? Int, 200)
    XCTAssertEqual(record?["success"] as? Bool, true)
    XCTAssertEqual(record?["timedOut"] as? Bool, false)
    XCTAssertEqual(record?["method"] as? String, "POST")
    XCTAssertEqual(record?["url"] as? String, server.baseUrl + "/ok")
    XCTAssertEqual(record?["triggeredBy"] as? String, "HttpRequestTests")
    XCTAssertNotNil(record?["startedAt"] as? String)
    XCTAssertNotNil(record?["finishedAt"] as? String)

    let last = userDefaults?.dictionary(forKey: LAST_HTTP_REQUEST_KEY)
    XCTAssertEqual(last?["id"] as? String, "test-id")
  }

  func testExecuteGenericActionWaitsAndAddsDefaultPlaceholders() {
    let before = Date()
    executeGenericAction(
      action: [
        "type": "sendHttpRequest",
        "url": server.baseUrl + "/delay/1200",
        "options": [
          "method": "POST",
          "body": [
            "activityName": "{activityName}",
            "at": "{timestamp}",
            "atMs": "{asNumber:timestampMs}",
            "triggeredBy": "{triggeredBy}"
          ]
        ]
      ],
      placeholders: ["activityName": "match-1"],
      triggeredBy: "actions_for_match-1_intervalDidStart"
    )

    // executeGenericAction returns only after the server answered
    XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(before), 1.2)
    let body = server.requests.first?.jsonBody as? [String: Any]
    XCTAssertEqual(body?["activityName"] as? String, "match-1")
    XCTAssertEqual(body?["triggeredBy"] as? String, "actions_for_match-1_intervalDidStart")

    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let at = (body?["at"] as? String).flatMap { formatter.date(from: $0) }
    XCTAssertNotNil(at)
    XCTAssertLessThan(abs(at?.timeIntervalSince(before) ?? 999), 5)

    let atMs = body?["atMs"] as? Double ?? 0
    XCTAssertLessThan(abs(atMs / 1000 - before.timeIntervalSince1970), 5)

    let last = userDefaults?.dictionary(forKey: LAST_HTTP_REQUEST_KEY)
    XCTAssertEqual(last?["statusCode"] as? Int, 200)
  }

  func testCallbackPlaceholdersWinOverDefaults() {
    let merged = withDefaultPlaceholders(["triggeredBy": "custom"], triggeredBy: "other")
    XCTAssertEqual(merged["triggeredBy"] ?? nil, "custom")
    XCTAssertNotNil(merged["timestamp"] ?? nil)
    XCTAssertNotNil(merged["timestampMs"] ?? nil)
  }

  func testWaitingOnMainThreadDoesNotDeadlock() {
    XCTAssertTrue(Thread.isMainThread)
    let result = send("/delay/200")
    XCTAssertEqual(result.statusCode, 200)
  }
}
