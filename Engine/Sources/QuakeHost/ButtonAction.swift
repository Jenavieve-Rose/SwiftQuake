// SPDX-License-Identifier: GPL-2.0-or-later
// Buttons and their semantics follow id Software's WinQuake cl_input.c (kbutton_t, KeyDown, KeyUp).
import QuakeFoundation

/// A held control such as moving forward, started by `+forward` and ended by `-forward`.
///
/// Cases are in the order `CL_InitInput` registers their commands.
public enum ButtonAction: Int, Sendable, CaseIterable {
    case moveUp, moveDown, turnLeft, turnRight, forward, back, lookUp, lookDown
    case strafe, moveLeft, moveRight, speed, attack, use, jump, keyboardLook, mouseLook

    /// The command name without its `+` or `-`.
    public var commandName: String {
        switch self {
        case .moveUp: "moveup"
        case .moveDown: "movedown"
        case .turnLeft: "left"
        case .turnRight: "right"
        case .forward: "forward"
        case .back: "back"
        case .lookUp: "lookup"
        case .lookDown: "lookdown"
        case .strafe: "strafe"
        case .moveLeft: "moveleft"
        case .moveRight: "moveright"
        case .speed: "speed"
        case .attack: "attack"
        case .use: "use"
        case .jump: "jump"
        case .keyboardLook: "klook"
        case .mouseLook: "mlook"
        }
    }

    public init?(commandName: String) {
        guard let action = Self.allCases.first(where: { $0.commandName == commandName.lowercased() }) else {
            return nil
        }
        self = action
    }
}

/// One button's state: which keys hold it, and what happened since the client last read it.
public struct ButtonState: Sendable, Equatable {
    public struct Phases: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let held = Phases(rawValue: 1)
        public static let pressedSinceRead = Phases(rawValue: 2)
        public static let releasedSinceRead = Phases(rawValue: 4)
    }

    /// At most two keys hold a button. The console counts as key -1.
    public private(set) var keys: [2 of Int?] = [nil, nil]
    /// The client clears the "since read" phases each time it reads the button (`CL_KeyState`).
    public internal(set) var phases: Phases = []

    public var isHeld: Bool { phases.contains(.held) }

    /// `KeyDown`. Returns the console text WinQuake prints, if any.
    mutating func press(byKey key: Int) -> String {
        guard !isHolding(key) else { return "" }
        if keys[0] == nil {
            keys[0] = key
        } else if keys[1] == nil {
            keys[1] = key
        } else {
            return "Three keys down for a button!\n"
        }
        if !isHeld { phases.formUnion([.held, .pressedSinceRead]) }
        return ""
    }

    /// `KeyUp`. Without a key, as when `-forward` is typed, every key lets go at once.
    mutating func release(byKey key: Int?) {
        guard let key else {
            keys = [nil, nil]
            phases = .releasedSinceRead
            return
        }
        if Self.slot(keys[0], matches: key) {
            keys[0] = nil
        } else if Self.slot(keys[1], matches: key) {
            keys[1] = nil
        } else {
            return
        }
        guard keys[0] == nil, keys[1] == nil, isHeld else { return }
        phases.remove(.held)
        phases.insert(.releasedSinceRead)
    }

    private func isHolding(_ key: Int) -> Bool {
        Self.slot(keys[0], matches: key) || Self.slot(keys[1], matches: key)
    }

    /// WinQuake stores 0 in an empty slot, and `atoi` reads a key argument such as `abc` as 0,
    /// so key 0 matches an empty slot.
    private static func slot(_ slot: Int?, matches key: Int) -> Bool {
        slot == key || (slot == nil && key == 0)
    }

    public static func == (lhs: ButtonState, rhs: ButtonState) -> Bool {
        lhs.keys.elementsEqual(rhs.keys) && lhs.phases == rhs.phases
    }
}

/// The state of every button, indexed by action.
public struct ButtonStates: Sendable, Equatable {
    private var states = [17 of ButtonState](repeating: ButtonState())

    public init() {}

    public subscript(action: ButtonAction) -> ButtonState {
        get { states[action.rawValue] }
        set { states[action.rawValue] = newValue }
    }

    public var heldActions: Set<ButtonAction> {
        Set(ButtonAction.allCases.filter { self[$0].isHeld })
    }

    public static func == (lhs: ButtonStates, rhs: ButtonStates) -> Bool {
        lhs.states.elementsEqual(rhs.states)
    }
}
