//
//  Utils.swift
//  Pods
//
//  Created by Robert Herber on 2024-11-07.
//

import DeviceActivity
import FamilyControls
import Foundation
import ManagedSettings
import UIKit
import WebKit
import os

let FALLBACK_SHIELD_CONFIGURATION_KEY = "shieldConfiguration"
let SHIELD_CONFIGURATION_FOR_SELECTION_PREFIX = "shieldConfigurationForSelection"
let SHIELD_ACTIONS_FOR_SELECTION_PREFIX = "shieldActionsForSelection"
let SHIELD_ACTIONS_KEY = "shieldActions"
let CURRENT_BLOCKLIST_KEY = "currentBlockedSelection"
let CURRENT_WHITELIST_KEY = "currentUnblockedSelection"
let IS_BLOCKING_ALL = "isBlockingAll"
let FAMILY_ACTIVITY_SELECTION_ID_KEY = "familyActivitySelectionIds"
let WEB_CONTENT_FILTER_POLICY_LAST_UPDATE_KEY = "lastWebContentFilterPolicyUpdate"
let WEB_CONTENT_FILTER_POLICY_LAST_ERROR_KEY = "lastWebContentFilterPolicyError"
let WEB_CONTENT_FILTER_POLICY_MAX_DOMAINS = 50

let appGroup =
  Bundle.main.object(forInfoDictionaryKey: "REACT_NATIVE_DEVICE_ACTIVITY_APP_GROUP") as? String
var userDefaults = UserDefaults(suiteName: appGroup)

@available(iOS 14.0, *)
let logger = Logger(
  subsystem: Bundle.main.bundleIdentifier!, category: "react-native-device-activity")

@available(iOS 15.0, *)
func updateShield(shieldId: String?, triggeredBy: String?, activitySelectionId: String?) {
  let shieldId = shieldId ?? "default"

  if var shieldConfiguration = userDefaults?.dictionary(
    forKey: "shieldConfiguration_\(shieldId)") {

    shieldConfiguration["shieldId"] = shieldId
    shieldConfiguration["triggeredBy"] = triggeredBy
    shieldConfiguration["updatedAt"] = Date().ISO8601Format()

    // update default shield
    userDefaults?.set(shieldConfiguration, forKey: FALLBACK_SHIELD_CONFIGURATION_KEY)
    if let activitySelectionId = activitySelectionId {
      userDefaults?.set(
        shieldConfiguration,
        forKey: SHIELD_CONFIGURATION_FOR_SELECTION_PREFIX + "_" + activitySelectionId)
    }
  }

  if var shieldActions = userDefaults?.dictionary(
    forKey: "shieldActions_\(shieldId)") {

    shieldActions["shieldId"] = shieldId
    shieldActions["triggeredBy"] = triggeredBy
    shieldActions["updatedAt"] = Date().ISO8601Format()

    userDefaults?.set(shieldActions, forKey: SHIELD_ACTIONS_KEY)

    if let activitySelectionId = activitySelectionId {
      userDefaults?
        .set(
          shieldActions,
          forKey: SHIELD_ACTIONS_FOR_SELECTION_PREFIX + "_" + activitySelectionId
        )
    }
  }
}

func sleep(ms: Int) {
  let delay = DispatchTimeInterval.milliseconds(ms)
  let group = DispatchGroup()
  group.enter()
  _ = group.wait(timeout: .now() + delay)
}

func openUrl(urlString: String) {
  guard let url = URL(string: urlString) else {
    return  // be safe
  }

  let context = NSExtensionContext()
  context.open(url) { _ in

  }
}

let notificationCenter = CFNotificationCenterGetDarwinNotifyCenter()

func notifyAppWithName(name: String) {
  let notificationName = CFNotificationName(name as CFString)

  CFNotificationCenterPostNotification(notificationCenter, notificationName, nil, nil, false)
}

func executeGenericAction(
  action: [String: Any],
  placeholders: [String: String?],
  triggeredBy: String,
  applicationToken: ApplicationToken? = nil,
  webdomainToken: WebDomainToken? = nil,
  categoryToken: ActivityCategoryToken? = nil,
  httpRequestBudget: HttpRequestBudget? = nil
) {
  let type = action["type"] as? String
  let placeholders = withDefaultPlaceholders(placeholders, triggeredBy: triggeredBy)

  if let sleepBefore = action["sleepBefore"] as? Int {
    sleep(ms: sleepBefore)
  }

  if type == "addCurrentToWhitelist" {
    var selection = getCurrentWhitelist()

    if let applicationToken = applicationToken {
      selection.applicationTokens.insert(applicationToken)
    }

    if let webdomainToken = webdomainToken {
      selection.webDomainTokens.insert(webdomainToken)
    }

    if let categoryToken = categoryToken {
      selection.categoryTokens.insert(categoryToken)
    }

    saveCurrentWhitelist(whitelist: selection)
    updateBlock(triggeredBy: "shieldAction")
  }

  if type == "blockSelection" {
    if let familyActivitySelectionId = action["familyActivitySelectionId"] as? String {
      if let activitySelection = getFamilyActivitySelectionById(id: familyActivitySelectionId) {
        updateShield(
          shieldId: action["shieldId"] as? String,
          triggeredBy: triggeredBy,
          activitySelectionId: familyActivitySelectionId
        )

        sleep(ms: 50)

        blockSelectedApps(
          blockSelection: activitySelection,
          triggeredBy: triggeredBy
        )
      } else {
        logger.log(
          "No familyActivitySelection found with ID: \(familyActivitySelectionId, privacy: .public)"
        )
      }
    }
  } else if type == "unblockSelection" {
    if let familyActivitySelectionId = action["familyActivitySelectionId"] as? String {
      if let activitySelection = getFamilyActivitySelectionById(id: familyActivitySelectionId) {

        unblockSelection(
          removeSelection: activitySelection,
          triggeredBy: triggeredBy
        )

        userDefaults?
          .removeObject(
            forKey: SHIELD_CONFIGURATION_FOR_SELECTION_PREFIX + "_" + familyActivitySelectionId)
      }
    }
  } else if type == "addSelectionToWhitelist" {
    if let familyActivitySelectionInput = action["familyActivitySelection"] as? [String: Any] {
      let selection = parseActivitySelectionInput(input: familyActivitySelectionInput)
      addSelectionToWhitelistAndUpdateBlock(
        whitelistSelection: selection,
        triggeredBy: triggeredBy
      )
    }
  } else if type == "removeSelectionFromWhitelist" {
    if let familyActivitySelectionInput = action["familyActivitySelection"] as? [String: Any] {
      let selection = parseActivitySelectionInput(input: familyActivitySelectionInput)
      removeSelectionFromWhitelistAndUpdateBlock(
        selection: selection,
        triggeredBy: triggeredBy
      )
    }
  } else if type == "clearWhitelistAndUpdateBlock" {
    logger.info("should clearWhitelistAndUpdateBlock")
    clearWhitelist()
    updateBlock(triggeredBy: triggeredBy)
    logger.info("done")
  } else if type == "resetBlocks" {
    resetBlocks(triggeredBy: triggeredBy)
  } else if type == "clearWhitelist" {
    clearWhitelist()
  } else if type == "setWebContentFilterPolicy" {
    if let policyInput = action["policy"] as? [String: Any] {
      do {
        try setWebContentFilterPolicy(
          policyInput: policyInput,
          triggeredBy: triggeredBy
        )
      } catch {
        setWebContentFilterPolicyErrorMetadata(
          triggeredBy: triggeredBy,
          error: error,
          action: action
        )
        logger.error(
          "Failed to set web content filter policy in action pipeline: \(error.localizedDescription, privacy: .public)"
        )
      }
    } else {
      setWebContentFilterPolicyErrorMetadata(
        triggeredBy: triggeredBy,
        error: WebContentFilterPolicyError.missingPolicyPayload,
        action: action
      )
      logger.error("setWebContentFilterPolicy action is missing policy payload")
    }
  } else if type == "clearWebContentFilterPolicy" {
    clearWebContentFilterPolicy(triggeredBy: triggeredBy)
  } else if type == "disableBlockAllMode" {
    disableBlockAllMode(triggeredBy: triggeredBy)
  } else if type == "openApp" {
    // todo: replace with general string
    openUrl(urlString: "device-activity://")

    sleep(ms: 1000)
  } else if type == "enableBlockAllMode" {
    updateShield(
      shieldId: action["shieldId"] as? String,
      triggeredBy: triggeredBy,
      activitySelectionId: nil
    )

    // sometimes the shield doesn't pick up the shield config change above, trying a sleep to get around it
    sleep(ms: 50)

    enableBlockAllMode(triggeredBy: triggeredBy)
  } else if type == "removeAllPendingNotificationRequests" {
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
  } else if type == "removeAllDeliveredNotifications" {
    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
  } else if type == "removePendingNotificationRequests" {
    if let identifiers = action["identifiers"] as? [String] {
      UNUserNotificationCenter
        .current()
        .removePendingNotificationRequests(withIdentifiers: identifiers)
    }
  } else if type == "setBadgeCount" {
    let actionWithReplacedPlaceholders = replacePlaceholdersInObject(action, with: placeholders)
    if let count = actionWithReplacedPlaceholders["count"] as? Int {
      if #available(iOS 16.0, *) {
        UNUserNotificationCenter
          .current()
          .setBadgeCount(count)
      }
    }
  } else if type == "sendNotification" {
    if let notification = action["payload"] as? [String: Any] {
      sendNotification(contents: notification, placeholders: placeholders)
    }
  } else if type == "sendHttpRequest" {
    if let url = action["url"] as? String {
      let config = action["options"] as? [String: Any] ?? [:]

      // Blocks until the request completes or times out: extensions are torn down as soon as
      // their callback returns, which would otherwise kill the request mid-flight.
      sendHttpRequestAndWait(
        url: url,
        config: config,
        placeholders: placeholders,
        triggeredBy: triggeredBy,
        budget: httpRequestBudget
      )
    } else {
      logger.error("sendHttpRequest action is missing url")
    }
  } else if type == "startMonitoring" {
    if let activityName = action["activityName"] as? String,
      let deviceActivityEvents = action["deviceActivityEvents"] as? [[String: Any]] {

      startMonitoringAction(
        activityName: activityName,
        deviceActivityEvents: deviceActivityEvents,
        intervalStartDelayMs: action["intervalStartDelayMs"] as? Int,
        intervalEndDelayMs: action["intervalEndDelayMs"] as? Int,
        triggeredBy: triggeredBy
      )
    }
  } else if type == "stopMonitoring" {
    let activityNames = action["activityNames"] as? [String]

    stopMonitoringAction(
      activityNames: activityNames,
      triggeredBy: triggeredBy
    )
  }

  if let sleepAfter = action["sleepAfter"] as? Int {
    sleep(ms: sleepAfter)
  }
}

