import socket, os, base64, hashlib, struct, json, sys
from pathlib import Path

class WS:

    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        try:
            self._initialize(path)
        except BaseException:
            self.s.close()
            raise

    def _initialize(self, path):
        self.s.settimeout(15)
        self.s.connect(path)
        self.buf = b''
        self.seq = 0
        self.events = []
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall(f'GET / HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n'.encode())
        while b'\r\n\r\n' not in self.buf:
            chunk = self.s.recv(4096)
            if not chunk:
                raise EOFError('socket closed during WebSocket handshake')
            self.buf += chunk
        (hdr, self.buf) = self.buf.split(b'\r\n\r\n', 1)
        expected = base64.b64encode(hashlib.sha1((key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest())
        headers = dict((name.lower(), value.strip()) for name, value in
                       (line.split(b':', 1) for line in hdr.split(b'\r\n')[1:]))
        if b' 101 ' not in hdr.split(b'\r\n')[0] or headers.get(b'sec-websocket-accept') != expected:
            raise ValueError('invalid WebSocket upgrade response')
        self.req('initialize', {'clientInfo': {'name': 'nvim_codex_review', 'version': '0.1.0'}})
        self.send({'method': 'initialized', 'params': {}})

    def take(self, n):
        while len(self.buf) < n:
            chunk = self.s.recv(max(4096, n - len(self.buf)))
            if not chunk:
                raise EOFError('websocket closed')
            self.buf += chunk
        (out, self.buf) = (self.buf[:n], self.buf[n:])
        return out

    def frame(self, data, op=1):
        if isinstance(data, str):
            data = data.encode()
        n = len(data)
        hdr = bytes([128 | op])
        hdr += bytes([128 | n]) if n < 126 else bytes([128 | 126]) + struct.pack('!H', n) if n < 65536 else bytes([128 | 127]) + struct.pack('!Q', n)
        mask = os.urandom(4)
        self.s.sendall(hdr + mask + bytes((b ^ mask[i % 4] for (i, b) in enumerate(data))))

    def send(self, obj):
        self.frame(json.dumps(obj))

    def recv(self):
        chunks = []
        while True:
            (a, b) = self.take(2)
            n = b & 127
            if n == 126:
                n = struct.unpack('!H', self.take(2))[0]
            elif n == 127:
                n = struct.unpack('!Q', self.take(8))[0]
            if n > 16 * 1024 * 1024:
                raise ValueError('WebSocket frame exceeds 16 MiB')
            mask = self.take(4) if b & 128 else None
            data = self.take(n)
            if mask:
                data = bytes((v ^ mask[i % 4] for (i, v) in enumerate(data)))
            op = a & 15
            if op == 8:
                raise EOFError('peer closed')
            if op == 9:
                self.frame(data, 10)
                continue
            if op == 10:
                continue
            chunks.append(data)
            if a & 128:
                return json.loads(b''.join(chunks))

    def req(self, method, params):
        self.seq += 1
        idx = self.seq
        self.send({'id': idx, 'method': method, 'params': params})
        while True:
            r = self.recv()
            if r.get('id') == idx:
                if 'error' in r:
                    raise RuntimeError(json.dumps(r['error']))
                return r['result']
            self.events.append(r)

    def close(self):
        self.s.close()

def main():
    payload = json.load(sys.stdin)
    path = payload.get('socket') or str(Path.home() / '.codex/app-server-control/app-server-control.sock')
    c = WS(path)
    try:
        if payload.get('action') == 'list':
            params = {'limit': 50, 'useStateDbOnly': True, 'sortKey': 'updated_at'}
            if payload.get('cursor'):
                params['cursor'] = payload['cursor']
            result = c.req('thread/list', params)
            fields = ('id', 'name', 'preview', 'cwd', 'status')
            result['data'] = [{k: t.get(k) for k in fields} for t in result.get('data', [])]
        elif payload.get('action') == 'read':
            result = c.req('thread/read', {'threadId': payload['threadId']})
            result = {'thread': {k: result['thread'].get(k) for k in ('id', 'name', 'preview', 'cwd', 'status')}}
        else:
            raise ValueError('Unknown action')
        print(json.dumps(result, ensure_ascii=False))
    finally:
        c.close()
if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, EOFError, RuntimeError, KeyError, AssertionError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
