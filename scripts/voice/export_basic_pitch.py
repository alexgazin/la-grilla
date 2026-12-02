#!/usr/bin/env python3
"""Export Spotify's Basic Pitch (Apache-2.0) for the C++ port in AudioDSP/BasicPitch.cpp.

Run OUTSIDE the repository's Python environment, with the reference package (the basic-pitch
wheel, which carries saved_models/icassp_2022/nmp.onnx) and onnx/onnxruntime/numpy installed in a
scratch virtualenv. Nothing here ships in the app; the outputs are checked in.

  weights  Reads nmp.onnx and writes BasicPitchWeights.inc: the CQT kernels (real, imaginary), the
           octave low-pass filter and the per-bin sqrt(length) scale exactly as the reference graph
           holds them (so C++ never re-derives the TensorFlow CQT), the batch-norm after the CQT,
           and the six Conv2D layers (OIHW, batch norms already folded into the biases by the
           ONNX export). The graph's structure is checked first; any surprise aborts.
  goldens  For each clip_*.f32 written by `GRILLA_BASIC_PITCH_DUMP=<dir> basic_pitch_test`
           (22.05 kHz mono float32 plus a .spec), runs the reference inference
           (basic_pitch.inference.run_inference with the ONNX model) and decoding
           (basic_pitch.note_creation.output_to_notes_polyphonic: onset 0.5, frame 0.3, 11 frames,
           melodia trick) and writes Tests/Fixtures/basic_pitch/<name>.lgbp: the posteriorgrams
           quantised to uint8 with cells ≤ 38/255 stored as 38 (run-length coded), and the note
           list (frame indices, MIDI pitch, mean activation).
  layers   Dumps the reference CQT magnitude, the normalised log + batch norm, the harmonic stack
           and the first contour conv (after ReLU) for one window of a clip, for the day-5 gate.

Example (from a scratch directory):
  python3 -m venv env && env/bin/pip install onnx onnxruntime numpy scipy librosa resampy pretty_midi mir_eval
  env/bin/pip download basic-pitch==0.4.0 --no-deps -d wheel && (cd wheel && python3 -m zipfile -e basic_pitch-0.4.0-py2.py3-none-any.whl x)
  env/bin/python -I export_basic_pitch.py weights --model wheel/x/basic_pitch/saved_models/icassp_2022/nmp.onnx \\
      --out <repo>/Packages/MusicDomain/Sources/AudioDSP/BasicPitchWeights.inc
"""
import argparse
import glob
import hashlib
import os
import struct
import sys

import numpy as np


def load_graph(path):
    import onnx
    from onnx import numpy_helper
    model = onnx.load(path)
    inits = {t.name: numpy_helper.to_array(t) for t in model.graph.initializer}
    consumers = {}
    for node in model.graph.node:
        for name in node.input:
            consumers.setdefault(name, []).append(node)
    return model, inits, consumers


def attrs(node):
    import onnx
    return {a.name: onnx.helper.get_attribute_value(a) for a in node.attribute}


def extract(path):
    model, inits, consumers = load_graph(path)
    out = {}
    conv2d = {(8, 8, 3, 39): 'contour', (1, 8, 5, 5): 'contour_reduced', (32, 1, 7, 7): 'note1',
              (1, 32, 7, 3): 'note2', (32, 8, 5, 5): 'onset1', (1, 33, 3, 3): 'onset2'}
    expected_pads = {'contour': [1, 19, 1, 19], 'contour_reduced': [2, 2, 2, 2], 'note1': [3, 2, 3, 2],
                     'note2': [3, 1, 3, 1], 'onset1': [2, 1, 2, 1], 'onset2': [1, 1, 1, 1]}
    expected_strides = {'contour': [1, 1], 'contour_reduced': [1, 1], 'note1': [1, 3], 'note2': [1, 1],
                        'onset1': [1, 3], 'onset2': [1, 1]}
    cqt_kernels = {}
    for node in model.graph.node:
        if node.op_type != 'Conv':
            continue
        w = inits.get(node.input[1])
        if w is None:
            continue
        a = attrs(node)
        if w.shape == (36, 1, 1, 256):
            feeds_neg = any(c.op_type == 'Neg' for c in consumers.get(node.output[0], []))
            role = 'cqt_imag' if feeds_neg else 'cqt_real'
            if role in cqt_kernels and not np.array_equal(cqt_kernels[role], w):
                sys.exit(f'{role}: two different kernels')
            cqt_kernels[role] = w
            bias = inits[node.input[2]]
            if np.any(bias != 0):
                sys.exit('CQT conv has a bias')
        elif w.shape == (1, 1, 1, 256):
            out['lowpass'] = w.reshape(256)
            if a.get('strides') != [1, 2]:
                sys.exit(f'low-pass stride {a.get("strides")}')
        elif tuple(w.shape) in conv2d:
            name = conv2d[tuple(w.shape)]
            if a.get('pads') != expected_pads[name] or a.get('strides') != expected_strides[name]:
                sys.exit(f'{name}: pads {a.get("pads")} strides {a.get("strides")}')
            out[name + '_w'] = w
            out[name + '_b'] = inits[node.input[2]]
    out.update(cqt_kernels)
    for node in model.graph.node:
        if node.op_type == 'Mul':
            for name in node.input:
                v = inits.get(name)
                if v is not None and v.shape == (309, 1, 1):
                    out['cqt_scale'] = v.reshape(309)
                if v is not None and v.shape == (1,) and 'batch_normalization/' in node.output[0]:
                    out['bn_scale'] = float(v[0])
        if node.op_type == 'Add':
            for name in node.input:
                v = inits.get(name)
                if v is not None and v.shape == (1,) and 'batch_normalization/' in node.output[0]:
                    out['bn_shift'] = float(v[0])
    need = ['cqt_real', 'cqt_imag', 'lowpass', 'cqt_scale', 'bn_scale', 'bn_shift'] + [n + s for n in conv2d.values() for s in ('_w', '_b')]
    missing = [n for n in need if n not in out]
    if missing:
        sys.exit(f'missing in graph: {missing}')
    return out