func sendNotification(contents: [String: Any], placeholders: [String: String?]) {
  let content = UNMutableNotificationContent()

  if let title = contents["title"] as? String {
    content.title = replacePlaceholders(title, with: placeholders)
  }

  if let subtitle = contents["subtitle"] as? String {
    content.subtitle = replacePlaceholders(subtitle, with: placeholders)
  }

  if let body = contents["body"] as? String {
    content.body = replacePlaceholders(body, with: placeholders)
  }

  if let sound = contents["sound"] as? String {
    if sound == "default" {
      content.sound = .default
    }
    if sound == "defaultCritical" {
      content.sound = .defaultCritical
    }
    if #available(iOS 15.2, *) {
      if sound == "defaultRingtone" {
        content.sound = .defaultRingtone
      }
    }
  }

  if let categoryIdentifier = contents["categoryIdentifier"] as? String {
    content.categoryIdentifier = categoryIdentifier
  }

  if let badge = contents["badge"] as? NSNumber {
    content.badge = badge
  }

  if let userInfo = contents["userInfo"] as? [String: Any] {
    content.userInfo = userInfo
  }

  if #available(iOS 15.0, *) {
    if let interruptionLevel = contents["interruptionLevel"] as? String {
      if interruptionLevel == "active" {
        content.interruptionLevel = .active
      }

      if interruptionLevel == "critical" {
        content.interruptionLevel = .critical
      }

      if interruptionLevel == "passive" {
        content.interruptionLevel = .passive
      }

      if interruptionLevel == "timeSensitive" {
        content.interruptionLevel = .timeSensitive
      }
    }
  }

  if let threadIdentifier = contents["threadIdentifier"] as? String {
    content.threadIdentifier = threadIdentifier
  }

  if let launchImageName = contents["launchImageName"] as? String {
    content.launchImageName = launchImageName
  }

  let identifier = contents["identifier"] as? String ?? UUID().uuidString

  let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)

  UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
}

let HTTP_REQUEST_DEFAULT_TIMEOUT_MS = 5000
let HTTP_REQUEST_MAX_TIMEOUT_MS = 15000
// The shield stays on screen, unresponsive, until its actions finish, so keep that short
let SHIELD_HTTP_REQUEST_DEFAULT_TIMEOUT_MS = 2500
let SHIELD_HTTP_REQUEST_MAX_TIMEOUT_MS = 5000
// Total time all sendHttpRequest actions of one callback may spend
let HTTP_REQUEST_BUDGET_MS = 15000
let SHIELD_HTTP_REQUEST_BUDGET_MS = 5000
// Below this, a request isn't worth starting
let HTTP_REQUEST_MIN_BUDGET_MS = 100
let LAST_HTTP_REQUEST_KEY = "lastHttpRequest"

func iso8601StringWithFractionalSeconds(_ date: Date) -> String {
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return formatter.string(from: date)
}

func isShieldActionTrigger(_ triggeredBy: String) -> Bool {
  return triggeredBy == "shieldAction"
}

// Placeholders available to every action, in addition to the ones passed by the callback.
// Callback-provided values win if they use the same key.
func withDefaultPlaceholders(_ placeholders: [String: String?], triggeredBy: String)
  -> [String: String?] {
  let now = Date()
  let defaults: [String: String?] = [
    "timestamp": iso8601StringWithFractionalSeconds(now),
    "timestampMs": String(Int64((now.timeIntervalSince1970 * 1000).rounded())),
    "triggeredBy": triggeredBy
  ]

  var retVal = placeholders
  for (key, value) in defaults where !retVal.keys.contains(key) {
    retVal.updateValue(value, forKey: key)
  }
  return retVal
}

// replacePlaceholdersInObject only looks at top-level strings; request bodies are often nested.
func replacePlaceholdersDeep(_ value: Any, with placeholders: [String: String?]) -> Any {
  if let dict = value as? [String: Any] {
    var replaced = replacePlaceholdersInObject(dict, with: placeholders)
    for (key, nested) in replaced where nested is [String: Any] || nested is [Any] {
      replaced[key] = replacePlaceholdersDeep(nested, with: placeholders)
    }
    return replaced
  }

  if let array = value as? [Any] {
    return array.map { replacePlaceholdersDeep($0, with: placeholders) }
  }

  if let string = value as? String {
    // typed as Any: with [String: String], an {asNumber:} result can't be stored and is dropped
    let wrapped: [String: Any] = ["value": string]
    return replacePlaceholdersInObject(wrapped, with: placeholders)["value"] ?? string
  }

  return value
}

// Integral numbers without a trailing ".0", so "{asNumber:count}" in a header or string body
// reads "3" rather than "3.0"
func stringValue(_ value: Any) -> String {
  if let string = value as? String {
    return string
  }
  if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
    let double = number.doubleValue
    if double.isFinite, double == double.rounded(), abs(double) < 1e15 {
      return String(Int64(double))
    }
    return "\(double)"
  }
  return "\(value)"
}

