#!/usr/bin/env python3
"""60 · Voice 2.0 (group G, architect A11.2 day-3 gate; 60-G2 second round): runs speech_bench for the locked models
over the cached corpus, then SpeechCorpusTests (Swift: the app's own normaliser, parsers and hands-free choice) for WER
and intent accuracy, and writes speech-gate.json next to the reports. Exits 1 when a target is missed.

  python3 -I scripts/speech/bench.py --bench <speech_bench> --cache ~/.cache/la-grilla/speech --root <repo> [--threads 1] [--reuse]

- The default model (base q8_0) runs the whole synthetic corpus: hands-free commands through lg_speech_command (the
  app's path), palette phrases and dictation, with the language forced and with Auto.
- The dictation models (corpus.lock.json "dictationModels") run the Russian dictation only.
- Every model also runs the real-voice Russian set (corpus-ruls, scripts/speech/make_ruls.py) when it is cached; it is
  reported beside the synthetic numbers, the gate holds the synthetic ones.
RTF is CPU seconds per thread per second of audio: with --threads 1 it is the single-thread figure the gate states,
robust to a busy machine (the wall clock is not).
"""
import argparse
import json
import os
import pathlib
import statistics
import subprocess
import sys

GATE = {'intentClean': 0.97, 'intentMusic': 0.92, 'werRU': 0.22, 'werEN': 0.12, 'rtf': 0.15, 'peakMB': 250.0, 'loadSeconds': 1.5}


def percentile(values, q):
    if not values:
        return 0.0
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(round(q * (len(ordered) - 1))))]


