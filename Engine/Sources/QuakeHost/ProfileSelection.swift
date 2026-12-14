// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation
import QuakeAssets
import QuakeFoundation
import QuakeServer
import QuakeVM

/// The profile and protocol a level loads with, and why (2.0 design, section 6).
///
/// Classic is the default. A level is extended when its map is BSP2 or 2PSB, when its BSP29 map only decodes under
/// the extended limits (vkQuake's index, extent, light style and texture rules), when its QuakeC calls a builtin
/// WinQuake does not have, when `sv_protocol` asks for more than 15, or when spawning it under the classic limits
/// overflows one. The reasons are logged, so a retail install can never drift onto the new code path unnoticed.
///
/// Limits are tested by spawning, not by counting the entity lump: WinQuake frees the entities a skill or
/// deathmatch flag inhibits and reuses their slots, so a lump of more than 600 entries can spawn classic (the
/// mission pack's `hip1m1` has 668).
///
/// ``select(level:mapData:program:resources:requestedProtocol:)`` makes one when a level loads, and the host
/// uses ``profile`` for the load and prints ``reasons`` when it is extended. ``protocolVersion`` is the
/// requested `sv_protocol`, raised to the profile's default when that is higher.
///
/// ```swift
/// let selection = ProfileSelection.select(
///     level: "start", mapData: mapData, program: program, resources: assets)
/// if selection.profile == .extended { print(selection) }
/// ```
public struct ProfileSelection: Sendable, Equatable, CustomStringConvertible {
    /// One reason a level needs the extended profile.
    ///
    /// ``ProfileSelection/select(level:mapData:program:resources:requestedProtocol:)`` collects every reason it
    /// finds, in the order map, program, protocol and then spawning. A level with no reasons loads classic.
    /// ``description`` gives the text the host logs.
    ///
    /// ```swift
    /// let reason = ProfileSelection.Reason.protocolSetting(666)  // "sv_protocol 666"
    /// ```
    public enum Reason: Sendable, Equatable, CustomStringConvertible {
        /// The map is not BSP version 29: `BSP2`, `2PSB` or another version number.
        case mapFormat(String)

        /// The map is BSP29 but WinQuake's loader refuses it and the extended loader accepts it; the classic error.
        case mapContent(String)

        /// Spawning the level under the classic limits overflows one (`ED_Alloc` or a precache list).
        case classicOverflow(String)

        /// `progs.dat` does not load under WinQuake's rules (version 6, its types, its bounds).
        case programFormat(String)

        /// QuakeC calls a builtin slot WinQuake leaves empty or does not have.
        case extensionBuiltin(name: String, number: Int)

        /// `sv_protocol` is above 15.
        case protocolSetting(Int32)

        public var description: String {
            switch self {
            case .mapFormat(let format): "map format \(format)"
            case .mapContent(let error): "classic map load fails: \(error)"
            case .classicOverflow(let message): "classic spawn fails: \(message)"
            case .programFormat(let message): message
            case .extensionBuiltin(let name, let number): "QuakeC calls builtin #\(number) \(name)"
            case .protocolSetting(let version): "sv_protocol \(version)"
            }
        }
    }

    /// The profile the level loads with: ``EngineProfile/classic`` when ``reasons`` is empty, otherwise
    /// ``EngineProfile/extended``.
    public let profile: EngineProfile

    /// The network protocol version for the level.
    ///
    /// It is the requested `sv_protocol`, or the profile's default if that is higher.
    public let protocolVersion: Int32

    /// Why the level needs the extended profile; empty for a classic level.
    public let reasons: [Reason]

    /// One line: the profile, the protocol and the reasons.
    ///
    /// More than three extension builtins are counted, not listed.
    public var description: String {
        var shown = reasons.filter { if case .extensionBuiltin = $0 { false } else { true } }.map(\.description)
        let builtins = reasons.compactMap { reason -> String? in
            if case .extensionBuiltin(let name, let number) = reason { "#\(number) \(name)" } else { nil }
        }
        if builtins.count > 3 {
            let first = builtins.prefix(3).joined(separator: ", ")
            shown.append("QuakeC calls \(builtins.count) extension builtins (\(first), …)")
        } else if !builtins.isEmpty {
            shown.append("QuakeC calls " + builtins.joined(separator: ", "))
        }
        return "profile \(profile.rawValue)\tprotocol \(protocolVersion)"
            + (shown.isEmpty ? "" : "\t" + shown.joined(separator: "; "))
    }

    /// Returns the selection for a level from its map's bytes and its raw `progs.dat`.
    ///
    /// A program that WinQuake's loader refuses is itself a reason, and gives the extended profile. Otherwise
    /// this decodes the program and calls ``select(level:mapData:program:resources:requestedProtocol:)``.
    ///
    /// ```swift
    /// let selection = ProfileSelection.select(
    ///     level: "e1m1", mapData: mapData, programData: progsData, resources: assets)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The level's name, without `maps/` or `.bsp`.
    ///   - mapData: The map file's bytes.
    ///   - programData: The bytes of `progs.dat`.
    ///   - resources: The level's resources, used when spawning the level to test its limits, or `nil`.
    ///   - requestedProtocol: The `sv_protocol` the host asks for. The default is 15.
    /// - Returns: The profile, protocol and reasons.
    public static func select(
        level name: String, mapData: Data, programData: Data, resources: (any LevelResourceProvider)?,
        requestedProtocol: Int32 = QuakeProtocol.version
    ) -> ProfileSelection {
        do {
            let program = try QuakeProgram(data: programData, file: "progs.dat")
            return select(
                level: name, mapData: mapData, program: program, resources: resources,
                requestedProtocol: requestedProtocol)
        } catch {
            let reason = Reason.programFormat(String(describing: error))
            return ProfileSelection(
                profile: .extended, protocolVersion: max(requestedProtocol, EngineProfile.extended.defaultProtocol),
                reasons: [reason])
        }
    }

