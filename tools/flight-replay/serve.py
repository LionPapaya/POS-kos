#!/usr/bin/env python3
"""Serve the local replay, logbook and mission control, without external packages.

The server only listens on this computer and only reads the flight logs. The
log folder comes from ksp_root in local.json, or from --logs.
"""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
import argparse
import hashlib
import importlib.util
import io
import json
import os
import re
import shutil
import sys
import threading
import time
import wave
import webbrowser

import logbook

LOG_ROUTE = re.compile(r"^/api/log/(flight_\d+)/(flight|events)\.csv$")
TAIL_ROUTE = re.compile(r"^/api/tail/(flight_\d+)/(flight|events)$")
CHUNK = 4 * 1024 * 1024
LIVE_SECONDS = 20

# Neural voices for the Piper engine (see ~/.local/share/pos-voice). Keys are what the page asks for.
VOICE_DIR = Path(os.environ.get('POS_VOICE_DIR') or Path.home() / '.local/share/pos-voice')
VENV_PYTHON = VOICE_DIR / ('venv/Scripts/python.exe' if os.name == 'nt' else 'venv/bin/python')
VOICE_MODELS = {'ryan': 'en_US-ryan-medium', 'lessac': 'en_US-lessac-medium',
                'alan': 'en_GB-alan-medium', 'jenny': 'en_GB-jenny_dioco-medium',
                'ryan-high': 'en_US-ryan-high', 'lessac-high': 'en_US-lessac-high',
                'cori-high': 'en_GB-cori-high', 'john': 'en_US-john-medium',
                'norman': 'en_US-norman-medium', 'northern-male': 'en_GB-northern_english_male-medium',
                'joe': 'en_US-joe-medium', 'bryce': 'en_US-bryce-medium', 'mike': 'en_US-mike-medium',
                'hfc-male': 'en_US-hfc_male-medium', 'reza': 'en_US-reza_ibrahim-medium'}
SPEECH_CACHE = VOICE_DIR / 'cache'
MAX_SPEECH = 400
_voices, _voice_lock = {}, threading.Lock()


def speech_cache_path(key, text, speed=1.0):
    digest = hashlib.sha256(f'{VOICE_MODELS[key]}\n{speed:.2f}\n{text}'.encode()).hexdigest()
    return SPEECH_CACHE / (digest + '.wav')


def speech_wav(key, text, speed=1.0):
    """WAV bytes for one callout. Results are cached on disk, so repeats cost nothing.

    Speed is done by Piper's length scale, so pitch stays the same. Raises RuntimeError
    when Piper cannot run here; the page then uses the browser voice.
    """
    name = VOICE_MODELS[key]
    cached = speech_cache_path(key, text, speed)
    if cached.is_file():
        return cached.read_bytes()
    try:
        from piper_tts import PiperVoice, SynthesisConfig
    except ImportError as error:
        raise RuntimeError('Piper is not installed for this Python') from error
    model = VOICE_DIR / 'voices' / f'{name}.onnx'
    if not model.is_file():
        raise RuntimeError(f'Voice model missing: {model.name}')
    with _voice_lock:
        if name not in _voices:
            _voices[name] = PiperVoice.load(str(model))
        voice = _voices[name]
        config = SynthesisConfig(length_scale=voice.config.length_scale / speed)
        buffer = io.BytesIO()
        with wave.open(buffer, 'wb') as wav:
            voice.synthesize_wav(text, wav, syn_config=config)
    data = buffer.getvalue()
    SPEECH_CACHE.mkdir(parents=True, exist_ok=True)
    cached.write_bytes(data)
    return data


def recent_flights(log_dir, count=12, now=None):
    """Newest flights with the seconds since either file was last written."""
    now = time.time() if now is None else now
    result = []
    for folder in logbook.flight_dirs(log_dir)[-count:]:
        modified, size = 0, 0
        for name in ("flight.csv", "events.csv"):
            try:
                stat = (folder / name).stat()
            except OSError:
                continue
            modified, size = max(modified, stat.st_mtime), size + stat.st_size
        if modified:
            result.append({"id": folder.name, "age": round(max(0, now - modified), 1),
                           "bytes": size})
    return sorted(result, key=lambda item: item["age"])


def tail(path, offset, limit=CHUNK):
    """Whole lines written since ``offset``: (bytes, next offset, file size).

    A shorter file means the log was replaced, so reading restarts at zero. A
    line still being written stays for the next request.
    """
    size = path.stat().st_size
    if offset < 0 or offset > size:
        offset = 0
    with open(path, "rb") as handle:
        handle.seek(offset)
        data = handle.read(limit)
    end = data.rfind(b"\n") + 1
    return data[:end], offset + end, size