def c_array(name, values):
    flat = np.asarray(values, dtype=np.float32).reshape(-1)
    items = []
    for v in flat:
        if v == 0:
            items.append('0.f')
        else:
            s = np.format_float_scientific(v, unique=True, trim='-')
            items.append(s + 'f')
    lines = []
    for i in range(0, len(items), 8):
        lines.append('    ' + ', '.join(items[i:i + 8]) + ',')
    return f'alignas(16) static const float {name}[{len(items)}] = {{\n' + '\n'.join(lines) + '\n};\n'


def cmd_weights(args):
    w = extract(args.model)
    digest = hashlib.sha256(open(args.model, 'rb').read()).hexdigest()
    parts = [
        '// Generated by scripts/voice/export_basic_pitch.py — do not edit.\n',
        '// Basic Pitch 0.4.0 (https://github.com/spotify/basic-pitch), Copyright 2022 Spotify AB,\n',
        '// Apache License 2.0; see the NOTICE in BasicPitch.cpp.\n',
        f'// Source: saved_models/icassp_2022/nmp.onnx, sha256 {digest}.\n',
        '// Layouts: CQT kernels [filter][tap]; Conv2D weights ONNX OIHW [out][in][time][freq] with the\n',
        '// batch norms folded into the biases by the ONNX export.\n',
        '#pragma once\n#define LG_BASIC_PITCH_WEIGHTS 1\nnamespace lgvoice {\nnamespace bpw {\n',
        f'constexpr float kBnScale = {np.format_float_scientific(np.float32(w["bn_scale"]), unique=True)}f;\n',
        f'constexpr float kBnShift = {np.format_float_scientific(np.float32(w["bn_shift"]), unique=True)}f;\n',
        c_array('kCqtReal', w['cqt_real'].reshape(36, 256)),
        c_array('kCqtImag', w['cqt_imag'].reshape(36, 256)),
        c_array('kLowpass', w['lowpass']),
        c_array('kCqtScale', w['cqt_scale']),
    ]
    for name in ('contour', 'contour_reduced', 'note1', 'note2', 'onset1', 'onset2'):
        camel = ''.join(p.capitalize() for p in name.split('_'))
        parts.append(c_array(f'k{camel}W', w[name + '_w']))
        parts.append(c_array(f'k{camel}B', w[name + '_b']))
    parts.append('}  // namespace bpw\n}  // namespace lgvoice\n')
    with open(args.out, 'w') as f:
        f.write(''.join(parts))
    print(f'wrote {args.out} ({os.path.getsize(args.out)} bytes) from {args.model} sha256 {digest}')


FLOOR = 38


def rle(data):
    out = bytearray()
    i = 0
    while i < len(data):
        if data[i] == 0:
            run = 1
            while i + run < len(data) and data[i + run] == 0 and run < 255:
                run += 1
            out += bytes([0, run])
            i += run
        else:
            out.append(data[i])
            i += 1
    return bytes(out)


