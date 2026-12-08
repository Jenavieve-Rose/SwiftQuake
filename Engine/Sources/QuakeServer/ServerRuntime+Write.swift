// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake pr_cmds.c (WriteDest, PF_WriteByte … PF_WriteEntity) and
// common.c (MSG_Write*). Each value arrives as a float and is converted to `int` as C passes it.
import QuakeFoundation
import QuakeVM

extension ServerRuntime {
    /// Where a `Write*` builtin's bytes go (`MSG_BROADCAST`, `MSG_ONE`, `MSG_ALL`, `MSG_INIT`).
    private enum WriteDestination: Int32 {
        /// This frame's unreliable datagram.
        case broadcast = 0
        /// The reliable message of the client in `msg_entity`.
        case one = 1
        /// The reliable message of every client.
        case all = 2
        /// The sign-on message for clients joining the level.
        case initial = 3
    }

    /// PF_WriteByte, PF_WriteChar, PF_WriteShort, PF_WriteLong, PF_WriteCoord, PF_WriteAngle,
    /// PF_WriteString and PF_WriteEntity.
    mutating func write(_ builtin: Builtin, machine: inout VirtualMachine) throws(VirtualMachineError.Fault) {
        let bytes = try encode(builtin, machine: machine)
        let destination = machine.globals.argument(0, as: Float.self).truncatedToInt32
        switch WriteDestination(rawValue: destination) {
        case .broadcast: datagram.writeBytes(bytes)
        case .one:
            let number = machine.globals[globals.messageEntity].index
            guard (1...Self.clientCount).contains(number) else { throw .programError("WriteDest: not a client") }
            clients[number - 1].message.writeBytes(bytes)
        case .all: reliableDatagram.writeBytes(bytes)
        case .initial: levelBuiltins.signon.writeBytes(bytes)
        case nil: throw .programError("WriteDest: bad destination")
        }
    }

    /// The bytes one `Write*` call adds.
    private func encode(_ builtin: Builtin, machine: VirtualMachine) throws(VirtualMachineError.Fault) -> [UInt8] {
        var message = NetworkMessageWriter()
        let number = machine.globals.argument(1, as: Float.self)
        switch builtin {
        case .writeByte: message.write(UInt8(truncatingIfNeeded: number.truncatedToInt32))
        case .writeChar: message.write(Int8(truncatingIfNeeded: number.truncatedToInt32))
        case .writeShort: message.write(Int16(truncatingIfNeeded: number.truncatedToInt32))
        case .writeLong: message.write(number.truncatedToInt32)
        case .writeCoordinate: message.writeCoordinate(converting: number)
        case .writeAngle: message.writeAngle(converting: number)
        case .writeString: message.writeString(bytes: try machine.strings.bytes(of: machine.globals.argument(1)))
        case .writeEntity:
            message.write(Int16(truncatingIfNeeded: machine.globals.argument(1, as: EntityID.self).index))
        default: throw .builtinUnavailable(builtin)
        }
        return message.bytes
    }
}