class Handler(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map,
                      '.js': 'text/javascript', '.obj': 'text/plain'}
    log_dir = None
    index_lock = threading.Lock()

    def end_headers(self):
        self.send_header('Cache-Control', 'no-cache')
        super().end_headers()

    def log_message(self, format, *args):
        if not self.path.startswith('/api/'):
            super().log_message(format, *args)

    def send_body(self, body, content_type, headers=()):
        self.send_response(200)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(body)))
        for name, value in headers:
            self.send_header(name, str(value))
        self.end_headers()
        self.wfile.write(body)

    def send_json(self, value):
        self.send_body(json.dumps(value).encode(), 'application/json')

    def do_GET(self):
        # Refuse other host names so a web page cannot reach the logs by DNS rebinding.
        host = (self.headers.get('Host') or '').split(':')[0]
        if host not in ('127.0.0.1', 'localhost'):
            return self.send_error(403)
        url = urlsplit(self.path)
        if not url.path.startswith('/api/'):
            return super().do_GET()
        try:
            self.api(url.path, parse_qs(url.query))
        except FileNotFoundError:
            self.send_error(404, 'No such log')
        except (BrokenPipeError, ConnectionError):
            pass
        except (OSError, ValueError) as error:
            self.send_error(500, str(error)[:200])

    def api(self, path, query):
        if path == '/api/speak':
            key = query.get('voice', [''])[0]
            text = query.get('text', [''])[0].strip()
            try:
                speed = float(query.get('speed', ['1'])[0])
            except ValueError:
                speed = 0
            if key not in VOICE_MODELS or not text or len(text) > MAX_SPEECH or not 0.5 <= speed <= 1.5:
                return self.send_error(400, 'Unknown voice, text or speed (0.5 to 1.5)')
            try:
                return self.send_body(speech_wav(key, text, speed), 'audio/wav')
            except RuntimeError as error:
                return self.send_error(503, str(error)[:200])
        if not self.log_dir or not self.log_dir.is_dir():
            return self.send_error(404, 'No log folder: set ksp_root in local.json or pass --logs')
        if path == '/api/live':
            flights = recent_flights(self.log_dir)
            active = next((f['id'] for f in flights if f['age'] <= LIVE_SECONDS), None)
            return self.send_json({'active': active, 'flights': flights})
        if path == '/api/logbook':
            with self.index_lock:
                flights = logbook.refresh(self.log_dir)
            notes = logbook.descriptions(self.log_dir)
            return self.send_json({'logDir': str(self.log_dir), 'flights': [
                {**flight, **{key: notes.get(flight['id'], {}).get(key)
                              for key in ('summary', 'tags')}} for flight in flights]})
        match = LOG_ROUTE.match(path)
        if match:
            source = self.log_dir / match.group(1) / f'{match.group(2)}.csv'
            with open(source, 'rb') as handle:
                self.send_response(200)
                self.send_header('Content-Type', 'text/csv; charset=utf-8')
                self.end_headers()
                shutil.copyfileobj(handle, self.wfile)
            return
        match = TAIL_ROUTE.match(path)
        if match:
            source = self.log_dir / match.group(1) / f'{match.group(2)}.csv'
            data, position, size = tail(source, int(query.get('offset', ['0'])[0]))
            return self.send_body(data, 'text/csv; charset=utf-8',
                                  [('X-Next-Offset', position), ('X-File-Size', size),
                                   ('X-Age', round(max(0, time.time() - source.stat().st_mtime), 1))])
        self.send_error(404)


def make_server(port, log_dir):
    root = Path(__file__).resolve().parent
    handler = type('ReplayHandler', (Handler,), {'log_dir': Path(log_dir) if log_dir else None})
    return ThreadingHTTPServer(('127.0.0.1', port), partial(handler, directory=str(root)))


def main():
    # Piper lives in its own venv. Re-run under it once so plain `python3 serve.py` gets neural voices.
    if (VENV_PYTHON.exists() and importlib.util.find_spec('piper_tts') is None
            and not os.environ.get('POS_VOICE_REEXEC')):
        os.environ['POS_VOICE_REEXEC'] = '1'
        os.execv(str(VENV_PYTHON), [str(VENV_PYTHON), str(Path(__file__).resolve()), *sys.argv[1:]])
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', type=int, default=8766)
    parser.add_argument('--open', action='store_true', help='open in the default browser')
    parser.add_argument('--logs', type=Path, default=logbook.default_log_dir(),
                        help='POS_logs folder')
    parser.add_argument('--page', default='', choices=['', 'logbook', 'mission'],
                        help='which page --open shows')
    args = parser.parse_args()
    server = make_server(args.port, args.logs)
    url = f'http://127.0.0.1:{args.port}'
    print(f'POS Flight Replay: {url}\n'
          f'  logbook:         {url}/logbook.html\n'
          f'  mission control: {url}/mission.html\n'
          f'Logs: {args.logs if args.logs and args.logs.is_dir() else "not found"}\n'
          'Ctrl-C to stop.', flush=True)
    if args.open:
        webbrowser.open(f'{url}/{args.page}.html' if args.page else url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
