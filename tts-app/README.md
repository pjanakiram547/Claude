# Bhasha Vani (భాషా వాణి): Text to Speech for Indian Languages

A web app that reads text aloud in **English, Telugu and 10 other Indian languages**, and lets you download the speech as MP3.

![screenshot](screenshot.png)

## Languages

English (Indian accent by default), Telugu, Hindi, Tamil, Kannada, Malayalam, Bengali, Marathi, Gujarati, Punjabi, Urdu, Nepali.

## Features

- **Auto-detect, including mixed text.** Text such as `నమస్కారం! Welcome to Hyderabad.` is split by script. Each part is read in its own language and the parts are joined into one MP3.
- **Two engines**
  - *Online voice*: uses Google Translate's TTS through [gTTS](https://github.com/pndurette/gTTS). You get an MP3 to play or download. Needs internet on the server.
  - *Browser voice*: uses the Web Speech API with the device's installed voices. Works offline, with adjustable voice, speed and pitch. It only covers languages your device has voices for. Android/Chrome usually has many Indian voices; desktop often has only English and Hindi.
- Options for English accent (India, US, UK, Australia) and slow speech. You can also choose whether Devanagari text is read as Hindi, Marathi or Nepali.
- Up to 5,000 characters. Ctrl/Cmd+Enter speaks.

## Run

```bash
cd tts-app
python -m venv .venv && source .venv/bin/activate   # Windows: .venv\Scripts\activate
pip install -r requirements.txt
python app.py
```

Open http://localhost:5000. Set `PORT` to use a different port.

## API

| Method | Path | Body | Returns |
|---|---|---|---|
| GET | `/api/languages` | | languages, accents, max length |
| POST | `/api/detect` | `{"text": "...", "devanagari": "hi"}` | dominant language and per-script segments |
| POST | `/api/tts` | `{"text": "...", "lang": "auto"\|"te"\|..., "slow": false, "accent": "co.in", "devanagari": "hi"}` | `audio/mpeg` |

```bash
curl -X POST localhost:5000/api/tts -H 'Content-Type: application/json' \
  -d '{"text":"నమస్కారం! Welcome.","lang":"auto"}' -o speech.mp3
```

## Tests

```bash
pip install pytest && python -m pytest tests
```

## Notes

- gTTS uses an unofficial Google endpoint. It is fine for personal and light use, but it can be rate-limited. For production, swap `synthesize()` in `app.py` for an official service such as Google Cloud TTS, Azure Speech or AWS Polly (all have Indian-language voices), or for an offline model such as AI4Bharat Indic-TTS.
- Hindi, Marathi and Nepali share the Devanagari script, so auto-detect can't tell them apart. Pick the language explicitly, or use the "Devanagari text is" option.
