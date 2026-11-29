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
