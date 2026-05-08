#!/usr/bin/env python3
"""Verify an ElevenLabs API key without launching Speakmore.

Checks:
1. Basic auth against GET /v1/models
2. Subscription/quota info against GET /v1/user/subscription
3. Optional speech-to-text upload probe against POST /v1/speech-to-text

Usage:
  python3 scripts/check_elevenlabs_key.py --api-key <key>
  ELEVENLABS_API_KEY=<key> python3 scripts/check_elevenlabs_key.py
  python3 scripts/check_elevenlabs_key.py --env-file /path/to/.env
  python3 scripts/check_elevenlabs_key.py --probe-stt
  python3 scripts/check_elevenlabs_key.py --probe-stt --audio-file /path/to/sample.wav
"""

from __future__ import annotations

import argparse
import mimetypes
import json
import os
import subprocess
import sys
import tempfile
import urllib.error
import urllib.request
import uuid
import wave
from array import array
from pathlib import Path


API_BASE = "https://api.elevenlabs.io/v1"


def load_key_from_env_file(path: Path) -> str | None:
    if not path.exists():
        return None

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or not line.startswith("ELEVENLABS_API_KEY="):
            continue
        value = line.split("=", 1)[1].strip().strip("\"'")
        print(f"Found API key in {path}: {redact_key(value)}")
        return value or None
    return None


