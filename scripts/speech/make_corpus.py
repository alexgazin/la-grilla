#!/usr/bin/env python3
"""60 · Voice 2.0 (group G): the synthetic RU/EN speech corpus for the speech gate (BUILD60 §3, decision D15).

Generated outside the app with Piper (MIT code, piper-tts on PyPI) and permissively licensed Piper voices, then
mixed with a procedural music bed (CC0, made here). Only the voices listed in VOICES are used; their licences go
into the corpus manifest. The corpus is never committed: it lives in ~/.cache/la-grilla/speech/corpus.

Usage (Python from the speech venv, isolated):
  python -I scripts/speech/make_corpus.py --voices ~/.cache/la-grilla/speech/tts/voices --out ~/.cache/la-grilla/speech/corpus

Writes wav/*.wav (16 kHz mono 16-bit), manifest.tsv (id, lang, kind, condition, path, prompt, reference) and
corpus.json (voices, licences, tools, counts).
"""
import argparse
import hashlib
import json
import math
import pathlib
import random
import wave

import numpy as np

HERE = pathlib.Path(__file__).resolve().parent
PROMPTS = json.loads((HERE / 'prompts.json').read_text(encoding='utf-8'))

# Voice, speaker ids (multi-speaker models), language, licence (from the voice's MODEL_CARD).
VOICES = [
    ('ru_RU-denis-medium', [None], 'ru', 'CC0 (OHF-Voice voice-datasets)'),
    ('ru_RU-dmitri-medium', [None], 'ru', 'CC0 (OHF-Voice voice-datasets)'),
    ('en_US-joe-medium', [None], 'en', 'CC0 (OHF-Voice voice-datasets)'),
    ('en_GB-northern_english_male-medium', [None], 'en', 'CC-BY-SA 4.0 (OpenSLR 83)'),
    # CMU ARCTIC: the seven original speakers only (CMU licence, any use).
    ('en_US-arctic-medium', ['awb', 'rms', 'slt', 'ksp', 'clb', 'bdl', 'jmk'], 'en', 'CMU ARCTIC licence (original seven speakers)'),
]

# Hands-free commands (design §21.2.1) and palette actions ("Say an action"), as people say them.
COMMANDS = {
    'ru': [
        'стоп', 'стой', 'играй', 'ещё раз', 'сначала', 'запиши', 'отмени', 'верни', 'хватит слушать',
        'темп девяносто', 'темп сто двадцать', 'темп восемьдесят пять', 'темп сто сорок', 'темп семьдесят два',
        'громче барабаны', 'тише барабаны', 'громче бас', 'тише бас', 'громче голос', 'тише мелодия', 'громче аккорды',
        'добавь припев', 'открой микшер', 'в ля минор', 'транспонируй на два', 'покажи историю', 'включи цикл',
        'открой ноты', 'экспорт', 'настройки',
    ],
    'en': [
        'stop', 'play', 'again', 'from the top', 'record', 'undo', 'redo', 'stop listening',
        'tempo ninety', 'tempo one hundred twenty', 'tempo eighty five', 'tempo one forty', 'tempo seventy two',
        'louder drums', 'softer drums', 'louder bass', 'softer bass', 'louder vocals', 'softer melody', 'louder chords',
        'add chorus', 'open the mixer', 'key A minor', 'transpose up two', 'show history', 'loop on',
        'open notes', 'export', 'settings', 'start recording',
    ],
}