// Unreserved characters only, so a value can't break out of its path segment or query param
let urlPlaceholderAllowedCharacters = CharacterSet(
  charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

func replacePlaceholdersInUrl(_ template: String, with placeholders: [String: String?]) -> String {
  // A url that is exactly "{userDefaults:key}" is a whole url stored by the app: use it as-is
  let special = getTextToReplaceWithOptionalSpecialTreatment(template)
  if special.specialTreatment == "userDefaults" {
    return userDefaults?.string(forKey: special.textToReplace) ?? template
  }

  return placeholders.reduce(template) { url, placeholder in
    let value = placeholder.value ?? placeholder.key
    let encoded =
      value.addingPercentEncoding(withAllowedCharacters: urlPlaceholderAllowedCharacters) ?? value
    return url.replacingOccurrences(of: "{" + placeholder.key + "}", with: encoded)
  }
}

func httpRequestTimeoutMs(config: [String: Any], triggeredBy: String = "") -> Int {
  let isShield = isShieldActionTrigger(triggeredBy)
  let defaultMs =
    isShield ? SHIELD_HTTP_REQUEST_DEFAULT_TIMEOUT_MS : HTTP_REQUEST_DEFAULT_TIMEOUT_MS
  let maxMs = isShield ? SHIELD_HTTP_REQUEST_MAX_TIMEOUT_MS : HTTP_REQUEST_MAX_TIMEOUT_MS

  guard let timeoutMs = (config["timeoutMs"] as? NSNumber)?.intValue else {
    return defaultMs
  }
  return min(max(timeoutMs, 1), maxMs)
}

// Shared by all sendHttpRequest actions of one callback, so a list of slow requests can't keep
// the extension (or the shield) busy for longer than the budget.
final class HttpRequestBudget {
  private let lock = NSLock()
  private var remaining: Int

  init(totalMs: Int) {
    remaining = totalMs
  }

  static func forTrigger(_ triggeredBy: String) -> HttpRequestBudget {
    return HttpRequestBudget(
      totalMs: isShieldActionTrigger(triggeredBy)
        ? SHIELD_HTTP_REQUEST_BUDGET_MS : HTTP_REQUEST_BUDGET_MS)
  }

  var remainingMs: Int {
    lock.lock()
    defer { lock.unlock() }
    return remaining
  }

  func consume(ms: Int) {
    lock.lock()
    remaining = max(remaining - ms, 0)
    lock.unlock()
  }
}

struct PreparedHttpRequest {
  var request: URLRequest
  var warnings: [String]
}

func buildHttpRequest(
  url urlString: String,
  config: [String: Any],
  placeholders: [String: String?]
) -> PreparedHttpRequest? {
  let resolvedUrl = replacePlaceholdersInUrl(urlString, with: placeholders)

  guard let url = URL(string: resolvedUrl),
    let scheme = url.scheme?.lowercased(),
    scheme == "http" || scheme == "https",
    !(url.host ?? "").isEmpty
  else {
    logger.error("sendHttpRequest: invalid url \(resolvedUrl, privacy: .public)")
    return nil
  }

  var warnings: [String] = []
  var request = URLRequest(url: url)

  let body = config["body"]

  // `method` is what the TypeScript types expose, `httpMethod` is what older versions read
  let explicitMethod = ((config["method"] as? String) ?? (config["httpMethod"] as? String))?
    .uppercased()
  let method = explicitMethod ?? (body != nil ? "POST" : "GET")
  request.httpMethod = method

  var defaultContentType: String?

  if let body = body {
    if method == "GET" || method == "HEAD" {
      // URLSession fails or silently drops bodies on GET/HEAD
      let warning = "Body dropped: \(method) requests can't have a body"
      logger.error("sendHttpRequest: \(warning, privacy: .public)")
      warnings.append(warning)
    } else {
      let replacedBody = replacePlaceholdersDeep(body, with: placeholders)

      if body is String {
        request.httpBody = stringValue(replacedBody).data(using: .utf8)
        defaultContentType = "text/plain; charset=utf-8"
      } else if JSONSerialization.isValidJSONObject(replacedBody) {
        request.httpBody = try? JSONSerialization.data(withJSONObject: replacedBody)
        defaultContentType = "application/json"
      } else {
        let warning = "Body dropped: not a string or JSON-serializable object"
        logger.error("sendHttpRequest: \(warning, privacy: .public)")
        warnings.append(warning)
      }
    }
  }

  if let headers = config["headers"] as? [String: Any] {
    for (name, value) in headers {
      if let template = value as? String {
        let special = getTextToReplaceWithOptionalSpecialTreatment(template)
        if special.specialTreatment == "userDefaults",
          userDefaults?.string(forKey: special.textToReplace) == nil {
          // sending the literal template (e.g. as Authorization) would be worse than nothing
          let warning = "Header \(name) omitted: no UserDefaults value for \(special.textToReplace)"
          logger.error("sendHttpRequest: \(warning, privacy: .public)")
          warnings.append(warning)
          continue
        }
      }
      let replaced = replacePlaceholdersInObject(["value": value], with: placeholders)["value"]
      request.setValue(stringValue(replaced ?? value), forHTTPHeaderField: name)
    }
  }

  if let defaultContentType = defaultContentType,
    request.value(forHTTPHeaderField: "Content-Type") == nil {
    request.setValue(defaultContentType, forHTTPHeaderField: "Content-Type")
  }

  return PreparedHttpRequest(request: request, warnings: warnings)
}

struct HttpRequestResult {
  var statusCode: Int?
  var error: String?
  var timedOut: Bool
  var skipped: Bool = false
  var durationMs: Int
  var warnings: [String] = []

  var success: Bool {
    if let statusCode = statusCode {
      return (200..<300).contains(statusCode)
    }
    return false
  }
}

// Written by URLSession's delegate queue, read by the waiting thread
final class HttpResponseBox: @unchecked Sendable {
  private let lock = NSLock()
  private var statusCode: Int?
  private var errorMessage: String?

  func set(statusCode: Int?, errorMessage: String?) {
    lock.lock()
    self.statusCode = statusCode
    self.errorMessage = errorMessage
    lock.unlock()
  }

  func get() -> (statusCode: Int?, errorMessage: String?) {
    lock.lock()
    defer { lock.unlock() }
    return (statusCode, errorMessage)
  }
}

func persistHttpRequestResult(
  result: HttpRequestResult,
  id: String?,
  url: String,
  method: String,
  triggeredBy: String,
  startedAt: Date
) {
  var record: [String: Any] = [
    "url": url,
    "method": method,
    "triggeredBy": triggeredBy,
    "startedAt": iso8601StringWithFractionalSeconds(startedAt),
    "finishedAt": iso8601StringWithFractionalSeconds(Date()),
    "durationMs": result.durationMs,
    "timedOut": result.timedOut,
    "skipped": result.skipped,
    "success": result.success
  ]
  if let statusCode = result.statusCode {
    record["statusCode"] = statusCode
  }
  if let error = result.error {
    record["error"] = error
  }
  if !result.warnings.isEmpty {
    record["warnings"] = result.warnings
  }
  if let id = id {
    record["id"] = id
    userDefaults?.set(record, forKey: "\(LAST_HTTP_REQUEST_KEY)_\(id)")
  }
  userDefaults?.set(record, forKey: LAST_HTTP_REQUEST_KEY)
}

// Sends the request and blocks the calling thread until it completes or the timeout passes.
// The completion handler runs on the session's own private queue, so waiting here can't
// deadlock, whichever thread (including main) the extension callback runs on.
@discardableResult
func sendHttpRequestAndWait(
  url: String,
  config: [String: Any],
  placeholders: [String: String?],
  triggeredBy: String,
  budget: HttpRequestBudget? = nil
) -> HttpRequestResult {
  let startedAt = Date()
  let budget = budget ?? HttpRequestBudget.forTrigger(triggeredBy)
  let remainingBudgetMs = budget.remainingMs
  let timeoutMs = min(
    httpRequestTimeoutMs(config: config, triggeredBy: triggeredBy), remainingBudgetMs)
  let id = config["id"] as? String

  func elapsedMs() -> Int {
    return Int((Date().timeIntervalSince(startedAt) * 1000).rounded())
  }

  guard let prepared = buildHttpRequest(url: url, config: config, placeholders: placeholders)
  else {
    let result = HttpRequestResult(
      statusCode: nil, error: "Invalid url", timedOut: false, durationMs: elapsedMs())
    persistHttpRequestResult(
      result: result, id: id, url: url, method: "", triggeredBy: triggeredBy,
      startedAt: startedAt)
    return result
  }

  let request = prepared.request
  let method = request.httpMethod ?? "GET"
  let resolvedUrl = request.url?.absoluteString ?? url

  if remainingBudgetMs < HTTP_REQUEST_MIN_BUDGET_MS {
    logger.error(
      "sendHttpRequest: skipped \(resolvedUrl, privacy: .public), time budget for this callback used up"
    )
    let result = HttpRequestResult(
      statusCode: nil, error: "skipped: budget", timedOut: false, skipped: true,
      durationMs: 0, warnings: prepared.warnings)
    persistHttpRequestResult(
      result: result, id: id, url: resolvedUrl, method: method, triggeredBy: triggeredBy,
      startedAt: startedAt)
    return result
  }

  let configuration = URLSessionConfiguration.ephemeral
  // the semaphore below enforces the real limit; these just keep URLSession from giving up first
  let sessionTimeout = Double(timeoutMs) / 1000 + 1
  configuration.timeoutIntervalForRequest = sessionTimeout
  configuration.timeoutIntervalForResource = sessionTimeout
  configuration.waitsForConnectivity = false

  let delegateQueue = OperationQueue()
  delegateQueue.maxConcurrentOperationCount = 1
  let session = URLSession(
    configuration: configuration, delegate: nil, delegateQueue: delegateQueue)

  let semaphore = DispatchSemaphore(value: 0)
  let response = HttpResponseBox()

  let task = session.dataTask(with: request) { _, urlResponse, error in
    response.set(
      statusCode: (urlResponse as? HTTPURLResponse)?.statusCode,
      errorMessage: error?.localizedDescription)
    semaphore.signal()
  }

  logger.log(
    "sendHttpRequest: \(method, privacy: .public) \(resolvedUrl, privacy: .public) (timeout \(timeoutMs)ms)"
  )
  task.resume()

  let timedOut = semaphore.wait(timeout: .now() + .milliseconds(timeoutMs)) == .timedOut

  if timedOut {
    task.cancel()
    session.invalidateAndCancel()
  } else {
    session.finishTasksAndInvalidate()
  }

  let (statusCode, errorMessage) = response.get()
  let result = HttpRequestResult(
    statusCode: timedOut ? nil : statusCode,
    error: timedOut ? "Timed out after \(timeoutMs)ms" : errorMessage,
    timedOut: timedOut,
    durationMs: elapsedMs(),
    warnings: prepared.warnings
  )
  budget.consume(ms: result.durationMs)

  if result.success {
    logger.log(
      "sendHttpRequest: \(resolvedUrl, privacy: .public) responded \(result.statusCode ?? 0) in \(result.durationMs)ms"
    )
  } else {
    logger.error(
      "sendHttpRequest: \(resolvedUrl, privacy: .public) failed, status \(result.statusCode ?? 0), error \(result.error ?? "none", privacy: .public)"
    )
  }

  persistHttpRequestResult(
    result: result, id: id, url: resolvedUrl, method: method, triggeredBy: triggeredBy,
    startedAt: startedAt)

  return result
}

@available(iOS 15.0, *)
struct FamilyActivitySelectionWithId {
  var selection: FamilyActivitySelection
  var id: String
}

@available(iOS 15.0, *)
struct FamilyActivitySelectionWithIdWithMatching {
  init(
    selection: FamilyActivitySelection,
    id: String,
    granularMatch: Bool,
    match: Bool,
    granularityCount: Int
  ) {
    self.selection = selection
    self.id = id
    self.granularMatch = granularMatch
    self.match = match
    self.granularityCount = granularityCount
  }

  init(
    selection: FamilyActivitySelectionWithId,
    granularMatch: Bool,
    match: Bool,
    granularityCount: Int
  ) {
    self.selection = selection.selection
    self.id = selection.id
    self.granularMatch = granularMatch
    self.match = match
    self.granularityCount = granularityCount
  }

  var selection: FamilyActivitySelection
  var id: String
  // indicates that the match is directly on the webDomain or application
  var granularMatch: Bool
  var match: Bool
  var granularityCount: Int
}

struct TextToReplaceWithOptionalSpecialTreatment {
  var textToReplace: String
  var specialTreatment: String?
}

func getTextToReplaceWithOptionalSpecialTreatment(_ stringToReplace: String)
  -> TextToReplaceWithOptionalSpecialTreatment {
  if stringToReplace.starts(with: "{") && stringToReplace.hasSuffix("}")
    && stringToReplace.contains(":") {
    // remove prefix and suffix
    let trimmed = String(stringToReplace.dropFirst().dropLast())
    // split on : and return first part
    let prefixAndPlaceholder = trimmed.split(separator: ":")
    return TextToReplaceWithOptionalSpecialTreatment(
      textToReplace: String(prefixAndPlaceholder[1]),
      specialTreatment: String(prefixAndPlaceholder[0]))
  }

  return TextToReplaceWithOptionalSpecialTreatment(
    textToReplace: stringToReplace
  )
}

func replacePlaceholdersInObject<T: Any>(
  _ object: [String: T], with placeholders: [String: String?]
) -> [String: T] {
  var retVal = object

  for (key, value) in object {
    if let value = value as? String {
      let textToReplaceWithOptionalSpecialTreatment = getTextToReplaceWithOptionalSpecialTreatment(
        value)
      if let specialTreatment = textToReplaceWithOptionalSpecialTreatment.specialTreatment {
        if specialTreatment == "asNumber" {
          if let placeholderValue = placeholders[
            textToReplaceWithOptionalSpecialTreatment.textToReplace] as? String {
            if let numberValue = Double(placeholderValue) {
              retVal[key] = numberValue as? T
            }
          }
        }
        if specialTreatment == "userDefaults" {
          if let value = userDefaults?.string(
            forKey: textToReplaceWithOptionalSpecialTreatment.textToReplace) {
            retVal[key] = value as? T
          }
        }
      } else {
        retVal[key] = replacePlaceholders(value, with: placeholders) as? T
      }
    }
  }

  return retVal
}

func replacePlaceholders(_ text: String, with placeholders: [String: String?]) -> String {
  let retVal = placeholders.reduce(text) { text, placeholder in
    text.replacingOccurrences(
      of: "{" + placeholder.key + "}", with: placeholder.value ?? placeholder.key)
  }

  return retVal
}

@available(iOS 15.0, *)
var store = ManagedSettingsStore()

@available(iOS 15.0, *)
func refreshManagedSettingsStore() {
  store = ManagedSettingsStore()
}

@available(iOS 16.0, *)
func clearAllManagedSettingsStoreSettings() {
  store.clearAllSettings()
}

enum WebContentFilterPolicyError: Error, LocalizedError {
  case missingPolicyPayload
  case missingPolicyType
  case invalidPolicyType(String)
  case invalidStringArray(fieldName: String)
  case missingRequiredDomains(fieldName: String)
  case tooManyDomains(fieldName: String, maxCount: Int)
  case emptyDomain(fieldName: String)
  case invalidDomain(fieldName: String, value: String)

  var errorDescription: String? {
    switch self {
    case .missingPolicyPayload:
      return "WebContentFilterPolicyError: missing required field `policy`."
    case .missingPolicyType:
      return "WebContentFilterPolicyError: missing required field `type`."
    case .invalidPolicyType(let value):
      return "WebContentFilterPolicyError: invalid policy type `\(value)`."
    case .invalidStringArray(let fieldName):
      return
        "WebContentFilterPolicyError: field `\(fieldName)` must be an array of strings when provided."
    case .missingRequiredDomains(let fieldName):
      return
        "WebContentFilterPolicyError: field `\(fieldName)` is required and must contain at least one domain."
    case .tooManyDomains(let fieldName, let maxCount):
      return
        "WebContentFilterPolicyError: field `\(fieldName)` can contain at most \(maxCount) domains."
    case .emptyDomain(let fieldName):
      return
        "WebContentFilterPolicyError: field `\(fieldName)` contains an empty domain after normalization."
    case .invalidDomain(let fieldName, let value):
      return
        "WebContentFilterPolicyError: field `\(fieldName)` contains invalid domain `\(value)`."
    }
  }
}

@available(iOS 15.0, *)
struct ParsedWebContentFilterPolicy {
  let type: String
  let policy: WebContentSettings.FilterPolicy
  let domains: [String]
  let exceptDomains: [String]
}

func clearWebContentFilterPolicyErrorMetadata() {
  userDefaults?.removeObject(forKey: WEB_CONTENT_FILTER_POLICY_LAST_ERROR_KEY)
}

func setWebContentFilterPolicyErrorMetadata(
  triggeredBy: String,
  error: Error,
  action: [String: Any]? = nil
) {
  let policy = action?["policy"] as? [String: Any]

  userDefaults?.set(
    [
      "triggeredBy": triggeredBy,
      "updatedAt": Date.now.ISO8601Format(),
      "error": error.localizedDescription,
      "actionType": action?["type"] as? String ?? "unknown",
      "policyType": policy?["type"] as? String ?? "unknown"
    ],
    forKey: WEB_CONTENT_FILTER_POLICY_LAST_ERROR_KEY
  )
}

func stringArrayFromPolicyInput(
  policyInput: [String: Any],
  key: String
) throws -> [String]? {
  guard let value = policyInput[key] else {
    return nil
  }

  guard let strings = value as? [String] else {
    throw WebContentFilterPolicyError.invalidStringArray(fieldName: key)
  }

  return strings
}

func normalizedWebDomain(
  from rawDomain: String,
  fieldName: String
) throws -> String {
  let trimmed = rawDomain.trimmingCharacters(in: .whitespacesAndNewlines)
  if trimmed.isEmpty {
    throw WebContentFilterPolicyError.emptyDomain(fieldName: fieldName)
  }

  let lowercased = trimmed.lowercased()
  let candidate = lowercased.contains("://") ? lowercased : "https://\(lowercased)"

  guard var normalizedDomain = URLComponents(string: candidate)?.host else {
    throw WebContentFilterPolicyError.invalidDomain(
      fieldName: fieldName,
      value: rawDomain
    )
  }

  normalizedDomain = normalizedDomain.trimmingCharacters(in: CharacterSet(charactersIn: "."))

  if normalizedDomain.isEmpty {
    throw WebContentFilterPolicyError.emptyDomain(fieldName: fieldName)
  }

  if normalizedDomain.contains(" ") {
    throw WebContentFilterPolicyError.invalidDomain(
      fieldName: fieldName,
      value: rawDomain
    )
  }

  if normalizedDomain.contains("/") || normalizedDomain.contains("?")
    || normalizedDomain.contains("#") {
    throw WebContentFilterPolicyError.invalidDomain(
      fieldName: fieldName,
      value: rawDomain
    )
  }

  // We intentionally don't enforce a TLD requirement here. Apple accepts domains
  // as strings, and callers may choose internal/single-label hostnames.
  return normalizedDomain
}

@available(iOS 15.0, *)
func parseWebDomains(
  rawDomains: [String],
  fieldName: String
) throws -> Set<WebDomain> {
  var normalizedDomains = Set<String>()

  for domain in rawDomains {
    normalizedDomains.insert(
      try normalizedWebDomain(from: domain, fieldName: fieldName)
    )
  }

  // Apply limits after normalization/deduplication so repeated values don't
  // count against Apple's 50-domain cap.
  if normalizedDomains.count > WEB_CONTENT_FILTER_POLICY_MAX_DOMAINS {
    throw WebContentFilterPolicyError.tooManyDomains(
      fieldName: fieldName,
      maxCount: WEB_CONTENT_FILTER_POLICY_MAX_DOMAINS
    )
  }

  var parsedDomains = Set<WebDomain>()
  for normalizedDomain in normalizedDomains {
    parsedDomains.insert(WebDomain(domain: normalizedDomain))
  }

  return parsedDomains
}

@available(iOS 15.0, *)
func parseRequiredWebDomains(
  policyInput: [String: Any],
  key: String
) throws -> Set<WebDomain> {
  guard let rawDomains = try stringArrayFromPolicyInput(policyInput: policyInput, key: key),
    !rawDomains.isEmpty
  else {
    throw WebContentFilterPolicyError.missingRequiredDomains(fieldName: key)
  }

  return try parseWebDomains(
    rawDomains: rawDomains,
    fieldName: key
  )
}

@available(iOS 15.0, *)
func sortedDomainStrings(domains: Set<WebDomain>) -> [String] {
  return domains.compactMap(\.domain).sorted()
}

@available(iOS 15.0, *)
func parseWebContentFilterPolicyInput(
  policyInput: [String: Any]
) throws -> ParsedWebContentFilterPolicy {
  guard let type = policyInput["type"] as? String else {
    throw WebContentFilterPolicyError.missingPolicyType
  }

  if type == "none" {
    return ParsedWebContentFilterPolicy(
      type: type,
      policy: .none,
      domains: [],
      exceptDomains: []
    )
  }

  if type == "auto" {
    let rawDomains = try stringArrayFromPolicyInput(policyInput: policyInput, key: "domains") ?? []
    let rawExceptDomains =
      try stringArrayFromPolicyInput(policyInput: policyInput, key: "exceptDomains") ?? []

    let domains = try parseWebDomains(
      rawDomains: rawDomains,
      fieldName: "domains"
    )
    let exceptDomains = try parseWebDomains(
      rawDomains: rawExceptDomains,
      fieldName: "exceptDomains"
    )

    return ParsedWebContentFilterPolicy(
      type: type,
      policy: .auto(domains, except: exceptDomains),
      domains: sortedDomainStrings(domains: domains),
      exceptDomains: sortedDomainStrings(domains: exceptDomains)
    )
  }

  if type == "specific" {
    let domains = try parseRequiredWebDomains(
      policyInput: policyInput,
      key: "domains"
    )
    return ParsedWebContentFilterPolicy(
      type: type,
      policy: .specific(domains),
      domains: sortedDomainStrings(domains: domains),
      exceptDomains: []
    )
  }

  if type == "all" {
    let rawExceptDomains =
      try stringArrayFromPolicyInput(policyInput: policyInput, key: "exceptDomains") ?? []
    let exceptDomains = try parseWebDomains(
      rawDomains: rawExceptDomains,
      fieldName: "exceptDomains"
    )
    return ParsedWebContentFilterPolicy(
      type: type,
      policy: .all(except: exceptDomains),
      domains: [],
      exceptDomains: sortedDomainStrings(domains: exceptDomains)
    )
  }

  throw WebContentFilterPolicyError.invalidPolicyType(type)
}

@available(iOS 15.0, *)
func setWebContentFilterPolicy(
  policyInput: [String: Any],
  triggeredBy: String
) throws {
  let parsedPolicy = try parseWebContentFilterPolicyInput(policyInput: policyInput)
  store.webContent.blockedByFilter = parsedPolicy.policy
  clearWebContentFilterPolicyErrorMetadata()

  userDefaults?.set(
    [
      "triggeredBy": triggeredBy,
      "updatedAt": Date.now.ISO8601Format(),
      "type": parsedPolicy.type,
      "domains": parsedPolicy.domains,
      "exceptDomains": parsedPolicy.exceptDomains
    ],
    forKey: WEB_CONTENT_FILTER_POLICY_LAST_UPDATE_KEY
  )
}

@available(iOS 15.0, *)
func clearWebContentFilterPolicy(
  triggeredBy: String
) {
  store.webContent.blockedByFilter = nil
  clearWebContentFilterPolicyErrorMetadata()

  userDefaults?.set(
    [
      "triggeredBy": triggeredBy,
      "updatedAt": Date.now.ISO8601Format(),
      "type": "none",
      "domains": [],
      "exceptDomains": []
    ],
    forKey: WEB_CONTENT_FILTER_POLICY_LAST_UPDATE_KEY
  )
}

@available(iOS 15.0, *)
func isWebContentFilterPolicyActive() -> Bool {
  // Intentionally read from the active ManagedSettingsStore instead of UserDefaults
  // metadata. This reflects the currently applied policy in the running process.
  guard let policy = store.webContent.blockedByFilter else {
    return false
  }

  if case .none = policy {
    return false
  }

  return true
}

@available(iOS 15.0, *)
func getFamilyActivitySelectionIds() -> [FamilyActivitySelectionWithId] {
  if let familyActivitySelectionIds = userDefaults?.dictionary(
    forKey: "familyActivitySelectionIds") {
    return familyActivitySelectionIds.compactMap { (key: String, value: Any) in
      if let familyActivitySelectionStr = value as? String {
        let activitySelection = deserializeFamilyActivitySelection(
          familyActivitySelectionStr: familyActivitySelectionStr)

        return FamilyActivitySelectionWithId(selection: activitySelection, id: key)
      }
      return nil
    }
  }
  return []
}

@available(iOS 15.0, *)
func getFamilyActivitySelectionById(id: String) -> FamilyActivitySelection? {
  if let familyActivitySelectionIds = userDefaults?.dictionary(
    forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY) {
    if let familyActivitySelectionStr = familyActivitySelectionIds[id] as? String {
      let activitySelection = deserializeFamilyActivitySelection(
        familyActivitySelectionStr: familyActivitySelectionStr
      )
      return activitySelection
    }
  }
  return nil
}

func removeFamilyActivitySelectionById(id: String) {
  if var familyActivitySelectionIds = userDefaults?.dictionary(
    forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY) {
    familyActivitySelectionIds.removeValue(forKey: id)

    userDefaults?
      .set(familyActivitySelectionIds, forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY)
  }
}

@available(iOS 15.0, *)
func setFamilyActivitySelectionById(id: String, activitySelection: FamilyActivitySelection) {
  let serialized = serializeFamilyActivitySelection(
    selection: activitySelection
  )

  if var familyActivitySelectionIds = userDefaults?.dictionary(
    forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY) {
    familyActivitySelectionIds[id] = serialized

    userDefaults?
      .set(familyActivitySelectionIds, forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY)
  } else {
    let dict = [
      id: serialized
    ]
    userDefaults?.set(dict, forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY)
  }
}

@available(iOS 15.0, *)
func renameFamilyActivitySelectionId(previousId: String, newId: String) {
  if var familyActivitySelectionIds = userDefaults?.dictionary(
    forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY) {
    familyActivitySelectionIds[newId] = familyActivitySelectionIds[previousId]
    familyActivitySelectionIds.removeValue(forKey: previousId)

    userDefaults?
      .set(familyActivitySelectionIds, forKey: FAMILY_ACTIVITY_SELECTION_ID_KEY)
  }
}

@available(iOS 15.0, *)
func tryGetActivitySelectionIdConfigKey(
  keyPrefix: String,
  applicationToken: ApplicationToken? = nil,
  webDomainToken: WebDomainToken? = nil,
  categoryToken: ActivityCategoryToken? = nil,
  onlyFamilySelectionIdsContainingMonitoredActivityNames: Bool = true
) -> String? {
  let familyActivitySelectionIds = getPossibleFamilyActivitySelectionIds(
    applicationToken: applicationToken,
    webDomainToken: webDomainToken,
    categoryToken: categoryToken,
    onlyFamilySelectionIdsContainingMonitoredActivityNames:
      onlyFamilySelectionIdsContainingMonitoredActivityNames,
    sortByGranularity: true
  )

  let activitySelection = familyActivitySelectionIds.first {
    (activitySelectionPair) in
    return userDefaults?.dictionary(
      forKey: keyPrefix + "_" + activitySelectionPair.id
    ) != nil
  }

  return activitySelection != nil ? keyPrefix + "_" + activitySelection!.id : nil
}

@available(iOS 15.0, *)
func getActivitySelectionPrefixedConfigFromUserDefaults(
  keyPrefix: String,
  fallbackKey: String,
  applicationToken: ApplicationToken? = nil,
  webDomainToken: WebDomainToken? = nil,
  categoryToken: ActivityCategoryToken? = nil
) -> [String: Any]? {
  if let configKey = tryGetActivitySelectionIdConfigKey(
    keyPrefix: keyPrefix,
    applicationToken: applicationToken,
    webDomainToken: webDomainToken,
    categoryToken: categoryToken
  ) {
    if let config = userDefaults?.dictionary(forKey: configKey) {
      return config
    }
  }

  return userDefaults?.dictionary(forKey: fallbackKey)
}

@available(iOS 15.0, *)
var center = DeviceActivityCenter()

@available(iOS 15.0, *)
func getPossibleFamilyActivitySelectionIds(
  applicationToken: ApplicationToken? = nil,
  webDomainToken: WebDomainToken? = nil,
  categoryToken: ActivityCategoryToken? = nil,
  onlyFamilySelectionIdsContainingMonitoredActivityNames: Bool = true,
  sortByGranularity: Bool = true
) -> [FamilyActivitySelectionWithIdWithMatching] {
  let familyActivitySelectionIds = getFamilyActivitySelectionIds()
  let monitoredActivities =
    onlyFamilySelectionIdsContainingMonitoredActivityNames ? center.activities : []

  let idsWithMatchings = familyActivitySelectionIds.map({ (activitySelection) in
    if onlyFamilySelectionIdsContainingMonitoredActivityNames {
      let isActivityMonitored = monitoredActivities.contains(where: {
        return $0.self.rawValue.contains(activitySelection.id)
      })

      if !isActivityMonitored {
        return FamilyActivitySelectionWithIdWithMatching(
          selection: activitySelection,
          granularMatch: false,
          match: false,
          granularityCount: 0
        )
      }
    }

    if let applicationToken = applicationToken {
      if activitySelection.selection.applicationTokens.contains(applicationToken) {
        return FamilyActivitySelectionWithIdWithMatching(
          selection: activitySelection,
          granularMatch: true,
          match: true,
          granularityCount: activitySelection.selection.applicationTokens.count
        )
      }
    }

    if let webDomainToken = webDomainToken {
      if activitySelection.selection.webDomainTokens.contains(webDomainToken) {
        return FamilyActivitySelectionWithIdWithMatching(
          selection: activitySelection,
          granularMatch: true,
          match: true,
          granularityCount: activitySelection.selection.webDomainTokens.count
        )
      }
    }

    if let categoryToken = categoryToken {
      if activitySelection.selection.categoryTokens.contains(categoryToken) {
        return FamilyActivitySelectionWithIdWithMatching(
          selection: activitySelection,
          granularMatch: false,
          match: true,
          granularityCount: activitySelection.selection.categoryTokens.count
        )
      }
    }

    return FamilyActivitySelectionWithIdWithMatching(
      selection: activitySelection,
      granularMatch: false,
      match: false,
      granularityCount: 0
    )
  })

  let ids = idsWithMatchings.filter({ (activitySelection) in
    return activitySelection.match
  })

  return ids.sorted { selection1, selection2 in
    if selection1.granularMatch != selection2.granularMatch {
      return selection1.granularMatch && !selection2.granularMatch
    }
    return selection1.granularityCount < selection2.granularityCount
  }
}

@available(iOS 15.0, *)
func deserializeFamilyActivitySelection(familyActivitySelectionStr: String)
  -> FamilyActivitySelection {
  var activitySelection = FamilyActivitySelection()

  let decoder = JSONDecoder()
  let data = Data(base64Encoded: familyActivitySelectionStr)
  do {
    activitySelection = try decoder.decode(FamilyActivitySelection.self, from: data!)
  } catch {
    logger.log("decode error \(error.localizedDescription, privacy: .public)")
  }

  return activitySelection
}

@available(iOS 15.0, *)
func serializeFamilyActivitySelection(selection: FamilyActivitySelection) -> String {
  let encoder = JSONEncoder()
  do {
    let json = try encoder.encode(selection)
    let jsonString = json.base64EncodedString()

    return jsonString
  } catch {
    return ""
  }
}

@available(iOS 15.0, *)
func enableBlockAllMode(triggeredBy: String) {
  userDefaults?.set(true, forKey: IS_BLOCKING_ALL)

  updateBlock(triggeredBy: triggeredBy)
}

@available(iOS 15.0, *)
func disableBlockAllMode(triggeredBy: String) {
  userDefaults?
    .removeObject(forKey: IS_BLOCKING_ALL)

  updateBlock(triggeredBy: triggeredBy)
}

@available(iOS 15.0, *)
func setsIncludesEntireCategory(
  _ selection1: FamilyActivitySelection, _ selection2: FamilyActivitySelection
)
  -> Bool {
  if #available(iOS 15.2, *) {
    let selection1Safe = selection1.includeEntireCategory || selection1.categoryTokens.count == 0

    let selection2Safe = selection2.includeEntireCategory || selection2.categoryTokens.count == 0

    return selection1Safe && selection2Safe
  }

  return false
}

