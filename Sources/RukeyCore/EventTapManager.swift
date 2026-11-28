import AppKit
import CoreGraphics
import Foundation

public final class EventTapManager: @unchecked Sendable {
  let detector: Detector
  let fixEngine: FixEngine
  public let undoManager: RukeyUndoManager
  let secureMonitor: SecureInputMonitor
  public let inputSourceManager: InputSourceManager
  let bufferManager: BufferManager
  public var logger = RukeyLogger(isVerbose: false)

  private var eventTap: CFMachPort?
  private var runLoopSource: CFRunLoopSource?
  private var isRunning: Bool = false
  private var workspaceObserver: NSObjectProtocol?
  private var optionPressPending: Bool = false
  private var optionUsedInCombination: Bool = false
  public var onCorrection: ((CorrectionDecision) -> Void)?
  public var onOptionToggle: ((_ from: Language, _ to: Language) -> Void)?
  public var onOptionUndo: ((_ from: Language, _ restored: String) -> Void)?
  public var onOptionIgnored: ((_ reason: String) -> Void)?

  public init(
    detector: Detector,
    fixEngine: FixEngine = FixEngine(),
    undoManager: RukeyUndoManager = RukeyUndoManager(),
    secureMonitor: SecureInputMonitor = SecureInputMonitor.shared,
    inputSourceManager: InputSourceManager = InputSourceManager.shared
  ) {
    self.detector = detector
    self.fixEngine = fixEngine
    self.undoManager = undoManager
    self.secureMonitor = secureMonitor
    self.inputSourceManager = inputSourceManager
    self.bufferManager = BufferManager()
    self.workspaceObserver = NotificationCenter.default.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: nil
    ) { [weak self] notification in
      guard let self else { return }
      var bundleID: String?
      if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
        bundleID = app.bundleIdentifier
      } else if let app = notification.object as? NSRunningApplication {
        bundleID = app.bundleIdentifier
      } else {
        bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
      }
      self.secureMonitor.noteFrontmostBundleID(bundleID)
      self.bufferManager.reset()
      self.undoManager.clear()
      // An Option held across the switch must not fire a tap in the new app.
      self.optionPressPending = false
      self.optionUsedInCombination = false
    }
  }

  deinit {
    // The tap callback holds `self` unretained, so a live tap outliving the
    // manager would call into freed memory.
    stop()
    if let observer = workspaceObserver {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  /// Verifies if accessibility permissions are granted.
  public static func checkAccessibilityPermissions(prompt: Bool = true) -> Bool {
    let promptKey = "AXTrustedCheckOptionPrompt" as CFString
    let options = [promptKey: prompt] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
  }

  /// Starts the global event tap.
  public func start() -> Bool {
    guard !isRunning else { return true }

    let selfPtr = Unmanaged.passUnretained(self).toOpaque()

    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: TapPolicy.eventMask,
        callback: { (proxy, type, event, refcon) -> Unmanaged<CGEvent>? in
          guard let refcon = refcon else {
            return Unmanaged.passRetained(event)
          }
          let manager = Unmanaged<EventTapManager>.fromOpaque(refcon)
            .takeUnretainedValue()
          return manager.handleEvent(proxy: proxy, type: type, event: event)
        },
        userInfo: selfPtr
      )
    else {
      return false
    }

    self.eventTap = tap
    let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
    self.runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    self.isRunning = true

    return true
  }

  /// Stops the event tap and cleans up run loop sources.
  public func stop() {
    guard isRunning, let tap = eventTap else { return }
    CGEvent.tapEnable(tap: tap, enable: false)
    if let source = runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    }
    self.eventTap = nil
    self.runLoopSource = nil
    self.isRunning = false
  }

  private func pass(_ event: CGEvent) -> Unmanaged<CGEvent>? {
    Unmanaged.passRetained(event)
  }

  private func logCorrection(_ decision: CorrectionDecision) {
    logger.info(
      "[Auto-Correct] '\(decision.originalText)' -> '\(decision.convertedText)' "
        + "(\(decision.sourceLanguage.rawValue) -> \(decision.targetLanguage.rawValue), "
        + "rule: \(decision.triggerRule))")
  }

  // MARK: - Option (Alt) handling

  /// Returns non-nil only when the event was fully consumed (never for flagsChanged —
  /// swallowing Option keyDown desyncs the system modifier state and leaves Option stuck).
  private func handleFlagsChanged(keyCode: Int64, flags: CGEventFlags) -> Unmanaged<CGEvent>? {
    guard keyCode == KeyCode.leftOption || keyCode == KeyCode.rightOption else {
      if optionPressPending {
        // A different modifier (Shift/Cmd/Ctrl/other Option) while Option is held
        // means an Option+modifier combination, not a tap.
        optionUsedInCombination = true
      }
      return nil // not consumed — caller passes through
    }
    if flags.contains(.maskAlternate) {
      // Option went down: remember it, act on keyUp so Option+key combos still type.
      if optionPressPending
        || flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskShift)
      {
        optionPressPending = true
        optionUsedInCombination = true
      } else {
        optionPressPending = true
        optionUsedInCombination = false
      }
    } else if optionPressPending, !optionUsedInCombination {
      handleOptionTap()
      optionPressPending = false
      optionUsedInCombination = false
    } else {
      onOptionIgnored?(optionUsedInCombination ? "option_used_in_combination" : "no_pending_press")
      optionPressPending = false
      optionUsedInCombination = false
    }
    return nil
  }

  private func handleOptionTap() {
    if undoManager.canUndo, let calculation = undoManager.calculateUndo() {
      fixEngine.executeUndo(
        currentReplacedCount: calculation.backspacesNeeded,
        originalText: calculation.textToRestore,
        originalLanguage: calculation.originalLanguage
      )
      // Screen now shows restored text; buffer must match or next detection
      // runs against a wrong buffer and corrections silently stop.
      bufferManager.replaceBuffer(with: calculation.textToRestore)
      onOptionUndo?(calculation.originalLanguage, calculation.textToRestore)
    } else if
      TapPolicy.shouldToggleLayoutOnOptionTap(
        isSecureInputActive: secureMonitor.isSecureInputActive())
    {
      let from = LayoutConverter.detectAlphabet(bufferManager.currentBuffer) ?? inputSourceManager.effectiveLanguage()
      let to = from.opposite
      guard inputSourceManager.apply(language: to) else {
        logger.error(
          "Не удалось переключить раскладку \(from.rawValue) -> \(to.rawValue).")
        onOptionIgnored?("input_source_switch_failed")
        bufferManager.reset()
        undoManager.clear()
        return
      }
      logger.info("Переключена раскладка \(from.rawValue) -> \(to.rawValue)")
      bufferManager.reset()
      undoManager.clear()
      onOptionToggle?(from, to)
    } else {
      // Secure Input is active: the toggle is refused, but the press is still
      // consumed as a deliberate Option tap and the half-typed buffer is not
      // worth keeping across the refusal.
      onOptionIgnored?("secure_input_active")
      bufferManager.reset()
    }
  }

  // MARK: - Word-boundary handling (shared by keycode + unicode-whitespace paths)

  /// Evaluates the buffer as a completed word and applies a correction if needed.
  /// - Returns: `true` when the triggering whitespace was already inserted as part
  ///   of `convertedText` (caller must swallow the event by returning nil).
  @discardableResult
  private func handleWordBoundary(typedWhitespace: String?) -> Bool {
    let currentBuffer = bufferManager.currentBuffer
    let currentLang = LayoutConverter.detectAlphabet(currentBuffer) ?? inputSourceManager.effectiveLanguage()
    guard let decision = detector.evaluateFullWord(buffer: currentBuffer, currentLanguage: currentLang) else {
      // No correction still invalidates pending undo — cursor sits past the word.
      undoManager.clear()
      bufferManager.reset()
      return false
    }
    if let ws = typedWhitespace {
      fixEngine.executeCorrection(
        backspacesToErase: decision.originalText.erasePressCount,
        convertedText: decision.convertedText + ws,
        targetLanguage: decision.targetLanguage
      )
      if ws == " " {
        undoManager.recordCorrection(decision, appendedTail: " ")
      } else {
        // Tab/newline move the cursor — undo across them corrupts text.
        undoManager.clear()
      }
      logCorrection(decision)
      onCorrection?(decision)
      bufferManager.reset()
      // The whitespace was already inserted as part of `convertedText + ws`,
      // so the original event must be swallowed for tab/newline too:
      // returning true only for " " delivered a second newline to the app.
      return true
    }
    // Triggered by Enter/Tab/Escape/arrows keycode (no text produced).
    fixEngine.executeCorrection(
      backspacesToErase: decision.originalText.erasePressCount,
      convertedText: decision.convertedText,
      targetLanguage: decision.targetLanguage
    )
    // Cursor moved — no undo across these keys.
    undoManager.clear()
    logger.info(
      "[Auto-Correct] '\(decision.originalText)' -> '\(decision.convertedText)' "
        + "(\(decision.sourceLanguage.rawValue) -> \(decision.targetLanguage.rawValue), "
        + "rule: \(decision.triggerRule))")
    onCorrection?(decision)
    bufferManager.reset()
    return false
  }

  private func handleWordBoundaryWithSpaceKeycode() -> Bool {
    handleWordBoundary(typedWhitespace: " ")
  }

  // MARK: - Unicode extraction

  private func extractTypedString(from event: CGEvent) -> String? {
    var length = 0
    event.keyboardGetUnicodeString(
      maxStringLength: 0, actualStringLength: &length, unicodeString: nil)
    guard length > 0 else { return nil }
    var chars = [UniChar](repeating: 0, count: length)
    event.keyboardGetUnicodeString(
      maxStringLength: length, actualStringLength: &length, unicodeString: &chars)
    guard length > 0 else { return nil }
    return String(utf16CodeUnits: chars, count: length)
  }

  // MARK: - Core event handling

  /// Core event handling logic for intercepted keystrokes.
  func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<
    CGEvent
  >? {
    if TapPolicy.isTapReenableEvent(type) {
      if let tap = eventTap {
        CGEvent.tapEnable(tap: tap, enable: true)
      }
      bufferManager.reset()
      undoManager.clear()
      optionPressPending = false
      optionUsedInCombination = false
      logger.warn("Восстановлен event tap после \(type == .tapDisabledByTimeout ? "тайм-аута" : "ввода пользователя"); состояние ввода сброшено")
      return pass(event)
    }
    // A click moves the caret, so pending input state would apply at the wrong
    // place: the click starts a fresh word and disarms undo.
    if TapPolicy.isUndoResettingEvent(type) {
      bufferManager.reset()
      undoManager.clear()
      return pass(event)
    }
    // Filter out our own synthetic events (Backspace, Unicode strings)
    if event.getIntegerValueField(.eventSourceUserData) == DefaultSyntheticEventSender.magicEventUserData {
      return pass(event)
    }

    // If currently in the middle of executing a synthetic correction/undo, pass through
    if fixEngine.isFixing {
      return pass(event)
    }

    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    let flags = event.flags

    // Secure Input is absolute: no text interception and no Option handling
    // (switching layouts inside a password field would misroute the password).
    if secureMonitor.isSecureInputActive() {
      bufferManager.reset()
      undoManager.clear()
      // A key-up that ends a held Option can arrive while bypassing; drop the
      // pending flags or the next real tap would be read as a combination.
      optionPressPending = false
      optionUsedInCombination = false
      return pass(event)
    }

    // Handle Option (Alt) key before app exclusions: an excluded Terminal must
    // still get the layout shortcut — the exclusion stops corrections, not the
    // deliberate Option action. Secure Input was refused above, so the policy
    // check inside `handleOptionTap` still holds.
    //
    // NOTE: the event must NEVER be swallowed — returning nil for flagsChanged keyDown
    // while still delivering keyUp desynchronizes the system modifier state and
    // leaves Option stuck down for the rest of the session.
    if type == .flagsChanged {
      _ = handleFlagsChanged(keyCode: keyCode, flags: flags)
      return pass(event)
    }

    // App exclusions (Secure Input was handled above): no corrections here.
    if secureMonitor.shouldBypassForExcludedApplication() {
      bufferManager.reset()
      undoManager.clear()
      optionPressPending = false
      optionUsedInCombination = false
      return pass(event)
    }

    // Extract unicode characters before keycode branches that can reset the
    // buffer or consume the event.
    let typedString = extractTypedString(from: event)

    // Any real key pressed while Option is held makes this an Option+key combination
    // (e.g. ⌥e → é), not a deliberate Option tap.
    if optionPressPending && type == .keyDown && keyCode != KeyCode.leftOption && keyCode != KeyCode.rightOption {
      optionUsedInCombination = true
    }

    // Multi-grapheme events are delivered to the app intact; correcting a
    // trailing run here would swallow characters that never reached the screen.
    if let typedString, typedString.count > 1 {
      bufferManager.append(contentsOf: typedString)
      undoManager.clear()
      return pass(event)
    }

    // Special modifiers: Cmd, Ctrl, Option -> reset buffer before the
    // backspace branch. Cmd+Delete deletes to the line start and
    // Option+Delete a whole word, so treating them as one plain backspace
    // desynced the buffer from what is on screen. Option+key also types
    // accented characters, which are not part of the word either.
    if flags.contains(.maskCommand) || flags.contains(.maskControl)
      || flags.contains(.maskAlternate)
    {
      bufferManager.reset()
      undoManager.clear()
      return pass(event)
    }

    // Backspace/Delete (keycode 51): pure delete, never reverses auto-corrections.
    if keyCode == KeyCode.backspace {
      logger.debug("  [Del] buffer='\(bufferManager.currentBuffer)'")
      bufferManager.dropLast()
      undoManager.clear() // user is manually editing text
      return pass(event)
    }

    // Boundary keys: Enter, Tab, Space, Escape, Arrows
    if KeyCode.wordBoundaries.contains(keyCode) {
      if keyCode == KeyCode.space {
        if handleWordBoundaryWithSpaceKeycode() { return nil }
        return pass(event)
      }
      // `handleWordBoundary` resets the buffer on both its outcomes.
      _ = handleWordBoundary(typedWhitespace: nil)
      return pass(event)
    }

    guard let typedString else {
      return pass(event)
    }

    // Whitespace boundary delivered as text (Space, newline, tab via IME etc.)
    if typedString.contains(where: { $0.isWhitespace }) {
      // Only the first whitespace char splits the word; the rest is edge-case paste.
      if let ws = typedString.first(where: { $0.isWhitespace }).map(String.init) {
        let swallowed = handleWordBoundary(typedWhitespace: ws)
        // `handleWordBoundary` already inserted `convertedText + ws` when corrected;
        // otherwise the buffer was reset and the event passes through untouched.
        if swallowed { return nil }
        // Multi-char paste with whitespace: keep remainder out of scope — reset.
        bufferManager.reset()
        undoManager.clear()
        return pass(event)
      }
    }

    // Append every produced character to the buffer; multi-codepoint input
    // (IME, dead keys) must stay in sync with what reaches the screen.
    bufferManager.append(contentsOf: typedString)

    // Typing new characters after a correction extends the undo's erase tail.
    if undoManager.canUndo {
      undoManager.appendToTail(typedString)
    }
    // On-the-fly detection on current buffer
    let currentBuffer = bufferManager.currentBuffer
    let currentLang = LayoutConverter.detectAlphabet(currentBuffer) ?? inputSourceManager.effectiveLanguage()
    logger.debug("  [ETM] buffer='\(currentBuffer)' eff=\(currentLang.rawValue)")

    if let decision = detector.evaluate(buffer: currentBuffer, currentLanguage: currentLang) {
      // The whole typedString event is swallowed below, so those characters never
      // reached the screen. Only the run's earlier chars are currently on screen.
      let charsOnScreenToErase = max(0, decision.originalText.erasePressCount - typedString.erasePressCount)
      let untouchedPrefix = String(currentBuffer.dropLast(decision.originalText.count))
      fixEngine.executeCorrection(
        backspacesToErase: charsOnScreenToErase,
        convertedText: decision.convertedText,
        targetLanguage: decision.targetLanguage
      )

      undoManager.recordCorrection(decision)
      bufferManager.replaceBuffer(with: untouchedPrefix + decision.convertedText)
      logCorrection(decision)
      onCorrection?(decision)

      // Swallow the triggering key event because convertedText already includes it
      return nil
    }
    return pass(event)
  }
}