# Dictation for the Assistant: requests a musician says, with music words.
DICTATION = {
    'ru': [
        'сделай припев плотнее и добавь струнные',
        'поменяй аккорды во втором куплете на более грустные',
        'пусть барабаны играют тише в начале песни',
        'добавь вступление на четыре такта',
        'сделай бас поживее в припеве',
        'хочу медленную песню в ля миноре про осень',
        'убери гитару из бриджа',
        'сделай концовку длиннее и спокойнее',
        'добавь пианино под голос в куплете',
        'пусть мелодия поднимается к концу припева',
        'сделай ритм как в старом диско',
        'замени последний аккорд на мажорный',
        'добавь хлопки во втором припеве',
        'сыграй куплет без барабанов',
        'сделай песню на полтона выше',
        'добавь паузу перед последним припевом',
        'хочу больше эха на голосе',
        'сделай звук теплее и мягче',
        'пусть бас повторяет бочку',
        'добавь короткий брейк перед припевом',
        'сделай мелодию проще чтобы её было легко петь',
        'запиши мне ровный бит для репа',
        'поставь в припеве аккорды фа соль ля минор',
        'сделай второй куплет короче на два такта',
        'добавь струнные в конце песни',
        'пусть клавиши играют аккорды восьмыми',
        'сделай громче голос и тише гитару',
        'начни песню с одного пианино',
        'хочу весёлую песню для друзей на день рождения',
        'сделай бридж тише а последний припев мощнее',
    ],
    'en': [
        'make the chorus fuller and add strings',
        'change the chords in the second verse to something sadder',
        'let the drums play quieter at the start of the song',
        'add a four bar intro',
        'make the bass busier in the chorus',
        'I want a slow song in A minor about autumn',
        'take the guitar out of the bridge',
        'make the ending longer and calmer',
        'add piano under the vocal in the verse',
        'let the melody rise toward the end of the chorus',
        'give it an old disco groove',
        'change the last chord to major',
        'add claps in the second chorus',
        'play the verse without drums',
        'move the whole song up a half step',
        'add a pause before the last chorus',
        'I want more echo on the vocal',
        'make the sound warmer and softer',
        'let the bass follow the kick drum',
        'add a short break before the chorus',
        'make the melody simpler so it is easy to sing',
        'give me a steady beat for rap',
        'put F G and A minor in the chorus',
        'make the second verse two bars shorter',
        'add strings at the end of the song',
        'let the keys play eighth note chords',
        'turn the vocal up and the guitar down',
        'start the song with just the piano',
        'I want a happy birthday song for my friends',
        'make the bridge quieter and the last chorus bigger',
    ],
}

RATE = 16000


def resample(x, rate):
    """Windowed-sinc resampling to 16 kHz (numpy only)."""
    if rate == RATE:
        return x.astype(np.float32)
    n_out = int(len(x) * RATE / rate)
    t = np.arange(n_out) * (rate / RATE)
    cutoff = 0.92 * min(1.0, RATE / rate)
    half = 32
    out = np.zeros(n_out, dtype=np.float64)
    base = np.floor(t).astype(np.int64)
    beta = 8.0
    for k in range(-half + 1, half + 1):
        idx = base + k
        valid = (idx >= 0) & (idx < len(x))
        d = t - idx
        r = np.clip(d / half, -1.0, 1.0)
        w = cutoff * np.sinc(cutoff * d) * np.i0(beta * np.sqrt(1.0 - r * r)) / np.i0(beta)
        out[valid] += x[idx[valid]] * w[valid]
    return out.astype(np.float32)


def music_bed(seconds, seed):
    """A procedural band (chords, bass, drums) at a random tempo and key: CC0, made here."""
    rng = np.random.default_rng(seed)
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    bpm = rng.uniform(85, 135)
    beat = 60.0 / bpm
    root = 48 + int(rng.integers(0, 12))
    progression = [[0, 4, 7], [9, 12, 16], [5, 9, 12], [7, 11, 14]]
    out = np.zeros(n)
    bar = 4 * beat
    for i in range(int(seconds / bar) + 1):
        chord = progression[i % 4]
        start = int(i * bar * RATE)
        end = min(n, int((i + 1) * bar * RATE))
        if start >= n:
            break
        seg = t[start:end] - t[start]
        env = np.minimum(1.0, seg / 0.02) * np.exp(-seg * 0.6)
        for note in chord:
            f = 440.0 * 2 ** ((root + 12 + note - 69) / 12)
            for h in range(1, 6):
                out[start:end] += 0.05 / h * np.sin(2 * math.pi * f * h * seg + h) * env
        fb = 440.0 * 2 ** ((root - 12 + chord[0] - 69) / 12)
        for b in range(4):
            bs = start + int(b * beat * RATE)
            be = min(end, bs + int(beat * RATE))
            if bs >= end:
                break
            s = t[bs:be] - t[bs]
            out[bs:be] += 0.18 * np.sin(2 * math.pi * fb * s) * np.exp(-s * 3)
    # Drums: kick on 1 and 3, snare on 2 and 4, eighth hats.
    for k in range(int(seconds / beat * 2) + 1):
        pos = int(k * beat / 2 * RATE)
        if pos >= n:
            break
        length = min(n - pos, int(0.25 * RATE))
        s = np.arange(length) / RATE
        if k % 4 == 0:
            out[pos:pos + length] += 0.5 * np.sin(2 * math.pi * (50 + 80 * np.exp(-s * 30)) * s) * np.exp(-s * 12)
        if k % 4 == 2:
            out[pos:pos + length] += 0.25 * rng.standard_normal(length) * np.exp(-s * 18)
        out[pos:pos + length] += 0.05 * rng.standard_normal(length) * np.exp(-s * 60)
    return out.astype(np.float32)


def rms(x):
    return float(np.sqrt(np.mean(np.square(x.astype(np.float64))) + 1e-12))