@available(iOS 15.0, *)
func intersection(_ selection1: FamilyActivitySelection, _ selection2: FamilyActivitySelection)
  -> FamilyActivitySelection {
  let applicationTokens = selection1.applicationTokens.intersection(
    selection2.applicationTokens
  )

  let domainTokens = selection1.webDomainTokens.intersection(
    selection2.webDomainTokens
  )

  let categoryTokens = selection1.categoryTokens.intersection(
    selection2.categoryTokens
  )

  let includeEntireCategory = setsIncludesEntireCategory(
    selection1,
    selection2
  )

  var selection = FamilyActivitySelection(
    includeEntireCategory: includeEntireCategory
  )

  selection.applicationTokens = applicationTokens
  selection.webDomainTokens = domainTokens
  selection.categoryTokens = categoryTokens

  return selection
}

@available(iOS 15.0, *)
func symmetricDifference(
  _ selection1: FamilyActivitySelection, _ selection2: FamilyActivitySelection
) -> FamilyActivitySelection {
  let applicationTokens = selection1.applicationTokens.symmetricDifference(
    selection2.applicationTokens
  )

  let domainTokens = selection1.webDomainTokens.symmetricDifference(
    selection2.webDomainTokens
  )

  let categoryTokens = selection1.categoryTokens.symmetricDifference(
    selection2.categoryTokens
  )

  let includeEntireCategory = setsIncludesEntireCategory(
    selection1,
    selection2
  )

  var selection = FamilyActivitySelection(
    includeEntireCategory: includeEntireCategory
  )

  selection.applicationTokens = applicationTokens
  selection.webDomainTokens = domainTokens
  selection.categoryTokens = categoryTokens

  return selection
}