def reference_session(model_path):
    import onnxruntime as ort
    return ort.InferenceSession(model_path, providers=['CPUExecutionProvider'])


def cmd_goldens(args):
    sys.path.insert(0, args.package)
    from basic_pitch import inference, note_creation
    from basic_pitch.constants import AUDIO_SAMPLE_RATE, FFT_HOP
    import soundfile
    model = inference.Model(args.model)
    os.makedirs(args.out, exist_ok=True)
    for clip in sorted(glob.glob(os.path.join(args.clips, 'clip_*.f32'))):
        name = os.path.basename(clip)[5:-4]
        kind, seed, seconds, voice = open(clip[:-4] + '.spec').read().split()
        audio = np.fromfile(clip, dtype=np.float32)
        wav = clip[:-4] + '.wav'
        soundfile.write(wav, audio, AUDIO_SAMPLE_RATE, subtype='FLOAT')
        output = inference.run_inference(wav, model)
        onset, note, contour = output['onset'], output['note'], output['contour']
        frames = onset.shape[0]
        min_len = int(np.round(127.70 / 1000 * (AUDIO_SAMPLE_RATE / FFT_HOP)))
        events = note_creation.output_to_notes_polyphonic(note.copy(), onset.copy(), onset_thresh=0.5, frame_thresh=0.3,
                                                         min_note_len=min_len, infer_onsets=True, max_freq=None,
                                                         min_freq=None, melodia_trick=True)
        events = sorted(events, key=lambda e: (e[0], e[2]))
        grams = np.concatenate([onset, note, contour], axis=1)
        q = np.clip(np.round(grams * 255.0), 0, 255).astype(np.int32)
        # Cells at or under FLOOR/255 (≈ 0.15, far below the 0.3 frame and 0.5 onset thresholds)
        # are stored as the floor, so the sigmoid baseline (≈ 0.1) codes as runs.
        packed = rle((np.maximum(q, FLOOR) - FLOOR).astype(np.uint8).tobytes())
        header = struct.pack('<4sIiIfiII', b'LGBP', 2, int(kind), int(seed), float(seconds), int(voice), frames, len(packed)) + struct.pack('<I', FLOOR)
        body = struct.pack('<I', len(events)) + b''.join(struct.pack('<iiif', int(e[0]), int(e[1]), int(e[2]), float(e[3])) for e in events)
        path = os.path.join(args.out, name + '.lgbp')
        with open(path, 'wb') as f:
            f.write(header + packed + body)
        print(f'{path}: {frames} frames, {len(events)} notes, {os.path.getsize(path)} bytes')


def cmd_layers(args):
    import onnx
    model = onnx.load(args.model)
    wanted = {}
    for node in model.graph.node:
        o = node.output[0]
        if node.op_type == 'Sqrt' and 'cq_t2010v2' in o:
            wanted['cqt'] = o
        if node.op_type == 'Add' and 'batch_normalization/' in o:
            wanted['bn'] = o
        if node.op_type == 'Concat' and 'harmonic-stacking' in o:
            wanted['stack'] = o
        if node.op_type == 'Relu' and node.input[0].startswith('model_1/re_lu_1/'):
            wanted['conv1'] = o
    for key, name in wanted.items():
        model.graph.output.append(onnx.helper.make_tensor_value_info(name, onnx.TensorProto.FLOAT, None))
    path = os.path.join(args.out, 'layers.onnx')
    onnx.save(model, path)
    session = reference_session(path)
    audio = np.fromfile(args.clip, dtype=np.float32)
    window = np.zeros(43844, dtype=np.float32)
    window[:min(43844, audio.size)] = audio[:43844]
    results = session.run(list(wanted.values()), {session.get_inputs()[0].name: window.reshape(1, 43844, 1)})
    for key, value in zip(wanted.keys(), results):
        np.asarray(value, dtype=np.float32).tofile(os.path.join(args.out, f'ref_{key}.f32'))
        print(key, value.shape)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('weights')
    p.add_argument('--model', required=True)
    p.add_argument('--out', required=True)
    p = sub.add_parser('goldens')
    p.add_argument('--model', required=True)
    p.add_argument('--package', required=True, help='directory that contains the basic_pitch package')
    p.add_argument('--clips', required=True)
    p.add_argument('--out', required=True)
    p = sub.add_parser('layers')
    p.add_argument('--model', required=True)
    p.add_argument('--clip', required=True)
    p.add_argument('--out', required=True)
    args = parser.parse_args()
    {'weights': cmd_weights, 'goldens': cmd_goldens, 'layers': cmd_layers}[args.command](args)


if __name__ == '__main__':
    main()
