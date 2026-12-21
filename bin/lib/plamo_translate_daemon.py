#!/usr/bin/env python3
"""Local Unix-socket translation daemon using pfnet/plamo-3-translate-0.8b-MLX-4bit.

Protocol matches apple-translate-daemon (--client):
  Request JSON (followed by EOF / SHUT_WR): {"source": "ja", "target": "en", "text": "..."}
  Response JSON: {"ok": true, "text": "..."} or {"ok": false, "error": "..."}
Never logs user text or translations.
"""

import json
import math
import os
import signal
import socket
import sys
import time
from pathlib import Path

os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")

import mlx.core as mx
from mlx_lm import generate, load
from mlx_lm.sample_utils import make_sampler

MODEL_ID = os.environ.get("PLAMO_TRANSLATE_MODEL", "pfnet/plamo-3-translate-0.8b-MLX-4bit")
DEFAULT_IDLE_TIMEOUT_SEC = 600.0
MAX_REQUEST_BYTES = 1_048_576
SOCKET_TIMEOUT_SEC = 5.0


def clean_output(text: str) -> str:
    for marker in ("<|plamo:tag|>", "<|plamo:bos|>", "<|plamo:eos|>"):
        if marker in text:
            text = text.split(marker, 1)[0]
    return text.strip()


def read_all(conn: socket.socket, max_bytes: int) -> bytes:
    chunks = []
    total = 0
    while True:
        chunk = conn.recv(8192)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise ValueError("payload_too_large")
        chunks.append(chunk)
    return b"".join(chunks)


def build_prompt(tokenizer, source: str, target: str, text: str) -> str:
    # Reserve PFML token guard to match chat_template.jinja validation.
    if "<|plamo:" in text:
        raise ValueError("reserved_token")
    return tokenizer.apply_chat_template(
        [{"role": "user", "content": text}],
        tokenize=False,
        add_generation_prompt=True,
        source_lang=source,
        target_lang=target,
    )


def translate_once(model, tokenizer, sampler, source: str, target: str, text: str) -> str:
    prompt = build_prompt(tokenizer, source, target, text)
    # Cap generation length relative to input to avoid runaway loops on odd inputs.
    max_tokens = min(max(len(text) * 4, 128), 2048)
    raw = generate(
        model,
        tokenizer,
        prompt=prompt,
        max_tokens=max_tokens,
        sampler=sampler,
        verbose=False,
    )
    return clean_output(raw)


def run_server(socket_path: str, idle_timeout_sec: float = DEFAULT_IDLE_TIMEOUT_SEC) -> int:
    signal.signal(signal.SIGPIPE, signal.SIG_IGN)
    stop_requested = False

    def handle_stop(_signum, _frame):
        nonlocal stop_requested
        stop_requested = True

    signal.signal(signal.SIGTERM, handle_stop)
    signal.signal(signal.SIGINT, handle_stop)

    sock_file = Path(socket_path)
    sock_file.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(sock_file.parent, 0o700)

    if sock_file.exists():
        sock_file.unlink()

    mx.set_cache_limit(128 * 1024 * 1024)
    model, tokenizer = load(
        MODEL_ID,
        tokenizer_config={"trust_remote_code": True},
        model_config={},
        trust_remote_code=True,
    )
    for tok in ("<|plamo:tag|>", "<|plamo:bos|>", "<|plamo:eos|>"):
        tid = tokenizer.convert_tokens_to_ids(tok)
        if isinstance(tid, int) and tid >= 0:
            tokenizer.add_eos_token(tok)

    sampler = make_sampler(temp=0.0)

    # Warm up Metal kernels and numba tokenizer before accepting connections.
    _ = translate_once(model, tokenizer, sampler, "en", "ja", "test")
    _ = translate_once(model, tokenizer, sampler, "ja", "en", "テスト")

    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old_umask = os.umask(0o077)
    try:
        server.bind(socket_path)
        os.chmod(socket_path, 0o600)
    finally:
        os.umask(old_umask)

    server.listen(16)
    server.settimeout(1.0)
    print("plamo-translate-daemon: ready", file=sys.stderr, flush=True)
    last_activity = time.monotonic()

    try:
        while not stop_requested:
            try:
                conn, _ = server.accept()
            except socket.timeout:
                if idle_timeout_sec > 0 and (time.monotonic() - last_activity) >= idle_timeout_sec:
                    print("plamo-translate-daemon: idle timeout, exiting", file=sys.stderr, flush=True)
                    break
                continue
            except OSError:
                if stop_requested:
                    break
                continue

            last_activity = time.monotonic()
            with conn:
                conn.settimeout(SOCKET_TIMEOUT_SEC)
                try:
                    raw_req = read_all(conn, MAX_REQUEST_BYTES)
                    req = json.loads(raw_req.decode("utf-8"))
                    source = str(req.get("source", "")).strip()
                    target = str(req.get("target", "")).strip()
                    text = req.get("text", "")
                    if not isinstance(text, str) or not text or not source or not target:
                        resp = {"ok": False, "error": "invalid_request"}
                    else:
                        translated = translate_once(model, tokenizer, sampler, source, target, text)
                        if translated:
                            resp = {"ok": True, "text": translated}
                        else:
                            resp = {"ok": False, "error": "empty_translation"}
                except Exception:
                    resp = {"ok": False, "error": "translation_failed"}

                try:
                    conn.sendall(json.dumps(resp, ensure_ascii=False).encode("utf-8"))
                except OSError:
                    pass
            last_activity = time.monotonic()
    finally:
        server.close()
        try:
            if sock_file.exists():
                sock_file.unlink()
        except OSError:
            pass

    return 0


def parse_non_negative_float(raw: str) -> float:
    value = float(raw)
    if not math.isfinite(value) or value < 0:
        raise ValueError("idle timeout must be non-negative")
    return value


def main() -> int:
    args = sys.argv[1:]
    if len(args) not in (2, 4) or args[0] != "--serve":
        print(
            "Usage: plamo_translate_daemon.py --serve <socket> [--idle-timeout <seconds>]",
            file=sys.stderr,
        )
        return 2

    socket_path = args[1]
    raw_idle = os.environ.get("PLAMO_TRANSLATE_IDLE_SEC", str(DEFAULT_IDLE_TIMEOUT_SEC))
    if len(args) == 4:
        if args[2] != "--idle-timeout":
            print(
                "Usage: plamo_translate_daemon.py --serve <socket> [--idle-timeout <seconds>]",
                file=sys.stderr,
            )
            return 2
        raw_idle = args[3]

    try:
        idle_timeout_sec = parse_non_negative_float(raw_idle)
    except ValueError:
        print(
            "Usage: plamo_translate_daemon.py --serve <socket> [--idle-timeout <seconds>]",
            file=sys.stderr,
        )
        return 2

    return run_server(socket_path, idle_timeout_sec=idle_timeout_sec)


if __name__ == "__main__":
    raise SystemExit(main())
