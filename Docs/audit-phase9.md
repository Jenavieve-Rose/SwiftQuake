<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Phase 9 audit: Networking

Run on 8 December 2026 on Apple Silicon (arm64), macOS 27.2.1, Xcode 27.2, Swift 6.4.3 (package
tools version 6.4), swift-format 6.4.3. Retail data: `Game Files/id1` (registered 1.06 packs,
SHA-256 checked). Every retail test ran; none was skipped.

## Method

Phase 9 makes SwiftQuake a NetQuake peer. The work was ported from these C files:

* `net_dgrm.c`: the datagram protocol, the control protocol and `_Datagram_Connect`.
* `net_main.c`: `NET_Connect`, `NET_CheckNewConnections`, `NET_Listen_f`, `MaxPlayers_f`, `NET_Port_f`.
* `net_udp.c`: `UDP_Init`'s address report and the address syntax.
* `host.c` and `host_cmd.c`: `Host_ShutdownServer`, `Host_FindMaxClients`, `Host_Status_f`,
  `Host_Connect_f`, the multiplayer refusal of `save`.
* `sv_main.c`: `SV_CheckForNewClients`, `SV_DropClient`, `SV_SendReconnect`, `SV_SendNop`.
* `cl_main.c`: `CL_EstablishConnection`, `CL_Disconnect`, `CL_Connect_f`.

The checks against C come in two kinds. The seven packet fixtures are compared byte for byte with
packets the reference harness writes with WinQuake's own `MSG_*` calls. The mixed sessions are run
against WinQuake itself: `Reference/build.py` now also builds `quake-netpeer`, which links id's
`net_bsd.c`, `net_dgrm.c` and `net_udp.c` in place of `net_none.c`. Everything else is checked by
tests in Swift.

The networking is layered like this:

1. **Wire.** `Datagram` and `ControlMessage` encode and decode packets. They are pure values.
2. **Delivery.** `ReliableChannel` is a pure state machine: stop-and-wait fragments of up to
   1,024 bytes, retransmitted after a second, and unreliable updates that drop stale sequences.
   Sequence comparison is serial-number arithmetic, so it survives wraparound.
3. **Sockets.** `DatagramSocket` and `DatagramNetwork` are protocols with two implementations:
   * `UDPTransport` on Network.framework. Network.framework has no unconnected UDP socket, so
     `UDPTransport` builds one: an `NWListener` on the port, plus one `NWConnection` per peer
     bound to the same local port.
   * `SimulatedNetwork`, in-process and deterministic.
4. **Connections.**
   * `DatagramConnection` is one peer's channel and socket.
   * `DatagramListener` is the control port: it answers info requests and admits players.
   * `DatagramConnector` is a non-blocking `_Datagram_Connect`.
   * `ServerNetwork` holds the loopback channel and the network connections as `ConnectionID`s.
5. **Game.**
   * `GameServer` takes and drops players through `ServerNetwork`.
   * `LocalGame` adds `connect`, `listen`, `port`, `status` and `hostname`, and plays either as a
     listen server or as a client of a remote one.
   * Local single-player keeps the loopback and the host frame order it had, so the Phase 6
     parity traces are unchanged.

## Chunks

| Id | Result | Evidence |
| --- | --- | --- |
| 9.1 | Done | `Datagram`: the big-endian header word (flags, length) and sequence, and the payload. Decoding checks that the length equals the packet size, then the flags in `net_dgrm.c`'s order. `ControlMessage`: the ten requests and replies of protocol 3. Malformed packets throw `MalformedDatagram`. `DatagramTests` (T9.1) |
| 9.2 | Done | `UDPTransport`: a socket on any port, 26000 by default. `port` and `listen`/`maxplayers` open the control port, and `UDP Initialized` and `TCP/IP address` are printed as `UDP_Init` prints them. Each accepted player gets a game socket of its own, whose port goes back in `CCREP_ACCEPT`. Closing a socket cancels the listener and every per-peer connection and frees the port: `DatagramSessionTests` reopens the same port after a session, and `NetworkLifecycleTests` reopens it after the host quits |
| 9.3 | Done | `ReliableChannel`, `DatagramConnection` (the 300-second `net_messagetimeout`, and forged or malformed packets dropped) and `DatagramConnector` (three tries 2.5 seconds apart, then `No Response`). `ReliableChannelTests` (T9.2, T9.3) and `DatagramSessionTests` |
| 9.4 | Done | **Players:** `maxplayers` up to the default limit of four; with more than one, `deathmatch 1` and listening on. **Admission:** loopback first. The listener answers `Server is full.`; a repeat request within 2 seconds gets the same port; a later one is a player back after a crash, whose old connection is closed. **Leaving:** `SV_DropClient` clears the player's name, frags and colours for everyone. **Level change:** `SV_SendReconnect` goes before any other reliable message. **Keepalive:** `svc_nop` goes to a player still signing on. **Shutdown:** `Host_ShutdownServer` says `svc_disconnect` reliably if it can, otherwise unreliably. **Also:** `save` is refused in multiplayer, and the world runs under the menu when there are several players. `MultiplayerTests` (T9.4) |
| 9.5 | Done | `Reference/verify_network.py` with `quake-netpeer` (C) and `quaketool netpeer` (Swift), both on real UDP (T9.5) |

