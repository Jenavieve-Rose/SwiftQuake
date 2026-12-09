// SPDX-License-Identifier: GPL-2.0-or-later
// Follows id Software's WinQuake sv_main.c (SV_CheckForNewClients, SV_SendReconnect), host.c
// (SV_DropClient, Host_ShutdownServer) and net_dgrm.c (the answers to CCREQ_SERVER_INFO,
// CCREQ_PLAYER_INFO and CCREQ_RULE_INFO).
import QuakeFoundation
import QuakeNetworking
import QuakeVM

extension GameServer {
    /// `svs.maxclients`.
    public var maximumClients: Int { runtime.maxClients }

    /// The players connected now: name, colors, frags and address, in slot order.
    public func players(on network: ServerNetwork) -> [PlayerDescription] {
        runtime.clients.enumerated().compactMap { index, client in
            guard client.isActive, let connection = client.connection else { return nil }
            return PlayerDescription(
                number: UInt8(index), name: client.name, colors: Int32(client.colors),
                frags: machine.entities[EntityID(index + 1), runtime.fields.frags].truncatedToInt32,
                connectedTime: Int32(clamping: Int(network.time - client.connectTime)),
                address: network.address(of: connection))
        }
    }

    /// `SV_CheckForNewClients`: every connection waiting is given a free slot.
    mutating func checkForNewClients(network: inout ServerNetwork) throws(VirtualMachineError.Fault) {
        while let connection = network.acceptConnection(server: advertisement(network: network)) {
            guard let slot = runtime.clients.firstIndex(where: { !$0.isActive }) else {
                throw .programError("Host_CheckForNewClients: no free clients")
            }
            try runtime.connectClient(slot, machine: &machine)
            runtime.clients[slot].connection = connection
            runtime.clients[slot].connectTime = network.time
            runtime.clients[slot].lastMessageTime = network.time
        }
    }

    /// What the listener tells clients that ask about this server.
    private func advertisement(network: ServerNetwork) -> ServerAdvertisement {
        let rules = ServerVariable.allCases.filter(\.isAnnounced).map { variable in
            (name: variable.rawValue, value: consoleVariables[variable.rawValue] ?? variable.defaultValue)
        }
        return ServerAdvertisement(
            address: network.localAddress, hostName: consoleVariables["hostname"] ?? "UNNAMED", levelName: levelName,
            maximumPlayers: runtime.maxClients,
            players: players(on: network), rules: rules)
    }

    /// `SV_DropClient`. A client that left in an orderly way is told so and QuakeC removes its
    /// player; a crashed connection is just closed. Everyone else's scoreboard row is cleared.
    mutating func dropClient(
        _ index: Int, network: inout ServerNetwork, crashed: Bool = false
    ) throws(VirtualMachineError.Fault) {
        let connection = runtime.clients[index].connection
        if !crashed {
            if let connection, network.canSendReliable(to: connection) {
                runtime.clients[index].message.write(ServerCommand.disconnect.rawValue)
                try? network.sendReliable(runtime.clients[index].message.bytes, to: connection)
            }
            if runtime.clients[index].isSpawned {
                let savedSelf = machine.globals[runtime.globals.selfEntity]
                machine.globals[runtime.globals.selfEntity] = EntityID(index + 1)
                try runtime.run(machine.globals[runtime.globals.clientDisconnect], machine: &machine)
                machine.globals[runtime.globals.selfEntity] = savedSelf
            }
            runtime.print("Client \(runtime.clients[index].name) removed\n")
        }
        if let connection { network.close(connection) }
        runtime.clients[index] = ClientSlot()
        runtime.clients[index].oldFrags = -999_999
        for other in runtime.clients.indices where runtime.clients[other].isActive {
            runtime.clients[other].message.write(ServerCommand.updateName.rawValue)
            runtime.clients[other].message.write(UInt8(index))
            runtime.clients[other].message.write(UInt8(0))
            runtime.clients[other].message.write(ServerCommand.updateFrags.rawValue)
            runtime.clients[other].message.write(UInt8(index))
            runtime.clients[other].message.write(Int16(0))
            runtime.clients[other].message.write(ServerCommand.updateColors.rawValue)
            runtime.clients[other].message.write(UInt8(index))
            runtime.clients[other].message.write(UInt8(0))
        }
    }

    /// `Host_ShutdownServer`: what is waiting goes out, every client is told the server is leaving,
    /// and every connection closes. WinQuake waits up to eight seconds for slow clients here; this
    /// does not wait. A message that cannot go reliably is also sent unreliably, so a client still
    /// hears `svc_disconnect` unless the packet is lost.
    public mutating func shutDown(network: inout ServerNetwork) throws(VirtualMachineError) {
        try lift { (server: inout Self) throws(VirtualMachineError.Fault) in
            for index in server.runtime.clients.indices where server.runtime.clients[index].isActive {
                guard let connection = server.runtime.clients[index].connection else { continue }
                let pending = server.runtime.clients[index].message.bytes
                if !pending.isEmpty, network.canSendReliable(to: connection) {
                    try? network.sendReliable(pending, to: connection)
                    server.runtime.clients[index].message.clear()
                }
                let goodbye = [ServerCommand.disconnect.rawValue]
                if network.canSendReliable(to: connection) {
                    try? network.sendReliable(goodbye, to: connection)
                } else {
                    network.sendUnreliable(goodbye, to: connection)
                }
                server.runtime.clients[index].connection = nil
                network.close(connection)
                try server.dropClient(index, network: &network, crashed: true)
            }
        }
    }

    /// `SV_SendReconnect`, before a level change: each client is told to sign on again. The message
    /// goes ahead of anything else the client is sent.
    public func sendReconnect(network: inout ServerNetwork) {
        for client in runtime.clients where client.isActive {
            guard let connection = client.connection else { continue }
            network.sendReliableFirst(Self.reconnectMessage, to: connection)
        }
    }
}
