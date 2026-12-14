// SPDX-License-Identifier: GPL-2.0-or-later
// Buttons and their semantics follow id Software's WinQuake cl_input.c (kbutton_t, KeyDown, KeyUp).
import QuakeFoundation

/// A held control such as moving forward, started by `+forward` and ended by `-forward`.
///
/// Each action is one of WinQuake's `kbutton_t` buttons. A key bound to `+forward` runs that command when
/// it goes down and `-forward` when it comes up, and ``GameHost`` keeps a ``ButtonState`` for the action
/// in between. The client reads the states when it builds a move.
///
/// Cases are in the order `CL_InitInput` registers their commands. An action's raw value is its position
/// in that order, which ``ButtonStates`` uses as an index.
///
/// ```swift
/// let action = ButtonAction(commandName: "forward")  // .forward
/// let command = "+" + ButtonAction.keyboardLook.commandName  // "+klook"
/// ```
public enum ButtonAction: Int, Sendable, CaseIterable {
    /// Moving straight up, as when swimming, at `cl_upspeed`.
    case moveUp

    /// Moving straight down, as when swimming, at `cl_upspeed`.
    case moveDown

    /// Turning left, or stepping left while ``strafe`` is held.
    case turnLeft

    /// Turning right, or stepping right while ``strafe`` is held.
    case turnRight

    /// Moving forward, or looking up while ``keyboardLook`` is held.
    case forward

    /// Moving back, or looking down while ``keyboardLook`` is held.
    case back

    /// Looking up.
    case lookUp

    /// Looking down.
    case lookDown

    /// The modifier that makes the turn keys and the mouse step sideways instead of turning.
    case strafe

    /// Stepping left.
    case moveLeft

    /// Stepping right.
    case moveRight

    /// Running: movement is multiplied by `cl_movespeedkey` and keyboard turning by `cl_anglespeedkey`.
    case speed

    /// Firing the weapon.
    ///
    /// A press shorter than a frame still reaches the server, because the client sends the button when it
    /// is down or went down since the last move.
    case attack

    /// The `+use` button, which WinQuake registers but the client never reads.
    case use

    /// Jumping.
    ///
    /// A press shorter than a frame still reaches the server, as it does for ``attack``.
    case jump

    /// The modifier that makes ``forward`` and ``back`` look up and down instead of moving.
    case keyboardLook

    /// The modifier that makes moving the mouse up and down look instead of moving forward and back.
    case mouseLook

    /// The command name without its `+` or `-`.
    ///
    /// The names are WinQuake's and are in lower case, such as `moveup`, `left` and `klook`.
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

    /// Creates the action whose command is named `commandName`, or `nil` if there is none.
    ///
    /// ```swift
    /// ButtonAction(commandName: "MLOOK")  // .mouseLook
    /// ButtonAction(commandName: "+mlook")  // nil
    /// ```
    ///
    /// - Parameter commandName: The command's name without its `+` or `-`, in any case.
    public init?(commandName: String) {
        guard let action = Self.allCases.first(where: { $0.commandName == commandName.lowercased() }) else {
            return nil
        }
        self = action
    }
}

/// The state of one button: which keys hold it, and what happened since the client last read it.
///
/// This is WinQuake's `kbutton_t`. A button is down while at least one key holds it, so two keys bound to
/// the same action don't release it until both are up. The ``phases`` also remember a press or a release
/// that happened between two reads, so that a tap shorter than a frame still counts.
///
/// ``GameHost`` changes a state when the console runs a `+button` or `-button` command, and hands every
/// state to the client in a ``ButtonStates`` value.
///
/// ```swift
/// host.interpreter.enqueue("bind space +jump\n")
/// host.enqueue(.key(.press(.space)))
/// let frame = host.advance(by: 0.02)
/// frame?.buttons[.jump].isHeld  // true
/// frame?.buttons[.jump].keys[0]  // 32, the space bar
/// ```
public struct ButtonState: Sendable, Equatable {
    /// The facts WinQuake keeps in the bits of `kbutton_t.state`.
    ///
    /// ``held`` is the button's current state. The other two record an edge since the client last read
    /// the button, and the client clears them as it reads.
    ///
    /// ```swift
    /// let wasTapped = state.phases.contains(.pressedSinceRead) && !state.phases.contains(.held)
    /// ```
    public struct Phases: OptionSet, Sendable {
        /// The phases as the bits of `kbutton_t.state`.
        public let rawValue: Int

        /// Creates a set of phases from the bits of `rawValue`.
        ///
        /// - Parameter rawValue: The bits: 1 for ``held``, 2 for ``pressedSinceRead`` and 4 for
        ///   ``releasedSinceRead``.
        public init(rawValue: Int) { self.rawValue = rawValue }

