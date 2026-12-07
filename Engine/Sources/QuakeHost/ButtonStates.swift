// SPDX-License-Identifier: GPL-2.0-or-later
// Held-button semantics follow id Software's WinQuake cl_input.c (KeyDown, KeyUp).

/// Tracks which `+button` actions are held and by which keys.
///
/// A button stays held while any key that pressed it is still down. A release without a key
/// (typed `-forward` in the console) releases the button for every key.
struct ButtonStates: Sendable, Equatable {
    private var keysHoldingButton: [String: Set<Int>] = [:]
    /// Keys whose release was synthesized on focus loss. Their stale `+button` commands are ignored.
    private var cancelledKeys: Set<Int> = []

    var heldButtons: Set<String> {
        Set(keysHoldingButton.filter { !$0.value.isEmpty }.keys)
    }

    mutating func press(_ button: String, byKey keyCode: Int?) {
        if let keyCode, cancelledKeys.contains(keyCode) { return }
        keysHoldingButton[button, default: []].insert(keyCode ?? Self.consoleKeyCode)
    }

    mutating func release(_ button: String, byKey keyCode: Int?) {
        guard let keyCode else {
            keysHoldingButton.removeValue(forKey: button)
            return
        }
        keysHoldingButton[button]?.remove(keyCode)
    }

    mutating func cancel(key keyCode: Int) {
        cancelledKeys.insert(keyCode)
    }

    mutating func keyWasPressedAgain(_ keyCode: Int) {
        cancelledKeys.remove(keyCode)
    }

    mutating func releaseAll() {
        keysHoldingButton.removeAll()
    }

    /// Stands in for the key when a `+button` is typed in the console.
    private static let consoleKeyCode = -1
}
