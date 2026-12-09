# Build 59 · Basic Pitch go/no-go (architect §B4, "day 5")

**Decision: GO.** The C++ port matches the reference package at the CQT and the first conv layer,
and end to end (posteriorgrams and note lists). It ships in `AudioDSP` as `BasicPitch.cpp` with
`BasicPitchWeights.inc`, and `LG_VOICE_CHORDS` uses it for the polyphonic note draft. The non-NN
path ships as well: chroma chords in every chords take, and a Klapuri note draft
(`LG_VOICE_CHORDS_LITE`, or any build without the weights).

Group E, 2 December 2026. No Python, TensorFlow or CoreML ships; the app runs plain C++.

## Reference

- **Package.** `basic-pitch` 0.4.0 wheel from PyPI (Apache-2.0, Spotify AB), unpacked outside the
  repository. Model `saved_models/icassp_2022/nmp.onnx`, sha256
  `2c3c1d144bfa61ad236e92e169c13535c880469a12a047d4e73451f2c059a0ec`.
- **Runtime.** A scratch virtualenv with onnx 1.23, onnxruntime 1.32 and numpy 2.5. The package's
  own `inference.run_inference` (2 s windows, 30 frames of overlap) and
  `note_creation.output_to_notes_polyphonic` (onset 0.5, frame 0.3, 11 frames, inferred onsets,
  melodia trick) ran with librosa, resampy, pretty_midi and mir_eval installed.
- **Why ONNX, not the TF SavedModel.** The package pins TensorFlow < 2.15.1, which has no build for
  this machine's Python 3.13. The ONNX file is the package's own export of the same weights and is
  one of its supported inference back ends.
- **Script.** `scripts/voice/export_basic_pitch.py`:
  - `weights` checks the graph and writes the `.inc`: the CQT kernels, the low-pass filter, the
    sqrt(length) scale, the post-CQT batch norm and six Conv2D layers;
  - `goldens` writes `Tests/Fixtures/basic_pitch/*.lgbp`;
  - `layers` dumps intermediate tensors for the gate check.

## Gate check: CQT + first conv layer

One 43,844-sample window of a synthetic piano clip, compared with the reference graph's own
intermediate tensors. Run `GRILLA_BASIC_PITCH_LAYERS=<dir>` with `basic_pitch_test`.

| Tensor | Median abs. diff | p99 | Max | Max abs. value |
|---|---|---|---|---|
| CQT → normalised log → BN → harmonic stack (172 × 264 × 8) | 1.8e-7 | 3.1e-4 | 2.1e-3 | 1.6 |
| First contour conv 3 × 39, after ReLU (172 × 264 × 8) | 2.4e-7 | 3.2e-4 | 2.4e-3 | 5.9 |

The larger differences sit only in cells more than 60 dB under the window peak. There the
per-window normalised log magnifies float rounding in both implementations. Cells above that
level agree within 1e-5.

## End-to-end parity (`basic_pitch_test`, in CI)

Six 4 s clips (344 frames × 440 cells each), regenerated from `VoiceCorpus` at 22.05 kHz.

| Clip | Cells within 2/255 | Worst | Notes identical |
|---|---|---|---|
| piano chords | 100 % | 1/255 | 11/11 |
| strummed guitar | 100 % | 1/255 | 16/16 |
| piano, 20 dB SNR + room | 100 % | 1/255 | 9/9 |
| sung melody | 99.993 % | 53/255 | 3/3 |
| hum | 99.993 % | 53/255 | 6/6 |
| whistle | 100 % | 0/255 | 4/4 |

The architect's criterion is ≥ 99.9 % of cells within 2/255 and identical note lists. Both hold.

**Sung and hum.** Their 11 differing cells are identical in both clips. They all sit in the last
window, which is exact digital silence. There, onnxruntime's own output is not constant in time:
its vectorised `Log` returns values one ulp apart for identical inputs, and the per-window min/max
normalisation stretches that into 0 vs 1 (seen in its batch-norm output). TensorFlow semantics,
and the port, give a constant there. The cells peak at 0.32, under the 0.5 onset threshold, so no
note changes.

**Fixture encoding.** Cells are stored as uint8. A cell at or under 38/255 (≈ 0.15) is stored as
"≤ 38/255"; the sigmoid baseline is ≈ 0.1, and the decision thresholds are 0.3 and 0.5. The test
accepts a port value up to 40/255 for those cells. The six fixtures total 59 KB.

## Accuracy and cost

- **Onset + pitch F1 on our renders** (piano and guitar, 48 kHz in, resampled to 22.05 kHz):
  0.88 in `basic_pitch_test` (4 × 12 s) and 0.86 in `voice_accuracy_test`. The architect's
  threshold is ≥ 0.80.
- **Against the Klapuri fallback, on the same eight 12 s clips:**

  | Condition | Basic Pitch F1 | Klapuri F1 |
  |---|---|---|
  | clean | 0.88 | 0.87 |
  | 20 dB SNR + room | 0.91 | 0.61 |

  Klapuri is only competitive on clean synthetic tones; Basic Pitch is far more robust in noise.
- **CPU.** ≈ 525 M multiply-adds per 1.64 s window, about 5 % of real time on this Linux box at
  `-O2` (the conv layers vectorise over output channels). It runs inside `lg_voice_push` while
  recording, so a take is ready about 0.1 s after Stop. iPhone timing is a device check.
- **Memory.** 27 MB for a 120 s chords take. Melody and beatbox use 3.4 MB.

## Deviations from the plan

1. Six fixture clips instead of ten: they are synthetic and regenerated from the corpus, which
   keeps the repository small.
2. The reference ran through ONNX rather than the TF SavedModel (see Reference).
3. Low cells are stored with the 38/255 floor (see Fixture encoding).
4. Basic Pitch pitch bends (contour → bends) are not ported. Melody expression comes from the pYIN
   track, which is accurate to under 1 cent.

## Licence

- `BasicPitch.cpp` carries the Apache-2.0 NOTICE.
- `scripts/voice/BASIC_PITCH_NOTICE.txt` holds the NOTICE, the Apache 2.0 text and the MIT text of
  nnAudio, whose CQT layer Basic Pitch ported.
- **The app's Acknowledgements must show that file** (owner of the screen: group D or the lead).
- madmom, aubio and PESTO are not used.

## Reproduce

```sh
python3 -m venv env && env/bin/pip install onnx onnxruntime numpy scipy librosa resampy pretty_midi mir_eval
env/bin/pip download basic-pitch==0.4.0 --no-deps -d wheel
(cd wheel && python3 -m zipfile -e basic_pitch-0.4.0-py2.py3-none-any.whl x)
M=wheel/x/basic_pitch/saved_models/icassp_2022/nmp.onnx
env/bin/python -I scripts/voice/export_basic_pitch.py weights --model $M --out Packages/MusicDomain/Sources/AudioDSP/BasicPitchWeights.inc
GRILLA_BASIC_PITCH_DUMP=clips <basic_pitch_test binary>
env/bin/python -I scripts/voice/export_basic_pitch.py goldens --model $M --package wheel/x --clips clips --out Tests/Fixtures/basic_pitch
env/bin/python -I scripts/voice/export_basic_pitch.py layers --model $M --clip clips/clip_poly_piano.f32 --out layers
GRILLA_BASIC_PITCH_LAYERS=layers <basic_pitch_test binary>
```
