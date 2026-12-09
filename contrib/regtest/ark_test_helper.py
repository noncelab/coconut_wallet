#!/usr/bin/env python3
"""Host helper for integration_test/ark_backend_test.dart.

The simulator calls this over http://127.0.0.1:18999 to mine blocks, fund and sign PSBTs with
bitcoind, and drive the stack's bark CLI as the counterparty wallet.

  ./contrib/regtest/ark_test_helper.py
"""

import json
import os
import re
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
REGTEST = os.path.join(HERE, 'regtest.sh')
BITCOIND = ['docker', 'exec', '-u', 'bitcoin', 'coconut-regtest-bitcoind-1', 'bitcoin-cli', '-regtest']
WALLET = ['-rpcwallet=wallet']
PORT = int(os.environ.get('ARK_TEST_HELPER_PORT', '18999'))


def run(args, timeout=180):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    if result.returncode != 0:
        raise RuntimeError(f'{" ".join(args[:6])}: {result.stderr.strip() or result.stdout.strip()}')
    return result.stdout.strip()


def btc(*args, wallet=False):
    return run(BITCOIND + (WALLET if wallet else []) + [str(a) for a in args])


def bark(*args):
    return run([REGTEST, 'run', '--rm', 'bark'] + [str(a) for a in args], timeout=300)


def first(pattern, text):
    match = re.search(pattern, text)
    if not match:
        raise RuntimeError(f'no {pattern} in: {text[-400:]}')
    return match.group(0)


def mine(n):
    btc('-generate', n)
    return {'height': int(btc('getblockcount'))}


def psbt(address, sats):
    outputs = json.dumps([{address: f'{int(sats) / 1e8:.8f}'}])
    funded = json.loads(btc('walletcreatefundedpsbt', '[]', outputs, 0, '{"replaceable": false}', wallet=True))
    return {'psbt': funded['psbt']}


def sign_send(unsigned):
    processed = json.loads(btc('walletprocesspsbt', unsigned, wallet=True))
    final = json.loads(btc('finalizepsbt', processed['psbt']))
    return {'txid': btc('sendrawtransaction', final['hex'])}


ROUTES = {
    '/height': lambda q: {'height': int(btc('getblockcount'))},
    '/mine': lambda q: mine(q.get('n', '1')),
    '/fund': lambda q: {'txid': btc('sendtoaddress', q['address'], q['btc'], wallet=True)},
    '/newaddress': lambda q: {'address': btc('getnewaddress', wallet=True)},
    '/psbt': lambda q: psbt(q['address'], q['sats']),
    '/bark/address': lambda q: {'address': first(r'tark1[a-z0-9]+', bark('address'))},
    '/bark/invoice': lambda q: {'invoice': first(r'lnbcrt[a-z0-9]+', bark('lightning', 'invoice', f"{q['sats']} sats"))},
    '/bark/send': lambda q: {'output': bark('send', q['to'], *([f"{q['sats']} sats"] if 'sats' in q else []))[-400:]},
    '/bark/claim': lambda q: {'output': bark('lightning', 'claim')[-400:]},
    '/bark/balance': lambda q: {'output': bark('balance')[-400:]},
}


class Handler(BaseHTTPRequestHandler):
    def _reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        route = ROUTES.get(url.path)
        if route is None:
            return self._reply(404, {'error': f'unknown {url.path}'})
        query = {k: v[0] for k, v in parse_qs(url.query).items()}
        try:
            self._reply(200, route(query))
        except Exception as error:
            self._reply(500, {'error': str(error)})

    def do_POST(self):
        if self.path != '/signsend':
            return self._reply(404, {'error': f'unknown {self.path}'})
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        try:
            self._reply(200, sign_send(body['psbt']))
        except Exception as error:
            self._reply(500, {'error': str(error)})

    def log_message(self, fmt, *args):
        print(f'[helper] {self.path.split("?")[0]} {fmt % args}', flush=True)


if __name__ == '__main__':
    print(f'ark test helper on http://127.0.0.1:{PORT}', flush=True)
    ThreadingHTTPServer(('127.0.0.1', PORT), Handler).serve_forever()