def run(args, model, corpus, out, mode, only=None):
    env = dict(os.environ, GRILLA_SPEECH_CONDITIONS='clean,music+5')
    if only:
        env['GRILLA_SPEECH_ONLY'] = only
    finished = out.exists() and '"summary":true' in out.read_text(encoding='utf-8')
    if not (args.reuse and finished):
        subprocess.run([args.bench, str(model), str(corpus), str(out), str(args.threads), mode, str(args.limit),
                        str(args.root / 'scripts/speech')], check=True, env=env)
    lines = [json.loads(line) for line in out.read_text(encoding='utf-8').splitlines() if line.strip()]
    items = [line for line in lines if not line.get('summary')]
    info = next(line for line in lines if line.get('summary'))
    threads = info.get('threads', args.threads)
    clean = [i for i in items if i['kind'] == 'command' and i['condition'] == 'clean']
    wall = [i['decodeSeconds'] / i['audioSeconds'] for i in clean]
    cpu = [i.get('cpuSeconds', 0) / threads / i['audioSeconds'] for i in clean]
    dictation = [i.get('cpuSeconds', 0) / threads / i['audioSeconds'] for i in items if i['kind'] == 'dictation']
    ranked = [i for i in clean if i.get('ranked')]
    return {'model': model.name, 'language': mode, 'items': len(items), 'threads': threads, 'loadSeconds': info['loadSeconds'],
            'peakRSSMB': info['peakRSSMB'], 'rtfCommandMedian': statistics.median(wall) if wall else 0,
            'rtfCommandP95': percentile(wall, 0.95),
            'rtfCpuPerThreadMedian': statistics.median(cpu) if cpu else 0, 'rtfCpuPerThreadP95': percentile(cpu, 0.95),
            'rtfDictationCpuPerThreadMedian': statistics.median(dictation) if dictation else 0,
            'rankedShareClean': len(ranked) / len(clean) if clean else 0,
            'loadAverageMean': statistics.mean([i.get('load', 0) for i in items]) if items else 0,
            'commandSecondsMedian': statistics.median([i['audioSeconds'] for i in clean]) if clean else 0}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--bench', required=True)
    parser.add_argument('--cache', required=True, type=pathlib.Path)
    parser.add_argument('--root', required=True, type=pathlib.Path)
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('--models', nargs='*')
    parser.add_argument('--limit', type=int, default=0)
    parser.add_argument('--reuse', action='store_true', help='keep finished reports instead of running them again')
    parser.add_argument('--no-auto', action='store_true', help='skip the Auto-language run of the default model')
    args = parser.parse_args()
    lock = json.loads((args.root / 'scripts/speech/corpus.lock.json').read_text())
    default = lock['default']
    models = args.models or [default] + list(lock.get('dictationModels', []))
    reports = args.cache / 'reports'
    reports.mkdir(parents=True, exist_ok=True)
    corpus, ruls = args.cache / 'corpus', args.cache / 'corpus-ruls'
    if not (corpus / 'manifest.tsv').exists():
        raise SystemExit(f'no corpus in {corpus}: run scripts/speech/make_corpus.py first')
    summary = {}
    for name in models:
        model = args.cache / 'models' / name
        if not model.exists():
            print(f'skip {name}: not cached')
            continue
        stem = name.replace('.bin', '')
        if name == default:
            summary[stem + '.jsonl'] = run(args, model, corpus, reports / (stem + '.jsonl'), 'forced')
            if not args.no_auto:
                summary[stem + '-auto.jsonl'] = run(args, model, corpus, reports / (stem + '-auto.jsonl'), 'auto')
        else:
            summary[stem + '-ru-dictation.jsonl'] = run(args, model, corpus, reports / (stem + '-ru-dictation.jsonl'), 'forced', 'ru-dictation')
        if (ruls / 'manifest.tsv').exists():
            summary[stem + '-ruls.jsonl'] = run(args, model, ruls, reports / (stem + '-ruls.jsonl'), 'forced')
    # Metrics in Swift with the app's normaliser, parsers and hands-free choice.
    env = dict(os.environ, GRILLA_SPEECH_REPORTS=str(reports))
    package = args.root / 'Packages/MusicDomain'
    result = subprocess.run(['swift', 'test', '--filter', 'SpeechCorpusTests'], cwd=package, env=env, capture_output=True, text=True)
    print(result.stdout[-4000:])
    if result.returncode != 0:
        print(result.stderr[-3000:])
    metrics = json.loads((reports / 'metrics.json').read_text()) if (reports / 'metrics.json').exists() else {}
    for key, value in summary.items():
        value.update(metrics.get(key, {}))
    gate = summary.get(default.replace('.bin', '') + '.jsonl', {})
    # Russian dictation: the default model or the model the app gives Russian dictation (SpeechModelChoice).
    russian = [v.get('werRU', 1) for k, v in summary.items() if not k.endswith('-ruls.jsonl') and v.get('dictationItems')]
    verdict = {
        'intentClean': gate.get('intentHandsFreeClean', 0) >= GATE['intentClean'],
        'intentMusic': gate.get('intentHandsFreeMusic5', 0) >= GATE['intentMusic'],
        'werRU': min(russian or [1]) <= GATE['werRU'],
        'werEN': gate.get('werEN', 1) <= GATE['werEN'],
        'rtf': gate.get('rtfCpuPerThreadMedian', 1) <= GATE['rtf'],
        'peakMB': gate.get('peakRSSMB', 1e9) <= GATE['peakMB'],
        'loadSeconds': gate.get('loadSeconds', 1e9) <= GATE['loadSeconds'],
    }
    report = {'thresholds': GATE, 'default': default, 'verdict': verdict, 'runs': summary,
              'corpus': json.loads((corpus / 'corpus.json').read_text(encoding='utf-8')),
              'rulsCorpus': json.loads((ruls / 'corpus.json').read_text(encoding='utf-8')) if (ruls / 'corpus.json').exists() else None}
    (reports / 'speech-gate.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    for key, value in summary.items():
        print(key, json.dumps({k: (round(v, 4) if isinstance(v, float) else v) for k, v in value.items() if k != 'misheard'}, ensure_ascii=False))
    print('verdict', verdict)
    return 0 if all(verdict.values()) and result.returncode == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
