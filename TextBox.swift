import AppKit

/// Finds the text box in a window, empties it and starts dictation.
enum TextBox {
    enum Failure: Error { case noBox, noFocus, noDictation, noWords, elsewhere }

    /// A place where text can be typed.
    struct Box { let element: AXUIElement; let frame: CGRect; let isLarge: Bool; let isSearch: Bool; let isFocused: Bool }

    /// The text box that was dictated into, until it is sent.
    struct Draft { let element: AXUIElement; let app: NSRunningApplication; let frame: CGRect; var keptWords = false; let began = Date() }

    /// Presses Return in it, but only if the cursor is still there. Blocks until the last words have arrived.
    static func send(_ draft: Draft) throws {
        let app = AXUIElementCreateApplication(draft.app.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        func words(_ element: AXUIElement) -> String? { value(element, kAXValueAttribute) as? String }
        func cursor() -> AXUIElement? {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == draft.app.processIdentifier,
                  let focused = value(app, kAXFocusedUIElementAttribute) else { return nil }
            let element = focused as! AXUIElement
            if CFEqual(element, draft.element) { return element }
            // Web pages can make their text box anew. Then it is one in the same place.
            guard isWritable(element), let place = frame(element), place.intersects(draft.frame) else { return nil }
            return element
        }
        guard let first = cursor() else { throw Failure.elsewhere }
        // Dictation still changes its last words for a moment.
        var last = words(first), quiet = 0
        for _ in 0..<20 where quiet < 4 {
            Thread.sleep(forTimeInterval: 0.15)
            let now = words(first)
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
        // Not every app says what is in its text box.
        if let last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw Failure.noWords }
        guard cursor() != nil else { throw Failure.elsewhere }
        press(36)
    }

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    private static func frame(_ element: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero, size = CGSize.zero
        guard let place = value(element, kAXPositionAttribute), let extent = value(element, kAXSizeAttribute),
              CFGetTypeID(place) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(place as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Blocks for up to a few seconds. Returns the text box.
    static func dictate(in window: AXWindow) throws -> Draft {
        let app = AXUIElementCreateApplication(window.app.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 1)
        // Apps made with web technology, such as Claude and browsers, list what is in them only once they are asked to.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        window.bringForward()
        var box: Box?
        // It takes them a moment.
        for _ in 0..<6 {
            box = best(boxes(in: window.element, app: app, until: Date().addingTimeInterval(1.5)))
            if box != nil { break }
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard let box else { throw Failure.noBox }
        AXUIElementSetAttributeValue(box.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.15)
        // Without knowing where the words would go, it must not start.
        guard hasFocus(box, app) else { throw Failure.noFocus }
        let isEmpty = clear(box, in: window.element, app)
        // An emptied box is often smaller, and web pages can make it anew in the same place.
        guard let focused = value(app, kAXFocusedUIElementAttribute) else { throw Failure.noFocus }
        let element = focused as! AXUIElement, place = frame(element) ?? box.frame
        guard hasFocus(box, app) || (isWritable(element) && place.intersects(box.frame)) else { throw Failure.noFocus }
        guard startDictation(in: app) else { throw Failure.noDictation }
        return Draft(element: element, app: window.app, frame: place, keptWords: !isEmpty)
    }

    /// Whether what is in it is a message, and not a document that must never be emptied.
    static func mayClear(box: CGRect, window: CGRect, words: String?, document: String?, title: String?) -> Bool {
        if let document, document.hasPrefix("file:") || document.hasPrefix("/") { return false }
        if let title, ["Google Docs", "Google Sheets", "Google Slides"].contains(where: title.contains) { return false }
        if let words, words.count > 5000 { return false }
        return box.width * box.height <= 0.35 * window.width * window.height
    }

    /// Selects everything in it and presses Delete, so that the app's own Command + Z brings it back.
    /// Returns whether it is empty now, as far as the app says.
    private static func clear(_ box: Box, in window: AXUIElement, _ app: AXUIElement) -> Bool {
        func words() -> String? { value(box.element, kAXValueAttribute) as? String }
        let before = words()
        if let before, before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        guard let area = frame(window),
              mayClear(box: box.frame, window: area, words: before, document: value(window, kAXDocumentAttribute) as? String,
                       title: value(window, kAXTitleAttribute) as? String),
              // From the menu, because the key for A is another one on some keyboards.
              pressMenuItem(in: app, where: { item in
                  value(item, kAXIdentifierAttribute) as? String == "selectAll:"
                      || (value(item, kAXMenuItemCmdCharAttribute) as? String == "A" && value(item, kAXMenuItemCmdModifiersAttribute) as? Int == 0)
              }) else { return false }
        Thread.sleep(forTimeInterval: 0.15)
        if let before, let selected = value(box.element, kAXSelectedTextAttribute) as? String {
            // Only the grey hint is in it.
            if selected.isEmpty, before == value(box.element, kAXPlaceholderValueAttribute) as? String { return true }
            // More than the box has in it was selected.
            if selected.count > before.count + 2 { return false }
        }
        guard hasFocus(box, app), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid(app) else { return false }
        press(51)
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.1)
            // Some apps then give the grey hint as what is in it, so any change counts.
            if before == nil || words() != before { return true }
        }
        return false
    }

    private static func pid(_ element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    /// Without modifiers, set outright, so that a key the user happens to hold does not change what it does.
    @discardableResult private static func press(_ key: CGKeyCode) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        let events = [true, false].compactMap { CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: $0) }
        events.forEach { $0.flags = []; $0.post(tap: .cghidEventTap) }
        return events.count == 2
    }

    private static func pressMenuItem(in app: AXUIElement, where isIt: (AXUIElement) -> Bool) -> Bool {
        guard let bar = value(app, kAXMenuBarAttribute) else { return false }
        for menu in value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for list in value(menu, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                for item in value(list, kAXChildrenAttribute) as? [AXUIElement] ?? []
                where isIt(item) && value(item, kAXEnabledAttribute) as? Bool ?? true {
                    if AXUIElementPerformAction(item, kAXPressAction as CFString) == .success { return true }
                }
            }
        }
        return false
    }

