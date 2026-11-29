# Bhasha Vani (భాషా వాణి): Text to Speech for Indian Languages

A web app that reads text aloud in **English, Telugu and 10 other Indian languages**, and lets you download the speech as **MP3 audio** or **MP4 video**.

![screenshot](screenshot.png)

## Languages

English (Indian accent by default), Telugu, Hindi, Tamil, Kannada, Malayalam, Bengali, Marathi, Gujarati, Punjabi, Urdu, Nepali.

## Features

- **Auto-detect, including mixed text.** Text such as `నమస్కారం! Welcome to Hyderabad.` is split by script. Each part is read in its own language and the parts are joined into one MP3.
- **MP3 or MP4 download.** MP4 is a 1280×720 video: a slide showing your text, with the speech as the soundtrack. It's ready to share on WhatsApp, YouTube or Instagram. The browser draws the slide, because it shapes Telugu and the other Indic scripts correctly with Noto fonts. The server then combines the slide and the audio into H.264/AAC with ffmpeg. The video is cut to the exact length of the audio.
- **Two engines**
  - *Online voice*: uses Google Translate's TTS through [gTTS](https://github.com/pndurette/gTTS). You get an MP3 or MP4 to play or download. Needs internet on the server.
  - *Browser voice*: uses the Web Speech API with the device's installed voices. Works offline, with adjustable voice, speed and pitch, but it plays only and can't produce a file. It only covers languages your device has voices for. Android/Chrome usually has many Indian voices; desktop often has only English and Hindi.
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

MP4 needs ffmpeg. The `imageio-ffmpeg` package in `requirements.txt` ships its own copy, so you don't have to install anything else. If it's missing, the app falls back to an `ffmpeg` on your PATH. With neither, the app offers MP3 only.

## API

| Method | Path | Body | Returns |
|---|---|---|---|
| GET | `/api/languages` | | languages, accents, max length, available formats |
| POST | `/api/detect` | `{"text": "...", "devanagari": "hi"}` | dominant language and per-script segments |
| POST | `/api/tts` | `{"text": "...", "lang": "auto"\|"te"\|..., "format": "mp3"\|"mp4", "image": "data:image/jpeg;base64,...", "slow": false, "accent": "co.in", "devanagari": "hi"}` | `audio/mpeg` or `video/mp4` |

```bash
curl -X POST localhost:5000/api/tts -H 'Content-Type: application/json' \
  -d '{"text":"నమస్కారం! Welcome.","lang":"auto"}' -o speech.mp3

# MP4 (without "image" the video uses a plain dark background)
curl -X POST localhost:5000/api/tts -H 'Content-Type: application/json' \
  -d '{"text":"నమస్కారం! Welcome.","format":"mp4"}' -o speech.mp4
```

`image` is optional and applies to MP4 only. It must be a PNG or JPEG data URL, up to 5 MB.

## Tests

```bash
pip install pytest && python -m pytest tests
```

## Notes

- gTTS uses an unofficial Google endpoint. It is fine for personal and light use, but it can be rate-limited. For production, swap `synthesize()` in `app.py` for an official service such as Google Cloud TTS, Azure Speech or AWS Polly (all have Indian-language voices), or for an offline model such as AI4Bharat Indic-TTS.
- Hindi, Marathi and Nepali share the Devanagari script, so auto-detect can't tell them apart. Pick the language explicitly, or use the "Devanagari text is" option.
