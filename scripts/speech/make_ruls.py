#!/usr/bin/env python3
"""60 · Voice 2.0 (group G2): a real-voice Russian dictation set for the speech gate, beside the synthetic corpus.

Source: Russian LibriSpeech (RuLS, OpenSLR SLR96, "Public Domain in the USA"): LibriVox volunteers reading public-domain
books, here the test split (Pushkin's poems, seven readers, four women and three men), from the parquet mirror locked
in corpus.lock.json ("ruls"). It is read poetry, not music requests, so it is reported apart from the synthetic set.

Picks up to --per-reader utterances per reader (3–15 s, well aligned, every k-th in file order: deterministic), writes
wav/*.wav (16 kHz mono 16-bit) and manifest.tsv in the corpus format (id, lang, kind, condition, path, prompt,
reference) with the app's Russian dictation prompt. Needs pyarrow (an isolated venv); nothing is committed.

  <venv>/bin/python -I scripts/speech/make_ruls.py --parquet ~/.cache/la-grilla/speech/ruls/test-00000-of-00001.parquet \
      --out ~/.cache/la-grilla/speech/corpus-ruls
"""
import argparse
import collections
import json
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
PROMPTS = json.loads((HERE / 'prompts.json').read_text(encoding='utf-8'))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--parquet', required=True, type=pathlib.Path)
    parser.add_argument('--out', required=True, type=pathlib.Path)
    parser.add_argument('--per-reader', type=int, default=25)
    args = parser.parse_args()
    import pyarrow.parquet as pq  # noqa: from the isolated venv

    table = pq.read_table(args.parquet, columns=['duration', 'text', 'score', 'audio_filepath'])
    rows = table.to_pylist()
    by_reader = collections.defaultdict(list)
    for index, row in enumerate(rows):
        if 3.0 <= row['duration'] <= 15.0 and row['score'] > -1.0 and row['text'].strip():
            by_reader[row['audio_filepath'].split('/')[1]].append(index)
    chosen = []
    for reader in sorted(by_reader):
        indices = sorted(by_reader[reader], key=lambda i: rows[i]['audio_filepath'])
        step = max(1, len(indices) // args.per_reader)
        chosen += [(reader, i) for i in indices[::step][:args.per_reader]]
    audio = pq.read_table(args.parquet, columns=['audio']).column('audio')
    wav_dir = args.out / 'wav'
    wav_dir.mkdir(parents=True, exist_ok=True)
    prompt = PROMPTS['dictation']['ru']
    lines = []
    for reader, index in chosen:
        data = audio[index].as_py()['bytes']
        if data[:4] != b'RIFF' or data[8:12] != b'WAVE':
            raise SystemExit(f'item {index} is not a WAV file')
        name = pathlib.Path(rows[index]['audio_filepath']).name
        stem = f'ruls-{reader}-{pathlib.Path(name).stem}'
        (wav_dir / f'{stem}.wav').write_bytes(data)
        lines.append('\t'.join([stem, 'ru', 'dictation', 'clean', f'{stem}.wav', prompt, rows[index]['text'].strip()]))
    (args.out / 'manifest.tsv').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    counts = collections.Counter(reader for reader, _ in chosen)
    seconds = sum(rows[i]['duration'] for _, i in chosen)
    (args.out / 'corpus.json').write_text(json.dumps({
        'generator': 'scripts/speech/make_ruls.py', 'source': 'Russian LibriSpeech (RuLS), OpenSLR SLR96, test split',
        'licence': 'Public Domain in the USA (LibriVox recordings of public-domain books)', 'readers': counts,
        'items': len(chosen), 'seconds': round(seconds, 1)}, ensure_ascii=False, indent=2), encoding='utf-8')
    print(f'{len(chosen)} utterances, {seconds / 60:.1f} min, readers {dict(counts)}')


if __name__ == '__main__':
    main()
