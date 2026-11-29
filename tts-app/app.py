"""Bhasha Vani - text to speech for English, Telugu and other Indian languages.

Run:  pip install -r requirements.txt && python app.py
Then open http://localhost:5000
"""
import base64
import binascii
import io
import os
import shutil
import subprocess
import tempfile

from flask import Flask, jsonify, request, send_file, send_from_directory
from gtts import gTTS
from gtts.tts import gTTSError

from languages import LANGUAGES, detect, segment

MAX_CHARS = 5000
# Google TTS domain per accent; "co.in" gives Indian-accented English.
ACCENTS = {"co.in": "India", "com": "United States", "co.uk": "United Kingdom", "com.au": "Australia"}
FORMATS = {"mp3": "audio/mpeg", "mp4": "video/mp4"}
MAX_IMAGE_BYTES = 5 * 1024 * 1024

app = Flask(__name__, static_folder="static")
app.config["MAX_CONTENT_LENGTH"] = 8 * 1024 * 1024  # text + slide image


def ffmpeg_exe():
    """Bundled ffmpeg from imageio-ffmpeg, else one on PATH, else None."""
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return shutil.which("ffmpeg")


def decode_image(data_url):
    """Decode a data:image/png|jpeg;base64,... URL. Returns (bytes, ext) or raises ValueError."""
    header, _, payload = data_url.partition(",")
    if header not in ("data:image/png;base64", "data:image/jpeg;base64"):
        raise ValueError("Slide image must be a PNG or JPEG data URL.")
    try:
        raw = base64.b64decode(payload, validate=True)
    except (binascii.Error, ValueError):
        raise ValueError("Slide image is not valid base64.")
    if len(raw) > MAX_IMAGE_BYTES:
        raise ValueError("Slide image is too large.")
    return raw, ("png" if "png" in header else "jpg")


def audio_seconds(exe, path):
    """Exact audio length, by decoding it (headers of joined MP3s are unreliable)."""
    proc = subprocess.run([exe, "-nostats", "-loglevel", "quiet", "-i", path, "-f", "null", "-",
                           "-progress", "pipe:1"], capture_output=True, text=True, timeout=120)
    us = [int(l.split("=")[1]) for l in proc.stdout.splitlines()
          if l.startswith("out_time_us=") and l.split("=")[1].isdigit()]
    return us[-1] / 1e6 if us else None


def make_mp4(mp3_bytes, image=None):
    """Mux speech with a still slide into an H.264/AAC MP4.
    image: (bytes, ext) drawn by the browser; without it a plain dark frame is used."""
    exe = ffmpeg_exe()
    if not exe:
        raise RuntimeError("ffmpeg is not installed. Run: pip install imageio-ffmpeg")
    with tempfile.TemporaryDirectory() as tmp:
        audio = os.path.join(tmp, "speech.mp3")
        out = os.path.join(tmp, "speech.mp4")
        with open(audio, "wb") as f:
            f.write(mp3_bytes)
        if image:
            img = os.path.join(tmp, "slide." + image[1])
            with open(img, "wb") as f:
                f.write(image[0])
            video_in = ["-loop", "1", "-framerate", "2", "-i", img]
        else:
            video_in = ["-f", "lavfi", "-i", "color=c=0x1d1f23:s=1280x720:r=2"]
        # -shortest alone overshoots with a looped still image, so cut at the audio length.
        seconds = audio_seconds(exe, audio)
        length = ["-t", f"{seconds:.3f}"] if seconds else []
        cmd = [exe, "-hide_banner", "-loglevel", "error", "-y", *video_in, "-i", audio,
               "-map", "0:v", "-map", "1:a",
               "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2:out_range=tv,format=yuv420p",
               "-c:v", "libx264", "-tune", "stillimage", "-preset", "veryfast", "-r", "2",
               "-c:a", "aac", "-b:a", "128k", "-shortest", *length, "-movflags", "+faststart", out]
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
        if proc.returncode != 0:
            raise RuntimeError("Video encoding failed: " + proc.stderr.strip()[-300:])
        with open(out, "rb") as f:
            return io.BytesIO(f.read())


def synthesize(parts, slow=False, tld="co.in"):
    """Render [(lang, text), ...] to one MP3. MP3 frames concatenate cleanly,
    so mixed-language text is rendered part by part and joined."""
    buf = io.BytesIO()
    for lang, text in parts:
        gTTS(text=text, lang=lang, slow=slow, tld=tld if lang == "en" else "com").write_to_fp(buf)
    buf.seek(0)
    return buf


def parse_request():
    data = request.get_json(silent=True) or {}
    text = (data.get("text") or "").strip()
    lang = data.get("lang") or "auto"
    devanagari = data.get("devanagari") or "hi"
    if not text:
        return None, ("Please enter some text.", 400)
    if len(text) > MAX_CHARS:
        return None, (f"Text is too long ({len(text)} characters). The limit is {MAX_CHARS}.", 400)
    if lang != "auto" and lang not in LANGUAGES:
        return None, (f"Unsupported language: {lang}", 400)
    fmt = data.get("format") or "mp3"
    if fmt not in FORMATS:
        return None, (f"Unsupported format: {fmt}. Use mp3 or mp4.", 400)
    image = None
    if fmt == "mp4" and data.get("image"):
        try:
            image = decode_image(data["image"])
        except ValueError as e:
            return None, (str(e), 400)
    parts = segment(text, devanagari) if lang == "auto" else [(lang, text)]
    if not parts:
        return None, ("The text has no words to read.", 400)
    return {
        "parts": parts,
        "format": fmt,
        "image": image,
        "slow": bool(data.get("slow")),
        "tld": data.get("accent") if data.get("accent") in ACCENTS else "co.in",
    }, None


@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


@app.get("/api/languages")
def languages():
    return jsonify({
        "languages": [
            {"code": c, "name": n, "native": nat, "sample": s}
            for c, (n, nat, s) in LANGUAGES.items()
        ],
        "accents": [{"tld": t, "name": n} for t, n in ACCENTS.items()],
        "maxChars": MAX_CHARS,
        "formats": ["mp3", "mp4"] if ffmpeg_exe() else ["mp3"],
    })


@app.post("/api/detect")
def detect_api():
    data = request.get_json(silent=True) or {}
    text = data.get("text") or ""
    dev = data.get("devanagari") or "hi"
    return jsonify({
        "language": detect(text, dev),
        "segments": [{"lang": l, "text": t} for l, t in segment(text, dev)],
    })


@app.post("/api/tts")
def tts():
    req, err = parse_request()
    if err:
        return jsonify({"error": err[0]}), err[1]
    try:
        audio = synthesize(req["parts"], req["slow"], req["tld"])
    except gTTSError as e:
        return jsonify({"error": f"Speech service failed: {e}. Try the Browser voice engine."}), 502
    except Exception as e:  # network errors, etc.
        return jsonify({"error": f"Could not generate speech: {e}"}), 502
    if req["format"] == "mp4":
        try:
            audio = make_mp4(audio.getvalue(), req["image"])
        except (RuntimeError, subprocess.TimeoutExpired) as e:
            return jsonify({"error": str(e)}), 500
    name = "speech-" + "-".join(dict.fromkeys(l for l, _ in req["parts"])) + "." + req["format"]
    return send_file(audio, mimetype=FORMATS[req["format"]], download_name=name)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 5000)),
            debug=os.environ.get("FLASK_DEBUG") == "1")