@available(iOS 15.0, *)
func difference(_ selection1: FamilyActivitySelection, _ selection2: FamilyActivitySelection)
  -> FamilyActivitySelection {
  let applicationTokens = selection1.applicationTokens.subtracting(
    selection2.applicationTokens
  )

  let domainTokens = selection1.webDomainTokens.subtracting(
    selection2.webDomainTokens
  )

  let categoryTokens = selection1.categoryTokens.subtracting(
    selection2.categoryTokens
  )

  let includeEntireCategory = setsIncludesEntireCategory(
    selection1,
    selection2
  )

  var selection = FamilyActivitySelection(
    includeEntireCategory: includeEntireCategory
  )

  selection.applicationTokens = applicationTokens
  selection.webDomainTokens = domainTokens
  selection.categoryTokens = categoryTokens

  return selection
}

@available(iOS 15.0, *)
func union(_ selection1: FamilyActivitySelection, _ selection2: FamilyActivitySelection)
  -> FamilyActivitySelection {
  let applicationTokens = selection1.applicationTokens.union(
    selection2.applicationTokens
  )

  let domainTokens = selection1.webDomainTokens.union(
    selection2.webDomainTokens
  )

  let categoryTokens = selection1.categoryTokens.union(
    selection2.categoryTokens
  )

  let includeEntireCategory = setsIncludesEntireCategory(
    selection1,
    selection2
  )

  var selection = FamilyActivitySelection(
    includeEntireCategory: includeEntireCategory
  )

  selection.applicationTokens = applicationTokens
  selection.webDomainTokens = domainTokens
  selection.categoryTokens = categoryTokens

  return selection
}