## Tests

| Id | Result | Evidence |
| --- | --- | --- |
| T9.1 | Pass | `DatagramTests`: the seven packets in `wire.tsv`, written by WinQuake's own `MSG_*` calls in the harness's `wire` mode, are encoded byte for byte and decoded back: connect, accept, reject, a reliable fragment, the final fragment, an ack, and an unreliable update. `reproduce.py` checks that C still writes them |
| T9.2 | Pass | `ReliableChannelTests`: a `LossyLink` driven by the seeded `QuakeRandomGenerator` drops, duplicates and reorders packets. Messages of every size up to 8,192 bytes arrive once each, in order. Stale acks and retransmission are covered too |
| T9.3 | Pass | `ReliableChannelTests`: reliable and unreliable sequences start just below 2³² and carry on across the wrap without a loss or a stale update |
| T9.4 | Pass | `MultiplayerTests`. **Co-op** runs twice, over `SimulatedNetwork` and over real UDP on a random port. The guest joins the listening host, chats, walks, survives `changelevel e1m2` ("Castle of the Damned"), leaves (its scoreboard row empties) and joins again, and the host's `save` is refused. **Deathmatch** (`maxplayers 2`, `dm1`): a shotgun frag counts 1 on both scoreboards with the obituary, the dead guest respawns on `+jump` with 100 health, and `map dm2` on the host disconnects the guest |
| T9.5 | Pass | `Reference/verify_network.py` covers both directions, Swift client to C server and C client to Swift server. Each direction is dialled at two addresses, the loopback (127.0.0.1) and this machine's LAN address (192.168.0.118). All four sessions pass the same steps: the server starts `e1m1` with `maxplayers 2` and `coop 1`, the client signs on, its chat reaches the server, `changelevel e1m2` brings both to sign-on 4 on `e1m2`, and the client leaves and the server sees it go |

## Phase items

| Id | Result | Evidence |
| --- | --- | --- |
| A9.1 | Clean | Every multi-byte value on the wire is converted explicitly. The header and sequence go through `Datagram.bigEndianBytes` and `bigEndianValue`, which shift bytes by hand. Payloads go through `NetworkMessageWriter.write` (shifts, least significant byte first) and `BinaryReader` (`Value(littleEndian:)`). No packet is read by reinterpreting memory: QuakeNetworking has no `withUnsafeBytes`, `load(as:)` or `bindMemory`. Ports cross Network.framework as `NWEndpoint.Port` values, never as raw `sin_port` |
| A9.2 | Clean | `NetworkLifecycleTests.exitPaths`, over real UDP, covers the exit paths. **Host_Error:** `map nosuchmap` closes the host's server, and the guest is told. **Guest quits:** `GameSession.shutDown` sends `clc_disconnect`, and the server removes the player at once rather than after a timeout. **Host quits:** the guest hears `svc_disconnect`, and the port can be opened again. **Other paths:** `disconnect`, `map` and `load` call `LocalGame.disconnect`, which closes the connection and shuts down any server here. **App:** `GameController.shutDown`, the app's `Host_Shutdown`, runs on quit, on window close and on `willTerminate`. **Released sockets:** a `UDPSocket` that is let go closes in `deinit`. This audit found two bugs. `GameClient.isDisconnected` outlived its game, so the next connection ended at its first message; `connect` now clears it. And a socket closed straight after sending its goodbye could drop the goodbye, because Network.framework sends asynchronously where `sendto` returns once the packet is out; `UDPSocket.close` now waits up to 250 ms for packets already sent. A load test (every core busy) showed the second bug: before the fix, the UDP co-op test missed the guest's departure in most runs, and after it, six runs in a row passed |
| A9.3 | Clean | `NetworkLifecycleTests.loopbackWithoutUDP`: a session made with `transport: nil` (no UDP, as `-nolan`) plays `e1m1` through the loopback with `maxplayers 2`, opens no socket and prints no `UDP Initialized`. `connect` to an address fails as `CL_Connect: connect failed`. All single-player tests and the Phase 3–8 parity checks still run through the loopback |

