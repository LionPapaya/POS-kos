#!/usr/bin/env python3
"""Set up the Piper neural voices used by serve.py and voice-lab.html.

Creates a venv with piper-tts in the voice folder and downloads the voice models from
rhasspy/piper-voices on Hugging Face. Run it again at any time: models that are already
complete are skipped, and models that are missing or cut short are downloaded again.

The voice folder is POS_VOICE_DIR if set, otherwise ~/.local/share/pos-voice.

    python3 setup_voices.py           # install and download
    python3 setup_voices.py --check   # only report what is missing
"""
import argparse
import os
import subprocess
import sys
import urllib.request
from pathlib import Path

from serve import VOICE_DIR, VOICE_MODELS

PIPER_PACKAGE = 'piper-tts==1.9.0'
BASE_URL = 'https://huggingface.co/rhasspy/piper-voices/resolve/main'


def model_url(name, extension):
    """e.g. en_GB-jenny_dioco-medium -> en/en_GB/jenny_dioco/medium/en_GB-jenny_dioco-medium.onnx"""
    language, rest = name.split('-', 1)
    voice, quality = rest.rsplit('-', 1)
    return f'{BASE_URL}/{language.split("_")[0]}/{language}/{voice}/{quality}/{name}{extension}'


def venv_python():
    return VOICE_DIR / ('venv/Scripts/python.exe' if os.name == 'nt' else 'venv/bin/python')


def install_piper(check_only):
    python = venv_python()
    if not python.exists():
        if check_only:
            print('missing: venv with piper-tts')
            return False
        print(f'creating venv in {VOICE_DIR / "venv"}')
        subprocess.run([sys.executable, '-m', 'venv', str(VOICE_DIR / 'venv')], check=True)
    if check_only:
        probe = subprocess.run([str(python), '-c', 'import piper_tts'], capture_output=True)
        print('piper-tts: ok' if probe.returncode == 0 else 'missing: piper-tts')
        return probe.returncode == 0
    print(f'installing {PIPER_PACKAGE}')
    subprocess.run([str(python), '-m', 'pip', 'install', '--quiet', '--upgrade', PIPER_PACKAGE], check=True)
    return True


def remote_size(url):
    request = urllib.request.Request(url, method='HEAD')
    with urllib.request.urlopen(request, timeout=30) as reply:
        return int(reply.headers['Content-Length'])


def fetch_model(name, check_only):
    folder = VOICE_DIR / 'voices'
    folder.mkdir(parents=True, exist_ok=True)
    ok = True
    for extension in ('.onnx.json', '.onnx'):
        target = folder / f'{name}{extension}'
        url = model_url(name, extension)
        expected = remote_size(url)
        if target.exists() and target.stat().st_size == expected:
            continue
        if check_only:
            print(f'missing or incomplete: {target.name}')
            ok = False
            continue
        print(f'downloading {target.name} ({expected // 1_000_000} MB)')
        partial = target.with_name(target.name + '.part')
        with urllib.request.urlopen(url, timeout=60) as reply, open(partial, 'wb') as out:
            while chunk := reply.read(1 << 20):
                out.write(chunk)
        if partial.stat().st_size != expected:
            partial.unlink()
            print(f'download of {target.name} was cut short; run again')
            ok = False
            continue
        os.replace(partial, target)
    return ok


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--check', action='store_true', help='only report what is missing')
    args = parser.parse_args()
    print(f'voice folder: {VOICE_DIR}')
    ok = install_piper(args.check)
    for name in sorted(VOICE_MODELS.values()):
        ok = fetch_model(name, args.check) and ok
    print('all voices ready' if ok else 'not finished: see the lines above')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