@available(iOS 15.0, *)
func parseActivitySelectionInput(input: [String: Any]) -> FamilyActivitySelection {
  if let currentBlocklist = input["currentBlocklist"] as? Bool {
    if currentBlocklist {
      return getCurrentBlocklist()
    }
  }
  if let currentWhitelist = input["currentWhitelist"] as? Bool {
    if currentWhitelist {
      return getCurrentWhitelist()
    }
  }
  if let activitySelectionId = input["activitySelectionId"] as? String {
    if let selection = getFamilyActivitySelectionById(id: activitySelectionId) {
      return selection
    }
  }

  if let activitySelectionToken = input["activitySelectionToken"] as? String {
    return deserializeFamilyActivitySelection(
      familyActivitySelectionStr: activitySelectionToken
    )
  }

  return FamilyActivitySelection()
}

@available(iOS 15.0, *)
func getCurrentWhitelist() -> FamilyActivitySelection {
  let currentWhitelistSelectionSerialized = userDefaults?
    .string(forKey: CURRENT_WHITELIST_KEY)

  if let currentWhitelistSelectionSerialized = currentWhitelistSelectionSerialized {
    return deserializeFamilyActivitySelection(
      familyActivitySelectionStr: currentWhitelistSelectionSerialized)
  }

  return FamilyActivitySelection()
}

@available(iOS 15.0, *)
func isShieldActive() -> Bool {
  let shield = store.shield

  let applications = shield.applications ?? Set()
  let webDomains = shield.webDomains ?? Set()

  let areAnyApplicationsShielded = applications.count > 0
  let areAnyWebDomainsShielded = webDomains.count > 0
  let areAnyApplicationCategoriesShielded =
    shield.applicationCategories != nil
    && shield.applicationCategories
      != ShieldSettings.ActivityCategoryPolicy<Application>.none
    && shield.applicationCategories
      != ShieldSettings.ActivityCategoryPolicy<Application>.specific(Set(), except: Set())
  let areAnyWebDomainCategoriesShielded =
    shield.webDomainCategories != nil
    && shield.webDomainCategories != ShieldSettings.ActivityCategoryPolicy<WebDomain>.none
    && shield.webDomainCategories
      != ShieldSettings.ActivityCategoryPolicy<WebDomain>
      .specific(Set(), except: Set())

  return areAnyApplicationsShielded
    || areAnyWebDomainsShielded
    || areAnyApplicationCategoriesShielded
    || areAnyWebDomainCategoriesShielded
}

@available(iOS 15.0, *)
func clearWhitelist() {
  userDefaults?
    .removeObject(forKey: CURRENT_WHITELIST_KEY)
}

@available(iOS 15.0, *)
func resetBlocks(triggeredBy: String) {
  userDefaults?
    .removeObject(forKey: CURRENT_BLOCKLIST_KEY)

  updateBlock(triggeredBy: triggeredBy)
}

@available(iOS 15.0, *)
func getCurrentBlocklist() -> FamilyActivitySelection {
  let currentBlockedSelectionSerialized = userDefaults?
    .string(forKey: CURRENT_BLOCKLIST_KEY)

  if let currentBlockedSelectionSerialized = currentBlockedSelectionSerialized {
    return deserializeFamilyActivitySelection(
      familyActivitySelectionStr: currentBlockedSelectionSerialized)
  }

  return FamilyActivitySelection()
}

