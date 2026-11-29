import io
import os
import sys
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import pytest

import app as tts_app
from languages import LANGUAGES, detect, segment


@pytest.fixture
def client():
    tts_app.app.testing = True
    return tts_app.app.test_client()


def test_detect_each_language_sample():
    for code, (_, _, sample) in LANGUAGES.items():
        expected = "hi" if code in ("mr", "ne") else code
        assert detect(sample) == expected, code
    assert detect(LANGUAGES["mr"][2], devanagari="mr") == "mr"


def test_segment_mixed_telugu_english():
    parts = segment("నమస్కారం! Welcome to Hyderabad. ఈ రోజు బాగుంది.")
    assert parts == [("te", "నమస్కారం!"), ("en", "Welcome to Hyderabad."), ("te", "ఈ రోజు బాగుంది.")]


def test_segment_neutral_only():
    assert segment("123 !!") == []
    assert segment("  42 hello") == [("en", "42 hello")]


def test_languages_endpoint(client):
    data = client.get("/api/languages").get_json()
    codes = {l["code"] for l in data["languages"]}
    assert {"en", "te", "hi", "ta", "kn", "ml"} <= codes


def test_index(client):
    r = client.get("/")
    assert r.status_code == 200 and b"Bhasha Vani" in r.data


@pytest.mark.parametrize("body,msg", [
    ({"text": ""}, "enter some text"),
    ({"text": "hi", "lang": "xx"}, "Unsupported"),
    ({"text": "a" * 5001}, "too long"),
    ({"text": "!!!"}, "no words"),
])
def test_tts_validation(client, body, msg):
    r = client.post("/api/tts", json=body)
    assert r.status_code == 400 and msg in r.get_json()["error"]


def test_tts_mixed_calls_gtts_per_segment(client):
    calls = []

    class FakeTTS:
        def __init__(self, text, lang, slow, tld):
            calls.append((lang, text, tld))

        def write_to_fp(self, fp):
            fp.write(b"ID3")

    with mock.patch.object(tts_app, "gTTS", FakeTTS):
        r = client.post("/api/tts", json={"text": "నమస్కారం Hello", "lang": "auto"})
    assert r.status_code == 200 and r.mimetype == "audio/mpeg"
    assert r.data == b"ID3ID3"
    assert calls == [("te", "నమస్కారం", "com"), ("en", "Hello", "co.in")]
    assert "speech-te-en.mp3" in r.headers["Content-Disposition"]


def test_tts_service_error(client):
    with mock.patch.object(tts_app, "gTTS", side_effect=tts_app.gTTSError("boom")):
        r = client.post("/api/tts", json={"text": "hello", "lang": "en"})
    assert r.status_code == 502


# ---------- MP4 ----------
import base64
import subprocess


@pytest.fixture(scope="module")
def real_mp3():
    """One second of tone as MP3, made with the same ffmpeg the app uses."""
    exe = tts_app.ffmpeg_exe()
    if not exe:
        pytest.skip("ffmpeg not available")
    return subprocess.run([exe, "-loglevel", "error", "-f", "lavfi", "-i", "sine=f=440:d=1",
                           "-f", "mp3", "-"], capture_output=True, check=True).stdout


@pytest.fixture(scope="module")
def png_data_url():
    exe = tts_app.ffmpeg_exe()
    png = subprocess.run([exe, "-loglevel", "error", "-f", "lavfi", "-i", "color=c=red:s=640x360",
                          "-frames:v", "1", "-f", "image2pipe", "-c:v", "png", "-"],
                         capture_output=True, check=True).stdout
    return "data:image/png;base64," + base64.b64encode(png).decode()


def probe(data, tmp_path):
    f = tmp_path / "out.mp4"
    f.write_bytes(data)
    return subprocess.run([tts_app.ffmpeg_exe(), "-hide_banner", "-i", str(f)],
                          capture_output=True, text=True).stderr


def fake_gtts(mp3):
    class FakeTTS:
        def __init__(self, **kw):
            pass

        def write_to_fp(self, fp):
            fp.write(mp3)
    return FakeTTS


@pytest.mark.parametrize("with_image", [True, False])
def test_tts_mp4(client, real_mp3, png_data_url, tmp_path, with_image):
    body = {"text": "నమస్కారం Hello", "format": "mp4"}
    if with_image:
        body["image"] = png_data_url
    with mock.patch.object(tts_app, "gTTS", fake_gtts(real_mp3)):
        r = client.post("/api/tts", json=body)
    assert r.status_code == 200, r.get_json()
    assert r.mimetype == "video/mp4"
    assert "speech-te-en.mp4" in r.headers["Content-Disposition"]
    info = probe(r.data, tmp_path)
    assert "Video: h264" in info and "Audio: aac" in info
    assert ("640x360" if with_image else "1280x720") in info


@pytest.fixture(scope="module")
def jpeg_data_url():
    exe = tts_app.ffmpeg_exe()
    jpg = subprocess.run([exe, "-loglevel", "error", "-f", "lavfi", "-i", "color=c=blue:s=1280x720",
                          "-frames:v", "1", "-f", "image2pipe", "-c:v", "mjpeg", "-"],
                         capture_output=True, check=True).stdout
    return "data:image/jpeg;base64," + base64.b64encode(jpg).decode()


@pytest.mark.parametrize("kind", ["jpeg", "png", "none"])
def test_mp4_length_matches_audio(client, real_mp3, png_data_url, jpeg_data_url, tmp_path, kind):
    """Three 1 s segments -> ~3 s video, never the long overshoot of plain -shortest."""
    body = {"text": "తెలుగు English తెలుగు", "format": "mp4"}
    if kind != "none":
        body["image"] = {"jpeg": jpeg_data_url, "png": png_data_url}[kind]
    with mock.patch.object(tts_app, "gTTS", fake_gtts(real_mp3)):
        r = client.post("/api/tts", json=body)
    info = probe(r.data, tmp_path)
    dur = info.split("Duration: ")[1].split(",")[0]
    h, m, sec = dur.split(":")
    assert 2.5 < float(sec) + 60 * int(m) < 3.6, dur
    assert "yuv420p" in info and "yuvj420p" not in info


@pytest.mark.parametrize("body,msg", [
    ({"text": "hi", "format": "wav"}, "Unsupported format"),
    ({"text": "hi", "format": "mp4", "image": "data:image/gif;base64,AAAA"}, "PNG or JPEG"),
    ({"text": "hi", "format": "mp4", "image": "data:image/png;base64,@@@"}, "base64"),
])
def test_format_validation(client, body, msg):
    r = client.post("/api/tts", json=body)
    assert r.status_code == 400 and msg in r.get_json()["error"]


def test_languages_lists_formats(client):
    assert client.get("/api/languages").get_json()["formats"] == ["mp3", "mp4"]
