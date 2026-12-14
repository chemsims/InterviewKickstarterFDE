# Re-recording the dino voice

Every spoken line is a pre-recorded clip in `voices/c/` (voice "am_puck" from the
open-source Kokoro TTS model, Apache-2.0). `index.html` embeds the text-to-clip map.
A line with no clip falls back to the device's own voice, so new lines still work.

To add or change lines:
1. `harvest_lines.js` lists every line the question generators can produce
   (it loads a copy of the page with `window.__GEN=GEN;` inserted before `var mixOrder=[];`).
2. `pip install kokoro-onnx soundfile` and download `kokoro-v1.0.int8.onnx` and `voices-v1.0.bin`
   from the kokoro-onnx GitHub release `model-files-v1.0`.
3. `python record_voice.py <model dir> ../voices/c harvest.json`, then paste the new
   `manifest.json` into `CLIPS` in `index.html`.