func isBlockingAllModeEnabled() -> Bool {
  let isBlockingAll = userDefaults?.bool(forKey: IS_BLOCKING_ALL) ?? false

  return isBlockingAll
}

@available(iOS 15.0, *)
func saveCurrentBlocklist(blocklist: FamilyActivitySelection) {
  userDefaults?
    .set(
      serializeFamilyActivitySelection(selection: blocklist),
      forKey: CURRENT_BLOCKLIST_KEY
    )
}

@available(iOS 15.0, *)
func saveCurrentWhitelist(whitelist: FamilyActivitySelection) {
  userDefaults?
    .set(
      serializeFamilyActivitySelection(selection: whitelist),
      forKey: CURRENT_WHITELIST_KEY
    )
}

@available(iOS 15.0, *)
func addSelectionToWhitelistAndUpdateBlock(
  whitelistSelection: FamilyActivitySelection,
  triggeredBy: String
) {
  let currentWhitelist = getCurrentWhitelist()

  let updatedWhitelist = union(whitelistSelection, currentWhitelist)

  saveCurrentWhitelist(whitelist: updatedWhitelist)

  updateBlock(triggeredBy: triggeredBy)
}

struct WhitelistSelectionWithoutEntireCategoryError: Error {

}

struct TryingToBlockSelectionWhenBlockModeIsEnabledError: Error {

}

@available(iOS 15.0, *)
func removeSelectionFromWhitelistAndUpdateBlock(
  selection: FamilyActivitySelection,
  triggeredBy: String
) {
  let currentWhitelist = getCurrentWhitelist()

  let updatedWhitelist = difference(currentWhitelist, selection)

  saveCurrentWhitelist(whitelist: updatedWhitelist)

  updateBlock(triggeredBy: triggeredBy)
}

@available(iOS 15.0, *)
func blockSelectedApps(
  blockSelection: FamilyActivitySelection,
  triggeredBy: String
) {
  let currentBlocklist = getCurrentBlocklist()

  let updatedBlocklist = union(blockSelection, currentBlocklist)

  saveCurrentBlocklist(blocklist: updatedBlocklist)

  updateBlock(triggeredBy: triggeredBy)
}

@available(iOS 15.0, *)
func updateBlock(triggeredBy: String) {
  let blockingAllModeEnabled = isBlockingAllModeEnabled()
  let currentBlocklist = getCurrentBlocklist()
  let currentWhitelist = getCurrentWhitelist()

  userDefaults?.set(
    [
      "triggeredBy": triggeredBy,
      "blockedAt": Date.now.ISO8601Format(),
      "blockingAllModeEnabled": blockingAllModeEnabled,
      "blocklistAppCount": currentBlocklist.applicationTokens.count,
      "blocklistWebDomainCount": currentBlocklist.webDomainTokens.count,
      "blocklistCategoryCount": currentBlocklist.categoryTokens.count,
      "whitelistAppCount": currentWhitelist.applicationTokens.count,
      "whitelistWebDomainCount": currentWhitelist.webDomainTokens.count,
      "whitelistCategoryCount": currentWhitelist.categoryTokens.count
    ], forKey: "lastBlockUpdate")

  updateBlockInternal(
    isBlockingAllModeEnabled: blockingAllModeEnabled,
    currentBlocklist: currentBlocklist,
    currentWhitelist: currentWhitelist
  )
}

@available(iOS 15.0, *)
func updateBlockInternal(
  isBlockingAllModeEnabled: Bool,
  currentBlocklist: FamilyActivitySelection,
  currentWhitelist: FamilyActivitySelection
) {
  if isBlockingAllModeEnabled {
    store.shield.applicationCategories = .all(
      except: currentWhitelist.applicationTokens
    )
    store.shield.webDomainCategories = .all(
      except: currentWhitelist.webDomainTokens
    )

    return
  }

  let blocklistWithoutWhiteListOverlap: FamilyActivitySelection = difference(
    currentBlocklist,
    currentWhitelist
  )

  store.shield.applications = blocklistWithoutWhiteListOverlap.applicationTokens

  store.shield.webDomains = blocklistWithoutWhiteListOverlap.webDomainTokens

  if blocklistWithoutWhiteListOverlap.categoryTokens.count > 0 {
    store.shield.applicationCategories = .specific(
      blocklistWithoutWhiteListOverlap.categoryTokens,
      except: currentWhitelist.applicationTokens
    )
    store.shield.webDomainCategories = .specific(
      blocklistWithoutWhiteListOverlap.categoryTokens,
      except: currentWhitelist.webDomainTokens
    )
  } else {
    store.shield.applicationCategories = nil
    store.shield.webDomainCategories = nil
  }
}

@available(iOS 15.0, *)
func unblockSelection(
  removeSelection: FamilyActivitySelection,
  triggeredBy: String
) {
  let currentBlocklist = getCurrentBlocklist()

  let updatedBlocklist = difference(currentBlocklist, removeSelection)

  saveCurrentBlocklist(blocklist: updatedBlocklist)

  updateBlock(triggeredBy: triggeredBy)
}

func getColor(color: [String: Double]?) -> UIColor? {
  if let color = color {
    let red = color["red"] ?? 0
    let green = color["green"] ?? 0
    let blue = color["blue"] ?? 0
    let alpha = color["alpha"] ?? 1

    return UIColor(
      red: red / 255,
      green: green / 255,
      blue: blue / 255,
      alpha: alpha
    )
  }

  return nil
}

func userDefaultKeyForEvent(activityName: String, callbackName: String, eventName: String? = nil)
  -> String {

  let fullEventName =
    eventName == nil
    ? "events_\(activityName)_\(callbackName)"
    : "events_\(activityName)_\(callbackName)_\(eventName!)"

  return fullEventName
}

func persistToUserDefaults(activityName: String, callbackName: String, eventName: String? = nil) {
  let now = (Date().timeIntervalSince1970 * 1000).rounded()

  let fullEventName = userDefaultKeyForEvent(
    activityName: activityName,
    callbackName: callbackName,
    eventName: eventName
  )

  userDefaults?.set(now, forKey: fullEventName)

  CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
}

func isHigherEvent(eventName: String, higherThan: String) -> Bool {
  if let eventNameNum = Double(eventName), let higherThanNum = Double(higherThan) {
    return eventNameNum > higherThanNum
  } else {
    return eventName.localizedCompare(higherThan) == .orderedDescending
  }
}

func removePrefixIfPresent(key: String, prefix: String) -> String {
  if key.hasPrefix(prefix) {
    return String(key.dropFirst(prefix.count))
  }

  return key
}

func hasHigherTriggeredEvent(
  activityName: String,
  callbackName: String,
  eventName: String,
  afterDate: Double
) -> Bool {
  let prefix = "events_\(activityName)_\(callbackName)_"

  if let actualDict = userDefaults?.dictionaryRepresentation() {
    let foundHigherEvent = actualDict.contains(where: { (key: String, value: Any) in
      if let triggeredAt = value as? Double {
        return
          key
          .starts(
            with: prefix
          )
          && triggeredAt > afterDate
          && isHigherEvent(
            eventName: removePrefixIfPresent(key: key, prefix: prefix),
            higherThan: eventName
          )
      }
      return false
    })

    if foundHigherEvent {
      return true
    }
  }

  return false
}

func isEqual(
  _ selection1: FamilyActivitySelection,
  _ selection2: FamilyActivitySelection
) -> Bool {
  let diff = symmetricDifference(selection1, selection2)
  return diff.categoryTokens.isEmpty && diff.applicationTokens.isEmpty
    && diff.webDomainTokens.isEmpty
}

