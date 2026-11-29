"""Supported languages and script-based language detection.

Detection works on Unicode script blocks, so it can split mixed text such as
"నమస్తే, welcome to Hyderabad" into a Telugu part and an English part.
"""

# code -> (English name, native name, sample text)
LANGUAGES = {
    "en": ("English", "English", "Welcome! This application converts text into natural speech."),
    "te": ("Telugu", "తెలుగు", "నమస్కారం! ఈ అప్లికేషన్ మీ వచనాన్ని మాటలుగా మారుస్తుంది."),
    "hi": ("Hindi", "हिन्दी", "नमस्ते! यह एप्लिकेशन आपके टेक्स्ट को आवाज़ में बदलता है।"),
    "ta": ("Tamil", "தமிழ்", "வணக்கம்! இந்த பயன்பாடு உங்கள் உரையை பேச்சாக மாற்றுகிறது."),
    "kn": ("Kannada", "ಕನ್ನಡ", "ನಮಸ್ಕಾರ! ಈ ಅಪ್ಲಿಕೇಶನ್ ನಿಮ್ಮ ಪಠ್ಯವನ್ನು ಧ್ವನಿಯಾಗಿ ಪರಿವರ್ತಿಸುತ್ತದೆ."),
    "ml": ("Malayalam", "മലയാളം", "നമസ്കാരം! ഈ ആപ്ലിക്കേഷൻ നിങ്ങളുടെ വാചകം സംസാരമാക്കി മാറ്റുന്നു."),
    "bn": ("Bengali", "বাংলা", "নমস্কার! এই অ্যাপ্লিকেশনটি আপনার লেখাকে কণ্ঠে রূপান্তর করে।"),
    "mr": ("Marathi", "मराठी", "नमस्कार! हे ॲप्लिकेशन तुमचा मजकूर आवाजात रूपांतरित करते."),
    "gu": ("Gujarati", "ગુજરાતી", "નમસ્તે! આ એપ્લિકેશન તમારા લખાણને અવાજમાં ફેરવે છે."),
    "pa": ("Punjabi", "ਪੰਜਾਬੀ", "ਸਤ ਸ੍ਰੀ ਅਕਾਲ! ਇਹ ਐਪਲੀਕੇਸ਼ਨ ਤੁਹਾਡੇ ਲਿਖਤ ਨੂੰ ਆਵਾਜ਼ ਵਿੱਚ ਬਦਲਦੀ ਹੈ।"),
    "ur": ("Urdu", "اردو", "السلام علیکم! یہ ایپلیکیشن آپ کے متن کو آواز میں بدلتی ہے۔"),
    "ne": ("Nepali", "नेपाली", "नमस्ते! यो एप्लिकेसनले तपाईंको पाठलाई आवाजमा बदल्छ।"),
}

# Unicode block -> default language for that script.
# Devanagari is shared by Hindi, Marathi and Nepali; it maps to Hindi unless
# the user picks Marathi or Nepali as the preferred Devanagari language.
SCRIPT_RANGES = [
    (0x0900, 0x097F, "hi"),  # Devanagari
    (0x0980, 0x09FF, "bn"),  # Bengali
    (0x0A00, 0x0A7F, "pa"),  # Gurmukhi
    (0x0A80, 0x0AFF, "gu"),  # Gujarati
    (0x0B80, 0x0BFF, "ta"),  # Tamil
    (0x0C00, 0x0C7F, "te"),  # Telugu
    (0x0C80, 0x0CFF, "kn"),  # Kannada
    (0x0D00, 0x0D7F, "ml"),  # Malayalam
    (0x0600, 0x06FF, "ur"),  # Arabic script (Urdu)
    (0x0750, 0x077F, "ur"),
    (0xFB50, 0xFDFF, "ur"),
    (0xFE70, 0xFEFF, "ur"),
]

DEVANAGARI_LANGS = {"hi", "mr", "ne"}


def char_lang(ch, devanagari="hi"):
    """Language for one character, or None for neutral characters
    (spaces, digits, punctuation) that belong to whichever run they sit in."""
    cp = ord(ch)
    for lo, hi, lang in SCRIPT_RANGES:
        if lo <= cp <= hi:
            return devanagari if lang == "hi" else lang
    if ch.isalpha():  # Latin and any other letters: read as English
        return "en"
    return None


def segment(text, devanagari="hi"):
    """Split text into [(lang, chunk), ...] runs of the same script.

    Neutral characters join the run they follow; leading neutral characters
    join the first run. Returns [] when the text has no letters.
    """
    if devanagari not in DEVANAGARI_LANGS:
        devanagari = "hi"
    runs = []
    pending = ""  # neutral chars seen before the first letter
    for ch in text:
        lang = char_lang(ch, devanagari)
        if lang is None:
            if runs:
                runs[-1][1] += ch
            else:
                pending += ch
            continue
        if runs and runs[-1][0] == lang:
            runs[-1][1] += ch
        else:
            runs.append([lang, pending + ch])
            pending = ""
    return [(lang, chunk.strip()) for lang, chunk in runs if chunk.strip()]


def detect(text, devanagari="hi"):
    """Dominant language of the text by letter count (default English)."""
    counts = {}
    for ch in text:
        lang = char_lang(ch, devanagari)
        if lang:
            counts[lang] = counts.get(lang, 0) + 1
    return max(counts, key=counts.get) if counts else "en"