def get_json(path: str, api_key: str) -> tuple[int, dict | list | str]:
    request = urllib.request.Request(
        f"{API_BASE}{path}",
        headers={
            "xi-api-key": api_key,
            "Content-Type": "application/json",
            "User-Agent": "speakmore-key-check/1.0",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            body = response.read().decode("utf-8")
            return response.status, json.loads(body) if body else {}
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(body)
        except json.JSONDecodeError:
            parsed = body
        return exc.code, parsed


def build_multipart_form(fields: dict[str, str], file_field: str, file_path: Path) -> tuple[bytes, str]:
    boundary = f"----SpeakmoreBoundary{uuid.uuid4().hex}"
    lines: list[bytes] = []

    for name, value in fields.items():
        lines.extend(
            [
                f"--{boundary}".encode(),
                f'Content-Disposition: form-data; name="{name}"'.encode(),
                b"",
                value.encode(),
            ]
        )

    mime_type = mimetypes.guess_type(file_path.name)[0] or "application/octet-stream"
    file_bytes = file_path.read_bytes()
    lines.extend(
        [
            f"--{boundary}".encode(),
            f'Content-Disposition: form-data; name="{file_field}"; filename="{file_path.name}"'.encode(),
            f"Content-Type: {mime_type}".encode(),
            b"",
            file_bytes,
        ]
    )
    lines.append(f"--{boundary}--".encode())
    lines.append(b"")

    body = b"\r\n".join(lines)
    return body, boundary


def post_transcription(api_key: str, audio_path: Path, model_id: str = "scribe_v2") -> tuple[int, dict | list | str]:
    body, boundary = build_multipart_form({"model_id": model_id}, "file", audio_path)
    request = urllib.request.Request(
        f"{API_BASE}/speech-to-text",
        data=body,
        method="POST",
        headers={
            "xi-api-key": api_key,
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "User-Agent": "speakmore-key-check/1.0",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            payload = response.read().decode("utf-8")
            return response.status, json.loads(payload) if payload else {}
    except urllib.error.HTTPError as exc:
        payload = exc.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(payload)
        except json.JSONDecodeError:
            parsed = payload
        return exc.code, parsed


def create_silence_wav(path: Path, seconds: float = 1.0, sample_rate: int = 16000) -> None:
    frame_count = max(1, int(seconds * sample_rate))
    silence = array("h", [0] * frame_count)
    with wave.open(str(path), "wb") as wav_file:
        wav_file.setnchannels(1)
        wav_file.setsampwidth(2)
        wav_file.setframerate(sample_rate)
        wav_file.writeframes(silence.tobytes())


def create_probe_audio(path: Path, text: str) -> tuple[Path, str]:
    say_binary = "/usr/bin/say"
    if os.path.exists(say_binary):
        try:
            subprocess.run(
                [say_binary, "-o", str(path), text],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            return path, "macOS say"
        except subprocess.CalledProcessError:
            pass

    fallback_path = path.with_suffix(".wav")
    create_silence_wav(fallback_path)
    return fallback_path, "generated silence fallback"


def redact_key(api_key: str) -> str:
    if len(api_key) <= 8:
        return "*" * len(api_key)
    return f"{api_key[:4]}…{api_key[-4:]}"


def print_json(label: str, value: dict | list | str) -> None:
    if isinstance(value, str):
        print(f"{label}: {value}")
        return
    print(f"{label}:")
    print(json.dumps(value, indent=2, sort_keys=True))


def main() -> int:
    parser = argparse.ArgumentParser(description="Check an ElevenLabs API key.")
    parser.add_argument("--api-key", help="API key to test")
    parser.add_argument(
        "--env-file",
        help="Read ELEVENLABS_API_KEY from this .env file",
    )
    parser.add_argument(
        "--probe-stt",
        action="store_true",
        help="Upload a tiny audio sample to the STT API",
    )
    parser.add_argument(
        "--audio-file",
        help="Audio file to upload for the STT probe instead of generating one",
    )
    parser.add_argument(
        "--probe-text",
        default="hello from the Speakmore key check",
        help="Text for the generated macOS speech probe",
    )
    parser.add_argument(
        "--model-id",
        default="scribe_v2",
        help="Speech-to-text model for the probe upload",
    )
    args = parser.parse_args()

    api_key = args.api_key
    if not api_key and args.env_file:
        api_key = load_key_from_env_file(Path(args.env_file))
    if not api_key:
        api_key = os.getenv("ELEVENLABS_API_KEY")

    if not api_key:
        print("No API key provided. Use --api-key, --env-file, or ELEVENLABS_API_KEY.", file=sys.stderr)
        return 2

    print(f"Testing ElevenLabs key {redact_key(api_key)}")

    models_status, models_body = get_json("/models", api_key)
    if models_status != 200:
        print(f"Auth check failed: HTTP {models_status}")
        print_json("Response", models_body)
        return 1

    model_count = len(models_body) if isinstance(models_body, list) else None
    print(f"Auth check passed: GET /v1/models returned HTTP 200" + (f" ({model_count} models)" if model_count is not None else ""))

    subscription_status, subscription_body = get_json("/user/subscription", api_key)
    if subscription_status == 200 and isinstance(subscription_body, dict):
        print("Subscription check passed: GET /v1/user/subscription returned HTTP 200")

        interesting = {
            key: subscription_body.get(key)
            for key in [
                "tier",
                "character_count",
                "character_limit",
                "can_extend_character_limit",
                "allowed_to_extend_character_limit",
                "next_invoice",
                "has_open_invoices",
            ]
            if key in subscription_body
        }
        if interesting:
            print_json("Subscription summary", interesting)
        else:
            print_json("Subscription response", subscription_body)
    else:
        print(f"Subscription check failed: HTTP {subscription_status}")
        print_json("Response", subscription_body)
        print("This can mean the key is valid but restricted for that endpoint.")

    if args.probe_stt:
        with tempfile.TemporaryDirectory(prefix="speakmore-key-check-") as tmpdir:
            if args.audio_file:
                audio_path = Path(args.audio_file).expanduser()
                audio_source = "user-provided file"
                if not audio_path.exists():
                    print(f"STT probe skipped: audio file not found: {audio_path}", file=sys.stderr)
                    return 1
            else:
                generated_path = Path(tmpdir) / "probe.aiff"
                audio_path, audio_source = create_probe_audio(generated_path, args.probe_text)

            print(f"Running STT probe with {audio_source}: {audio_path}")
            stt_status, stt_body = post_transcription(api_key, audio_path, model_id=args.model_id)

            if stt_status == 200 and isinstance(stt_body, dict):
                transcript = stt_body.get("text", "")
                language_code = stt_body.get("language_code")
                print("STT probe passed: POST /v1/speech-to-text returned HTTP 200")
                if language_code:
                    print(f"Detected language: {language_code}")
                if transcript:
                    print(f"Transcript: {transcript}")
                else:
                    print_json("STT response", stt_body)
            else:
                print(f"STT probe failed: HTTP {stt_status}")
                print_json("Response", stt_body)
                return 1

    print("Note: a valid key can still fail realtime STT if its scope or quota blocks speech-to-text.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