func shouldExecuteAction(
  skipIfAlreadyTriggeredAfter: Double?,
  skipIfLargerEventRecordedAfter: Double?,
  skipIfAlreadyTriggeredWithinMS: Double?,
  skipIfLargerEventRecordedWithinMS: Double?,
  neverTriggerBefore: Double?,
  skipIfLargerEventRecordedSinceIntervalStarted: Bool?,
  skipIfAlreadyTriggeredBefore: Double?,
  skipIfAlreadyTriggeredBetweenFromDate: Double?,
  skipIfAlreadyTriggeredBetweenToDate: Double?,
  skipIfWhitelistOrBlacklistIsUnchanged: Bool?,
  originalWhitelist: FamilyActivitySelection,
  originalBlocklist: FamilyActivitySelection,
  activityName: String,
  callbackName: String,
  eventName: String?
) -> Bool {
  if let neverTriggerBefore = neverTriggerBefore {
    let now = Date().timeIntervalSince1970 * 1000
    if now < neverTriggerBefore {
      return false
    }
  }

  if let skipIfWhitelistOrBlacklistIsUnchanged = skipIfWhitelistOrBlacklistIsUnchanged {
    if skipIfWhitelistOrBlacklistIsUnchanged {
      let whitelistIsEqual = isEqual(originalWhitelist, getCurrentWhitelist())
      let blocklistIsEqual = isEqual(originalBlocklist, getCurrentBlocklist())
      if whitelistIsEqual && blocklistIsEqual {
        return false
      }
    }
  }

  if let skipIfAlreadyTriggeredAfter = skipIfAlreadyTriggeredAfter {
    if let lastTriggeredAt = getLastTriggeredTimeFromUserDefaults(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName
    ) {
      if lastTriggeredAt > skipIfAlreadyTriggeredAfter {
        logger.log(
          "skipping executing actions for \(callbackName, privacy: .public)\(eventName ?? "", privacy: .public) because the last triggered time is after \(skipIfAlreadyTriggeredAfter, privacy: .public)"
        )
        return false
      }
    }
  }

  if skipIfAlreadyTriggeredBetweenFromDate != nil || skipIfAlreadyTriggeredBetweenToDate != nil {
    let skipIfAlreadyTriggeredBetweenFromDate =
      skipIfAlreadyTriggeredBetweenFromDate ?? Date.distantPast.timeIntervalSince1970 * 1000
    let skipIfAlreadyTriggeredBetweenToDate =
      skipIfAlreadyTriggeredBetweenToDate ?? Date.distantFuture.timeIntervalSince1970 * 1000

    if let lastTriggeredAt = getLastTriggeredTimeFromUserDefaults(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName
    ) {
      if lastTriggeredAt >= skipIfAlreadyTriggeredBetweenFromDate
        && lastTriggeredAt <= skipIfAlreadyTriggeredBetweenToDate {
        logger.log(
          "skipping executing actions for \(callbackName, privacy: .public)\(eventName ?? "", privacy: .public) because the last triggered time is between \(skipIfAlreadyTriggeredBetweenFromDate, privacy: .public) and \(skipIfAlreadyTriggeredBetweenToDate, privacy: .public)"
        )
        return false
      }
    }
  }

  if let skipIfAlreadyTriggeredBefore = skipIfAlreadyTriggeredBefore {
    if let lastTriggeredAt = getLastTriggeredTimeFromUserDefaults(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName
    ) {
      if lastTriggeredAt < skipIfAlreadyTriggeredBefore {
        logger.log(
          "skipping executing actions for \(callbackName, privacy: .public)\(eventName ?? "", privacy: .public) because the last triggered time is after \(skipIfAlreadyTriggeredBefore, privacy: .public)"
        )
        return false
      }
    }
  }

  if let skipIfLargerEventRecordedAfter = skipIfLargerEventRecordedAfter, let eventName = eventName {
    if hasHigherTriggeredEvent(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName,
      afterDate: skipIfLargerEventRecordedAfter
    ) {
      logger.log(
        "skipping executing actions for \(eventName, privacy: .public) because a larger event triggered after \(skipIfLargerEventRecordedAfter, privacy: .public)"
      )
      return false
    }
  }

  if let skipIfAlreadyTriggeredWithinMS = skipIfAlreadyTriggeredWithinMS {
    if let lastTriggeredAt = getLastTriggeredTimeFromUserDefaults(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName
    ) {
      let skipIfAlreadyTriggeredAfter =
        Date().timeIntervalSince1970 * 1000 - skipIfAlreadyTriggeredWithinMS
      if lastTriggeredAt > skipIfAlreadyTriggeredAfter {
        logger.log(
          "skipping executing actions for \(callbackName, privacy: .public)\(eventName ?? "", privacy: .public) because the last triggered time is after \(skipIfAlreadyTriggeredAfter, privacy: .public)"
        )
        return false
      }
    }
  }

  if let skipIfLargerEventRecordedWithinMS = skipIfLargerEventRecordedWithinMS,
    let eventName = eventName {
    let skipIfLargerEventRecordedAfter =
      Date().timeIntervalSince1970 * 1000 - skipIfLargerEventRecordedWithinMS
    if hasHigherTriggeredEvent(
      activityName: activityName,
      callbackName: callbackName,
      eventName: eventName,
      afterDate: skipIfLargerEventRecordedAfter
    ) {
      logger.log(
        "skipping executing actions for \(eventName, privacy: .public) because a larger event triggered after \(skipIfLargerEventRecordedAfter, privacy: .public)"
      )
      return false
    }
  }

  if let skipIfLargerEventRecordedSinceIntervalStarted =
    skipIfLargerEventRecordedSinceIntervalStarted, let eventName = eventName {
    if skipIfLargerEventRecordedSinceIntervalStarted {
      if let skipIfLargerEventRecordedAfter = getLastTriggeredTimeFromUserDefaults(
        activityName: activityName,
        callbackName: "intervalDidStart"
      ) {
        if hasHigherTriggeredEvent(
          activityName: activityName,
          callbackName: callbackName,
          eventName: eventName,
          afterDate: skipIfLargerEventRecordedAfter
        ) {
          logger.log(
            "skipping executing actions for \(eventName, privacy: .public) because a larger event triggered after \(skipIfLargerEventRecordedAfter, privacy: .public)"
          )
          return false
        }
      }
    }
  }

  return true
}

func getLastTriggeredTimeFromUserDefaults(
  activityName: String, callbackName: String, eventName: String? = nil
) -> Double? {

  let fullEventName = userDefaultKeyForEvent(
    activityName: activityName,
    callbackName: callbackName,
    eventName: eventName
  )

  let val = userDefaults?.object(forKey: fullEventName)

  return val as? Double
}

func getAppGroupDirectory() -> URL? {
  if let appGroup = appGroup {
    let fileManager = FileManager.default
    let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    return container
  }
  return nil
}

@available(iOS 15.0, *)
func startMonitoringAction(
  activityName: String,
  deviceActivityEvents: [[String: Any]],
  intervalStartDelayMs: Int?,
  intervalEndDelayMs: Int?,
  triggeredBy: String
) {
  // Create date components for schedule
  let now = Date()
  let calendar = Calendar.current

  var intervalStart = DateComponents()
  var intervalEnd = DateComponents()

  if let startDelayMs = intervalStartDelayMs {
    let startDate = now.addingTimeInterval(TimeInterval(startDelayMs) / 1000.0)
    intervalStart = calendar.dateComponents([.hour, .minute, .second], from: startDate)
  }

  if let endDelayMs = intervalEndDelayMs {
    let endDate = now.addingTimeInterval(TimeInterval(endDelayMs) / 1000.0)
    intervalEnd = calendar.dateComponents([.hour, .minute, .second], from: endDate)
  } else {
    // Default to 24 hours from start if not specified
    let defaultEndMs = (intervalStartDelayMs ?? 0) + (24 * 60 * 60 * 1000)
    let endDate = now.addingTimeInterval(TimeInterval(defaultEndMs) / 1000.0)
    intervalEnd = calendar.dateComponents([.hour, .minute, .second], from: endDate)
  }

  let schedule = DeviceActivitySchedule(
    intervalStart: intervalStart,
    intervalEnd: intervalEnd,
    repeats: false
  )

  // Create DeviceActivityEvent dictionary
  var eventDict: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]

  for eventData in deviceActivityEvents {
    guard let eventName = eventData["eventName"] as? String,
      let threshold = eventData["threshold"] as? [String: Any],
      let familyActivitySelection = eventData["familyActivitySelection"] as? String
    else {
      continue
    }

    let selection = deserializeFamilyActivitySelection(
      familyActivitySelectionStr: familyActivitySelection)

    // Convert threshold to DateComponents
    var thresholdComponents = DateComponents()
    if let hour = threshold["hour"] as? Int { thresholdComponents.hour = hour }
    if let minute = threshold["minute"] as? Int { thresholdComponents.minute = minute }
    if let second = threshold["second"] as? Int { thresholdComponents.second = second }

    let includesPastActivity = eventData["includesPastActivity"] as? Bool ?? false

    var event: DeviceActivityEvent
    if #available(iOS 17.4, *) {
      event = DeviceActivityEvent(
        applications: selection.applicationTokens,
        categories: selection.categoryTokens,
        webDomains: selection.webDomainTokens,
        threshold: thresholdComponents,
        includesPastActivity: includesPastActivity
      )
    } else {
      event = DeviceActivityEvent(
        applications: selection.applicationTokens,
        categories: selection.categoryTokens,
        webDomains: selection.webDomainTokens,
        threshold: thresholdComponents
      )
    }

    eventDict[DeviceActivityEvent.Name(eventName)] = event
  }

  let activityName = DeviceActivityName(activityName)

  do {
    try center.startMonitoring(activityName, during: schedule, events: eventDict)
    logger.log(
      "✅ Successfully started monitoring activity: \(activityName.rawValue, privacy: .public) from \(triggeredBy, privacy: .public)"
    )
  } catch {
    logger.log(
      "❌ Failed to start monitoring activity: \(activityName.rawValue, privacy: .public) - \(error.localizedDescription, privacy: .public)"
    )
  }
}

@available(iOS 15.0, *)
func stopMonitoringAction(
  activityNames: [String]?,
  triggeredBy: String
) {
  if let activityNames = activityNames {
    // Stop specific activities
    let deviceActivityNames = activityNames.map { DeviceActivityName($0) }
    center.stopMonitoring(deviceActivityNames)
    logger.log(
      "✅ Successfully stopped monitoring activities: \(activityNames.joined(separator: ", "), privacy: .public) from \(triggeredBy, privacy: .public)"
    )
  } else {
    // Stop all monitoring
    center.stopMonitoring()
    logger.log("✅ Successfully stopped all monitoring from \(triggeredBy, privacy: .public)")
  }
}
