# RA-094: EWM USDA Stamp and Bilingual Label Printing

Deliverables built from the functional specification **RA-094 – USDA Bilingual Label FS v1.0**.

| Folder | Content |
|--------|---------|
| [`fiori-app/`](fiori-app/) | SAPUI5 Fiori app (runs locally against a mock backend: `npm install && npm start`) |
| [`abap/`](abap/) | RAP / OData V4 backend: tables, CDS, behavior, classes, plus object list, authorization and setup |
| [`docs/RA-094_Technical_Spec.md`](docs/RA-094_Technical_Spec.md) (also `.docx`) | Technical specification |
| [`docs/RA-094_FS_Review.md`](docs/RA-094_FS_Review.md) (also `.docx`) | FS review: conflicts, gaps and the decisions needed |

**Status**
- The Fiori app is tested locally: unit tests pass, and end-to-end flows were run in headless Chromium against the mock.
- The ABAP sources have **not** been compiled; no SAP system was available. Release-specific API calls are marked `VERIFY` (see `abap/README.md`).
- Several FS decisions are still open; see the FS review.

## Other projects

| Folder | Content |
|--------|---------|
| [`tts-app/`](tts-app/) | Bhasha Vani: text-to-speech web app for English, Telugu and other Indian languages |