def write_wav(path, x):
    pcm = np.clip(np.round(x * 32767), -32768, 32767).astype('<i2')
    with wave.open(str(path), 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--voices', type=pathlib.Path, required=True)
    parser.add_argument('--out', type=pathlib.Path, required=True)
    parser.add_argument('--music-snr', type=float, nargs='*', default=[5.0, 0.0])
    args = parser.parse_args()
    from piper import PiperVoice, SynthesisConfig  # noqa: imported from the isolated venv

    wav_dir = args.out / 'wav'
    wav_dir.mkdir(parents=True, exist_ok=True)
    rng = random.Random(60)
    rows, voices_used = [], []
    for name, speakers, lang, licence in VOICES:
        model = args.voices / f'{name}.onnx'
        if not model.exists():
            raise SystemExit(f'missing voice {model}')
        voice = PiperVoice.load(str(model))
        speaker_map = voice.config.speaker_id_map or {}
        voices_used.append({'voice': name, 'speakers': [s for s in speakers if s], 'language': lang, 'licence': licence,
                            'sha256': hashlib.sha256(model.read_bytes()).hexdigest()})
        items = [('command', text) for text in COMMANDS[lang]] + [('dictation', text) for text in DICTATION[lang]]
        for speaker in speakers:
            # Russian has two voices: each says every item at two speeds; English has nine speakers, one each.
            speeds = [0.95, 1.12] if lang == 'ru' else [rng.choice([0.9, 1.0, 1.1])]
            for kind, text in items:
                for speed in speeds:
                    config = SynthesisConfig(speaker_id=speaker_map.get(speaker) if speaker else None, length_scale=speed,
                                             noise_scale=0.667, noise_w_scale=0.8)
                    chunks = list(voice.synthesize(text, syn_config=config))
                    audio = np.concatenate([c.audio_float_array for c in chunks])
                    audio = resample(audio, chunks[0].sample_rate)
                    level = 10 ** (rng.uniform(-26, -18) / 20)
                    audio = audio / max(rms(audio), 1e-6) * level
                    pad_before, pad_after = int(rng.uniform(0.35, 0.6) * RATE), int(rng.uniform(0.5, 0.8) * RATE)
                    clean = np.concatenate([np.zeros(pad_before), audio, np.zeros(pad_after)]).astype(np.float32)
                    clean += (10 ** (-62 / 20)) * np.random.default_rng(len(rows)).standard_normal(len(clean)).astype(np.float32)
                    stem = hashlib.sha1(f'{name}/{speaker}/{text}/{speed}'.encode()).hexdigest()[:12]
                    prompt = PROMPTS['commands' if kind == 'command' else 'dictation'][lang]
                    path = wav_dir / f'{lang}-{kind}-{stem}-clean.wav'
                    write_wav(path, clean)
                    rows.append((f'{stem}-clean', lang, kind, 'clean', path.name, prompt, text))
                    if kind == 'command':
                        for snr in args.music_snr:
                            bed = music_bed(len(clean) / RATE + 0.1, seed=len(rows))[:len(clean)]
                            bed = bed / max(rms(bed), 1e-6) * level * 10 ** (-snr / 20)
                            mixed = clean + bed
                            peak = float(np.max(np.abs(mixed)))
                            if peak > 0.98:
                                mixed = mixed * (0.98 / peak)
                            tag = f'music{int(snr):+d}'
                            path = wav_dir / f'{lang}-{kind}-{stem}-{tag}.wav'
                            write_wav(path, mixed)
                            rows.append((f'{stem}-{tag}', lang, kind, tag, path.name, prompt, text))
    with open(args.out / 'manifest.tsv', 'w', encoding='utf-8') as out:
        for row in rows:
            out.write('\t'.join(row) + '\n')
    counts = {}
    for row in rows:
        key = f'{row[1]}/{row[2]}/{row[3]}'
        counts[key] = counts.get(key, 0) + 1
    import piper
    (args.out / 'corpus.json').write_text(json.dumps({
        'generator': 'scripts/speech/make_corpus.py', 'tool': 'piper-tts ' + getattr(piper, '__version__', '1.x') + ' (MIT; espeak-ng phonemizer GPL-3, CI-only)',
        'music': 'procedural chords, bass and drums made by the generator (CC0)', 'voices': voices_used,
        'conditions': {'clean': 'speech with a -62 dBFS noise floor', 'music+N': 'music bed N dB below the speech RMS'},
        'counts': counts, 'items': len(rows)}, ensure_ascii=False, indent=2), encoding='utf-8')
    print(json.dumps(counts, ensure_ascii=False))


if __name__ == '__main__':
    main()