    /// Returns the selection for the level `name` from its map file's bytes, its progs and the requested `sv_protocol`.
    ///
    /// When nothing else has chosen extended, the level is spawned under the classic limits to see whether it
    /// fits. A map that neither profile can read gives no reason, so that loading it reports the error.
    ///
    /// ```swift
    /// let selection = ProfileSelection.select(
    ///     level: name, mapData: mapData, program: program, resources: assets, requestedProtocol: 15)
    /// ```
    ///
    /// - Parameters:
    ///   - name: The level's name, without `maps/` or `.bsp`.
    ///   - mapData: The map file's bytes.
    ///   - program: The decoded QuakeC program.
    ///   - resources: The level's resources, used when spawning the level to test its limits, or `nil`.
    ///   - requestedProtocol: The `sv_protocol` the host asks for. The default is 15.
    /// - Returns: The profile, protocol and reasons.
    public static func select(
        level name: String, mapData: Data, program: QuakeProgram, resources: (any LevelResourceProvider)?,
        requestedProtocol: Int32 = QuakeProtocol.version
    ) -> ProfileSelection {
        var reasons: [Reason] = []
        let header = Array(mapData.prefix(4))
        let version = header.count == 4 ? header.reversed().reduce(Int32(0)) { $0 << 8 | Int32($1) } : -1
        var classicMap: BSPMap?
        if version != BSPMap.version {
            let text = String(decoding: header, as: UTF8.self)
            reasons.append(.mapFormat(["BSP2", "2PSB"].contains(text) ? text : "version \(version)"))
        } else {
            let file = "maps/\(name).bsp"
            do {
                classicMap = try BSPMap(data: mapData, file: file, source: "")
            } catch {
                // A map neither profile reads is broken, not extended: loading it reports the error.
                if (try? BSPMap(data: mapData, file: file, source: "", profile: .extended)) != nil {
                    reasons.append(.mapContent(String(describing: error)))
                }
            }
        }
        reasons += extensionCalls(in: program)
        if requestedProtocol > QuakeProtocol.version { reasons.append(.protocolSetting(requestedProtocol)) }
        if reasons.isEmpty, let classicMap {
            do {
                _ = try GameServer.spawnLevel(
                    named: name, map: classicMap, program: program, resources: resources, recordsTrace: false)
            } catch {
                if let overflow = classicOverflow(error.fault) { reasons.append(.classicOverflow(overflow)) }
            }
        }
        let profile: EngineProfile = reasons.isEmpty ? .classic : .extended
        return ProfileSelection(
            profile: profile, protocolVersion: max(requestedProtocol, profile.defaultProtocol), reasons: reasons)
    }

    /// The opcodes that call a function, `call0` to `call8`.
    static let callOpcodes: Set<Opcode> = [.call0, .call1, .call2, .call3, .call4, .call5, .call6, .call7, .call8]

    /// Returns the message for a fault that means a level doesn't fit the classic limits, as opposed to a broken level.
    ///
    /// - Parameter fault: The fault that stopped spawning the level.
    /// - Returns: The message, or `nil` when the fault is any other kind.
    static func classicOverflow(_ fault: VirtualMachineError.Fault) -> String? {
        switch fault {
        case .noFreeEntities: fault.description
        case .programError(let message) where message.hasSuffix(": overflow"): message
        default: nil
        }
    }

    /// The extension probe.
    ///
    /// Progs call it only behind `cvar("pr_checkextension")`, which WinQuake leaves at 0, so a classic engine
    /// never reaches it (the 2021 mission-pack progs carry it this way).
    static let checkExtension = 99

    /// Returns `true` if WinQuake's `pr_builtin[]` leaves slot `number` empty or ends before it; otherwise, `false`.
    ///
    /// - Parameter number: The builtin number.
    /// - Returns: Whether WinQuake has no builtin there.
    static func isMissingFromWinQuake(_ number: Int) -> Bool {
        guard let builtin = Builtin(rawValue: number) else { return true }
        return builtin.provider == .none
    }

    /// Returns the builtins that a call statement reaches directly and that WinQuake's `pr_builtin[]` does not fill.
    ///
    /// Each builtin appears once, in number order. The extension probe (``checkExtension``) is left out.
    ///
    /// - Parameter program: The program to scan.
    /// - Returns: One ``Reason/extensionBuiltin(name:number:)`` for each such builtin.
    static func extensionCalls(in program: QuakeProgram) -> [Reason] {
        var found: [Int: Reason] = [:]
        for statement in program.statements where callOpcodes.contains(statement.opcode) {
            guard program.initialGlobals.indices.contains(statement.a) else { continue }
            let index = Int(program.initialGlobals[statement.a])
            guard program.functions.indices.contains(index),
                case .builtin(let number) = program.functions[index].body, number != checkExtension,
                Self.isMissingFromWinQuake(number)
            else { continue }
            found[number] = .extensionBuiltin(name: program.functions[index].name, number: number)
        }
        return found.keys.sorted().compactMap { found[$0] }
    }
}