    /// Whether it is a text box, and not one for a password.
    private static func isWritable(_ element: AXUIElement) -> Bool {
        [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(value(element, kAXRoleAttribute) as? String ?? "")
            && value(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole
    }

    private static func hasFocus(_ box: Box, _ app: AXUIElement) -> Bool {
        if value(box.element, kAXFocusedAttribute) as? Bool == true { return true }
        guard let focused = value(app, kAXFocusedUIElementAttribute) else { return false }
        return CFEqual(focused, box.element)
    }

    /// The one that is being typed in, or else a large one, the lowest first, as in a chat.
    static func best(_ boxes: [Box]) -> Box? {
        func rank(_ box: Box) -> (Int, CGFloat) {
            (box.isFocused && !box.isSearch ? 3 : box.isLarge ? 2 : box.isSearch ? 0 : 1, box.frame.maxY)
        }
        return boxes.max { rank($0) < rank($1) }
    }

    private static func boxes(in window: AXUIElement, app: AXUIElement, until deadline: Date) -> [Box] {
        guard let area = frame(window) else { return [] }
        var found: [Box] = [], queue = [window], next = 0
        while next < queue.count, next < 6000, Date() < deadline {
            let element = queue[next]
            next += 1
            let role = value(element, kAXRoleAttribute) as? String ?? ""
            if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) {
                let kind = value(element, kAXSubroleAttribute) as? String
                var canWrite = DarwinBoolean(false)
                AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &canWrite)
                // Never a password.
                if kind != kAXSecureTextFieldSubrole, canWrite.boolValue || role == kAXTextAreaRole,
                   value(element, kAXEnabledAttribute) as? Bool ?? true,
                   let place = frame(element), place.width >= 40, place.height >= 10, area.contains(CGPoint(x: place.midX, y: place.midY)) {
                    found.append(Box(
                        element: element, frame: place, isLarge: role == kAXTextAreaRole,
                        isSearch: kind == kAXSearchFieldSubrole, isFocused: value(element, kAXFocusedAttribute) as? Bool ?? false))
                }
                continue
            }
            // Long lists have thousands of parts, and no text box of interest.
            if [kAXMenuBarRole, kAXStaticTextRole, kAXImageRole, kAXTableRole, kAXOutlineRole].contains(role) { continue }
            if let children = value(element, kAXChildrenAttribute) as? [AXUIElement] { queue += children }
        }
        return found
    }

    /// With the app's own menu item, or else with the key on the keyboard, F5 with a microphone on it.
    private static func startDictation(in app: AXUIElement) -> Bool {
        pressMenuItem(in: app, where: { item in
            value(item, kAXIdentifierAttribute) as? String == "startDictation:"
                || (value(item, kAXTitleAttribute) as? String ?? "").contains("Start Dictation")
        }) || press(176)
    }

    static func message(_ error: Error, app: String) -> String {
        switch error {
        case Failure.noBox: return "No text box found in \(app)"
        case Failure.noFocus: return "\(app) did not let its text box be chosen"
        case Failure.noWords: return "There is nothing to send yet"
        case Failure.elsewhere: return "Not sent: the cursor is no longer in that text box"
        case Failure.noDictation: return "Dictation did not start"
        default: return MoveMessage.failure(error)
        }
    }
}
