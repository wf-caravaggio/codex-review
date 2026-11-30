"""Socket-level edge cases supplement the real shared-server integration test."""
import importlib.util
import json
from pathlib import Path
import socket
import struct
import tempfile
import threading
import unittest

spec = importlib.util.spec_from_file_location('codex_bridge', Path(__file__).resolve().parents[1] / 'scripts/bridge.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


def frame(payload, opcode=1, final=True):
    size = len(payload)
    prefix = bytes([(0x80 if final else 0) | opcode])
    if size < 126:
        prefix += bytes([size])
    elif size < 65536:
        prefix += bytes([126]) + struct.pack('!H', size)
    else:
        prefix += bytes([127]) + struct.pack('!Q', size)
    return prefix + payload


class BridgeTransport(unittest.TestCase):
    def pair(self):
        client, peer = socket.socketpair()
        client.settimeout(2); peer.settimeout(2)
        self.addCleanup(client.close); self.addCleanup(peer.close)
        connection = bridge.WS.__new__(bridge.WS)
        connection.s, connection.buf, connection.seq, connection.events = client, b'', 0, []
        return connection, peer

    def test_masked_outbound_frames_cover_length_boundaries(self):
        for size in [125, 126, 65535, 65536]:
            with self.subTest(size=size):
                connection, peer = self.pair()
                content = b'x' * size
                connection.frame(content)
                first = peer.recv(14)
                self.assertEqual(first[0], 0x81)
                self.assertTrue(first[1] & 0x80)
                kind = first[1] & 127
                offset = 2 if kind < 126 else 4 if kind == 126 else 10
                length = kind if kind < 126 else struct.unpack('!H', first[2:4])[0] if kind == 126 else struct.unpack('!Q', first[2:10])[0]
                self.assertEqual(length, size)
                mask = first[offset:offset + 4]
                encoded = first[offset + 4:]
                while len(encoded) < length:
                    encoded += peer.recv(length - len(encoded))
                self.assertEqual(bytes(value ^ mask[i % 4] for i, value in enumerate(encoded)), content)

    def test_fragmented_unicode_message_with_interleaved_ping(self):
        connection, peer = self.pair()
        payload = json.dumps({'text': '中文'}, ensure_ascii=False).encode()
        peer.sendall(frame(payload[:11], final=False) + frame(b'ping', opcode=9) + frame(payload[11:], opcode=0))
        self.assertEqual(connection.recv(), {'text': '中文'})
        self.assertEqual(peer.recv(2)[0], 0x8A)

    def test_rpc_ignores_notifications_and_preserves_server_error(self):
        connection, peer = self.pair()
        peer.sendall(frame(json.dumps({'method': 'notice', 'params': {}}).encode()) +
                     frame(json.dumps({'id': 1, 'error': {'code': -32600, 'message': 'not found'}}).encode()))
        with self.assertRaisesRegex(RuntimeError, 'not found'):
            connection.req('thread/read', {'threadId': 'missing'})
        self.assertEqual(len(connection.events), 1)

    def test_closed_peer_is_an_error(self):
        connection, peer = self.pair()
        peer.close()
        with self.assertRaises(EOFError):
            connection.recv()

    def test_handshake_rejects_wrong_accept_and_early_close(self):
        for mode in ['wrong_accept', 'close']:
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                path = str(Path(directory) / 'test.sock')
                listener = socket.socket(socket.AF_UNIX)
                listener.bind(path); listener.listen(1)
                def serve():
                    peer, _ = listener.accept()
                    with peer:
                        request = b''
                        while b'\r\n\r\n' not in request:
                            request += peer.recv(1024)
                        if mode == 'wrong_accept':
                            peer.sendall(b'HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: wrong\r\n\r\n')
                worker = threading.Thread(target=serve)
                worker.start()
                with self.assertRaises((ValueError, EOFError)):
                    bridge.WS(path)
                worker.join(timeout=2)
                listener.close()


if __name__ == '__main__':
    unittest.main(verbosity=2)