        /// The button is down now.
        public static let held = Phases(rawValue: 1)

        /// The button went down since the client last read it, which WinQuake calls an impulse down.
        public static let pressedSinceRead = Phases(rawValue: 2)

        /// The button came up since the client last read it, which WinQuake calls an impulse up.
        public static let releasedSinceRead = Phases(rawValue: 4)
    }

    /// The numbers of the keys that hold the button down, or `nil` in a slot that is free.
    ///
    /// At most two keys hold a button. The console counts as key -1.
    public private(set) var keys: [2 of Int?] = [nil, nil]

    /// Whether the button is down, and whether it went down or came up since the last read.
    ///
    /// The client clears the "since read" phases each time it reads the button (`CL_KeyState`).
    public internal(set) var phases: Phases = []

    /// A Boolean value that indicates whether the button is down now.
    public var isHeld: Bool { phases.contains(.held) }

    /// Records that `key` went down on the button, and returns the console text WinQuake prints, if any.
    ///
    /// This is `KeyDown`. A key that already holds the button changes nothing, which is how a repeating
    /// key is ignored. A third key is refused, because a button remembers only two. The first key to go
    /// down adds ``Phases/held`` and ``Phases/pressedSinceRead``.
    ///
    /// - Parameter key: The number of the key, or -1 for a command typed at the console.
    /// - Returns: `"Three keys down for a button!\n"` when both slots are taken by other keys;
    ///   otherwise, an empty string.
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

    /// Records that `key` came up, and releases the button if no other key holds it.
    ///
    /// This is `KeyUp`. A key that doesn't hold the button changes nothing, as when a key went down in a
    /// menu and comes up in the game. When the last key comes up, ``Phases/held`` is removed and
    /// ``Phases/releasedSinceRead`` added.
    ///
    /// Without a key, as when `-forward` is typed, every key lets go at once and ``phases`` becomes
    /// ``Phases/releasedSinceRead`` alone.
    ///
    /// - Parameter key: The number of the key that came up, or `nil` to release the button whatever
    ///   holds it.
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

    /// Returns `true` if `key` is one of the keys holding the button; otherwise, `false`.
    ///
    /// - Parameter key: The number of the key to look for.
    /// - Returns: `true` if either slot matches `key` by the rule of ``slot(_:matches:)``.
    private func isHolding(_ key: Int) -> Bool {
        Self.slot(keys[0], matches: key) || Self.slot(keys[1], matches: key)
    }

    /// Returns `true` if `slot` holds `key` as WinQuake compares them; otherwise, `false`.
    ///
    /// WinQuake stores 0 in an empty slot, and `atoi` reads a key argument such as `abc` as 0,
    /// so key 0 matches an empty slot.
    ///
    /// - Parameters:
    ///   - slot: One of the two ``keys``, or `nil` for a free slot.
    ///   - key: The number of the key to compare with it.
    /// - Returns: `true` if the slot holds `key`, or if the slot is free and `key` is 0.
    private static func slot(_ slot: Int?, matches key: Int) -> Bool {
        slot == key || (slot == nil && key == 0)
    }

    public static func == (lhs: ButtonState, rhs: ButtonState) -> Bool {
        lhs.keys.elementsEqual(rhs.keys) && lhs.phases == rhs.phases
    }
}

/// The state of every button, indexed by action.
///
/// ``GameHost`` owns one of these and changes it as the console runs `+button` and `-button` commands.
/// Each frame it lends the value to the client, which reads the buttons through `MoveControls` to build
/// its move, and it copies the value into the frame's ``HostFrame/buttons``.
///
/// ```swift
/// let isMouseLooking = host.buttons[.mouseLook].isHeld
/// let held = frame.buttons.heldActions  // [.forward, .speed]
/// ```
public struct ButtonStates: Sendable, Equatable {
    /// The state of each button, at the index of its action's raw value.
    private var states = [17 of ButtonState](repeating: ButtonState())

    /// Creates the states of buttons that are all up, with nothing to report since the last read.
    public init() {}

    /// Accesses the state of the button for `action`.
    ///
    /// - Parameter action: The button to read or change.
    /// - Returns: The button's state.
    public subscript(action: ButtonAction) -> ButtonState {
        get { states[action.rawValue] }
        set { states[action.rawValue] = newValue }
    }

    /// The actions whose buttons are down now.
    public var heldActions: Set<ButtonAction> {
        Set(ButtonAction.allCases.filter { self[$0].isHeld })
    }

    public static func == (lhs: ButtonStates, rhs: ButtonStates) -> Bool {
        lhs.states.elementsEqual(rhs.states)
    }
}
