#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Mixed Swift/C network sessions over UDP (the Phase 9 gate, T9.5).

The C reference is built with id's UDP driver (`net_bsd.c`, `net_dgrm.c`, `net_udp.c`) as
`quake-netpeer`; `quaketool netpeer` is the Swift engine. Both run in real time, take console
commands on standard input and report `@state <signon> <level>` lines on standard output.

For each direction (Swift client to C server, C client to Swift server) and each address (the
loopback interface, and this machine's LAN address dialled directly):

1. the server runs `maxplayers 2`, `coop 1` and `map e1m1` on a port of its own;
2. the client connects and signs on to e1m1;
3. the client chats, and the server sees it;
4. the server runs `changelevel e1m2`, and the client signs on again to e1m2;
5. the client disconnects, the server sees it leave, and both quit cleanly.
"""
import argparse
import os
from pathlib import Path
import queue
import random
import socket
import subprocess
import sys
import tempfile
import threading
import time

from build import HERE, build
from reproduce import default_data_directory, stage_run_directory
from verify_spawn import build_quaketool

TIMEOUT = 30


class Failure(Exception):
    pass


class Peer:
    """One engine in its own run folder, driven over its standard input and output."""

    def __init__(self, name, command, run):
        self.name = name
        self.lines = queue.Queue()
        self.transcript = []
        self.process = subprocess.Popen(command, cwd=run, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, env={**os.environ, 'QUAKE_REFERENCE_MODE': 'netpeer'})
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for raw in self.process.stdout:
            line = raw.decode('latin-1').rstrip('\n')
            if not line.startswith(('PackFile:', 'FindFile:')):
                self.lines.put(line)
        self.lines.put(None)

    def send(self, text):
        self.process.stdin.write(text.encode() + b'\n')
        self.process.stdin.flush()

    def expect(self, wanted, timeout=TIMEOUT):
        """Waits for a line containing `wanted`; fails on an engine error or a timeout."""
        deadline = time.monotonic() + timeout
        while True:
            try:
                line = self.lines.get(timeout=max(0.0, deadline - time.monotonic()))
            except queue.Empty:
                raise Failure(f'{self.name}: no {wanted!r} within {timeout} s') from None
            if line is None:
                raise Failure(f'{self.name}: exited with status {self.process.wait()} while waiting for {wanted!r}')
            self.transcript.append(line)
            if 'Host_Error' in line or 'Sys_Error' in line:
                raise Failure(f'{self.name}: {line}')
            if wanted in line:
                return line

    def quit(self):
        if self.process.poll() is None:
            self.process.stdin.close()
            try:
                self.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                raise Failure(f'{self.name}: did not quit') from None
        if self.process.returncode != 0:
            raise Failure(f'{self.name}: exited with status {self.process.returncode}')

    def drain(self):
        while True:
            try:
                line = self.lines.get_nowait()
            except queue.Empty:
                return self.transcript
            if line is not None:
                self.transcript.append(line)


def lan_address():
    """This machine's address on its network: the source of a route outward (no packet is sent)."""
    probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        probe.connect(('192.0.2.1', 9))
        return probe.getsockname()[0]
    finally:
        probe.close()


def session(server, client, address, port):
    server.send(f'name {server.name}\nport {port}\nmaxplayers 2\ncoop 1\nmap e1m1')
    server.expect('@state 4 maps/e1m1.bsp')
    client.send(f'name {client.name}\nport {port}\nconnect {address}')
    client.expect('@state 4 maps/e1m1.bsp')
    server.expect(f'{client.name} entered the game')
    client.send('say hello from the client')
    server.expect('hello from the client')
    server.send('changelevel e1m2')
    server.expect('@state 4 maps/e1m2.bsp')
    client.expect('@state 4 maps/e1m2.bsp')
    client.send('disconnect')
    server.expect(f'{client.name} left the game')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', type=Path, default=default_data_directory(),
                        help='retail id1 directory (default: $SWIFTQUAKE_DATA or Game Files/id1)')
    arguments = parser.parse_args()
    if not (arguments.data / 'pak0.pak').exists() and not (arguments.data / 'PAK0.PAK').exists():
        raise SystemExit(f'No retail data at {arguments.data}; set SWIFTQUAKE_DATA')

    netpeer = build(HERE / 'build', network=True)
    tool = build_quaketool()
    addresses = [('loopback', '127.0.0.1'), ('LAN', lan_address())]
    failures = 0
    with tempfile.TemporaryDirectory(dir=HERE / 'build') as workspace:
        for direction in ('Swift client to C server', 'C client to Swift server'):
            for label, address in addresses:
                runs = []
                for side in ('c', 'swift'):
                    run = Path(workspace) / f'{side}-{len(os.listdir(workspace))}'
                    run.mkdir()
                    stage_run_directory(arguments.data.resolve(), run)
                    runs.append(run)
                c = Peer('cpeer', [netpeer], runs[0])
                swift = Peer('swiftpeer', [tool, 'netpeer', '--data', runs[1] / 'id1'], runs[1])
                server, client = (c, swift) if direction.endswith('C server') else (swift, c)
                port = random.randint(40000, 49000)
                try:
                    session(server, client, address, port)
                    client.quit()
                    server.quit()
                    print(f'match\t{direction}\t{label} {address}:{port}: signed on, chatted, '
                          'changed level, left')
                except Failure as failure:
                    failures += 1
                    print(f'DIFFERS\t{direction}\t{label} {address}: {failure}')
                    for peer in (server, client):
                        if peer.process.poll() is None:
                            peer.process.kill()
                        print(f'--- {peer.name}', *peer.drain()[-40:], sep='\n')
    if failures:
        sys.exit(f'{failures} mixed session(s) failed')
    print('Swift and C peers play together over UDP in both directions.')


if __name__ == '__main__':
    main()
