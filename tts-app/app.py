"""Bhasha Vani - text to speech for English, Telugu and other Indian languages.

Run:  pip install -r requirements.txt && python app.py
Then open http://localhost:5000
"""
import io
import os

from flask import Flask, jsonify, request, send_file, send_from_directory
from gtts import gTTS
from gtts.tts import gTTSError

from languages import LANGUAGES, detect, segment

MAX_CHARS = 5000
# Google TTS domain per accent; "co.in" gives Indian-accented English.
ACCENTS = {"co.in": "India", "com": "United States", "co.uk": "United Kingdom", "com.au": "Australia"}

app = Flask(__name__, static_folder="static")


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
    parts = segment(text, devanagari) if lang == "auto" else [(lang, text)]
    if not parts:
        return None, ("The text has no words to read.", 400)
    return {
        "parts": parts,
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
    name = "speech-" + "-".join(dict.fromkeys(l for l, _ in req["parts"])) + ".mp3"
    return send_file(audio, mimetype="audio/mpeg", download_name=name)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 5000)),
            debug=os.environ.get("FLASK_DEBUG") == "1")