## Standard audit

| Id | Result | Evidence |
| --- | --- | --- |
| S1 | Clean | `Scripts/verify.sh`: Debug and Release, arm64 only, warnings as errors. 251 package tests (22 new this phase) and 11 app tests pass, 0 skipped. `Scripts/parity.sh` is green end to end, including the new `verify_network.py`, and the ten pinned fixtures reproduce |
| S2 | Clean | `swift format lint --strict` over `Engine`, `App` and `AppTests` reports nothing |
| S3 | Clean | The new code has no force unwrap, `try!`, `as!`, `fatalError`, `precondition` or `@unchecked Sendable`. Shared socket state is held in `Mutex` and `Atomic` inside `Sendable` final classes. Network.framework callbacks run on a private queue and only touch that guarded state. The listener's `newConnectionHandler` is set before `start()`. Errors are typed: `throws(NetworkFailure)`, `throws(ChannelError)`, `throws(MalformedDatagram)` |
| S4 | Clean | Enums: `Datagram`, `ControlMessage`, `ConnectionID`, `ConnectionEvent`, `ListenerEvent`, `ConnectProgress`, `ClientConnection`, `ChannelError`. Named constants: the protocol version, game name, header size, largest payload and message, retransmission interval, message timeout, duplicate-request window, connect tries and interval, inbox limit, keepalive interval and client limits |
| S5 | Clean | Names read as sentences, for example `network.acceptConnection(server:)`, `channel.sendReliable(_:at:)`, `connector.poll(at:)`, `listener.checkNewConnections(at:server:)`, `server.dropClient(_:network:crashed:)` and `session.shutDown()`. C names appear only in comments that cite the source |
| S6 | Clean | No new or changed file is over 300 lines: the largest are `LocalGame+Network.swift` (226), `LocalGame.swift` (222), `ControlMessage.swift` (199) and `UDPTransport.swift` (193). Every function written or grown in this phase is under 40 lines; `LocalGame.run(_:context:)` passed 40 and its `connect` case moved into a helper |
| S7 | Clean | Every packet is untrusted. **Size and shape:** decoding checks the length word against the packet size, and the size against the datagram limit. Control messages parse with a throwing reader and are dropped if malformed. **Sources:** a connection drops packets from any address but its peer. **Limits:** reliable messages are capped at 8,192 bytes; each socket's inbox holds at most 512 packets and drops the rest; the listener admits no more than `maxplayers`. Strings from the network are 8-bit Quake text, never format strings. Host names resolve to IPv4 only, and ports must lie between 1 and 65,534 |
| S8 | Clean | Every chunk has tests: `DatagramTests`, `ReliableChannelTests`, `DatagramSessionTests`, `MultiplayerTests`, `NetworkLifecycleTests` and `verify_network.py`. Deferred-test ledger unchanged |
| S9 | Clean | Every new source, test, script and patch file starts with an SPDX line. No game data is committed. `wire.tsv` holds only packets written by the harness |

## Notes

* **The C peer on macOS.** id's UDP driver was written for Linux and SunOS, and three things
  break on a BSD system. `Reference/patches/udp-macos.patch` makes the smallest fixes for them;
  the protocol code is untouched.
  * `struct qsockaddr` puts a `short` family where BSD keeps a length byte and a family byte.
  * `net_dgrm.c`'s fallback `sockaddr_in` uses a 64-bit `unsigned long` on arm64. It moves the
    address, so every client looked banned.
  * The Mac's host name may not resolve.

  The harness's `netpeer` mode runs on real time, because `NET_Connect` waits in a loop for the
  LAN search (`slist`) on `Sys_FloatTime`.
* **"Direct internet address."** The mixed sessions dial this machine's LAN address directly by
  number, the same path an internet address takes (`connect <address>` with `port`). A session
  across the public internet, through a router's port forward, was not run: the gate machine has
  no second host outside its network.
* **`connect host:port`.** Quake's tokenizer splits words at `:`, so, as in WinQuake, the port
  comes from the `port` variable and not from the address.
* **Menus.** Hosting and joining are console commands in this phase: `maxplayers`, `port`,
  `listen`, `map` and `connect`. The multiplayer menu still says "No Communications Available".
  The join and host menus, and LAN browsing with `slist`, are left for later.
* **Console history.** As in the earlier phases, a new level clears the client's recent printed
  lines, so a joining player's console loses "trying..." once the server info arrives. WinQuake
  keeps its console across levels. It does not affect play, and it is left as it was so the
  notify lines drawn on screen still match the software parity images.
