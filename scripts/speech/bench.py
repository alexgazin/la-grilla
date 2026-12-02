#!/usr/bin/env python3
"""60 · Voice 2.0 (group G, architect A11.2 day-3 gate): runs speech_bench for each locked model over the cached
corpus, then SpeechCorpusTests (Swift: the app's own normaliser and parsers) for WER and intent accuracy, and
writes speech-gate.json next to the reports. Exits 1 when the default model misses a threshold.

  python3 -I scripts/speech/bench.py --bench <speech_bench> --cache ~/.cache/la-grilla/speech --root <repo>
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--bench', required=True)
    parser.add_argument('--cache', required=True, type=pathlib.Path)
    parser.add_argument('--root', required=True, type=pathlib.Path)
    parser.add_argument('--threads', type=int, default=4)
    parser.add_argument('--models', nargs='*')
    parser.add_argument('--limit', type=int, default=0)
    args = parser.parse_args()
    lock = json.loads((args.root / 'scripts/speech/corpus.lock.json').read_text())
    default = lock['default']
    models = args.models or list(lock['gateModels'])
    reports = args.cache / 'reports'
    reports.mkdir(parents=True, exist_ok=True)
    corpus = args.cache / 'corpus'
    if not (corpus / 'manifest.tsv').exists():
        raise SystemExit(f'no corpus in {corpus}: run scripts/speech/make_corpus.py first')
    summary = {}
    for name in models:
        model = args.cache / 'models' / name
        if not model.exists():
            print(f'skip {name}: not cached')
            continue
        runs = [('forced', name.replace('.bin', '') + '.jsonl')]
        if name == default:
            runs.append(('auto', name.replace('.bin', '') + '-auto.jsonl'))
        for mode, out in runs:
            subprocess.run([args.bench, str(model), str(corpus), str(reports / out), str(args.threads), mode, str(args.limit),
                            str(args.root / 'scripts/speech')], check=True)
            lines = [json.loads(line) for line in (reports / out).read_text(encoding='utf-8').splitlines() if line.strip()]
            items = [line for line in lines if not line.get('summary')]
            info = next(line for line in lines if line.get('summary'))
            commands = [i['decodeSeconds'] / i['audioSeconds'] for i in items if i['kind'] == 'command' and i['condition'] == 'clean']
            # On a shared, busy runner the wall clock inflates; CPU seconds per thread is the contention-robust view.
            cpu = [i.get('cpuSeconds', 0) / args.threads / i['audioSeconds'] for i in items if i['kind'] == 'command' and i['condition'] == 'clean']
            loads = [i.get('load', 0) for i in items]
            summary[out] = {'model': name, 'language': mode, 'items': len(items), 'loadSeconds': info['loadSeconds'],
                            'peakRSSMB': info['peakRSSMB'], 'rtfCommandMedian': statistics.median(commands) if commands else 0,
                            'rtfCommandP95': percentile(commands, 0.95),
                            'rtfCpuPerThreadMedian': statistics.median(cpu) if cpu else 0, 'rtfCpuPerThreadP95': percentile(cpu, 0.95),
                            'loadAverageMean': statistics.mean(loads) if loads else 0,
                            'commandSecondsMedian': statistics.median([i['audioSeconds'] for i in items if i['kind'] == 'command']) if commands else 0,
                            'decodeMsCommandP95': 1000 * percentile([i['decodeSeconds'] for i in items if i['kind'] == 'command'], 0.95)}
    # Metrics in Swift with the app's normaliser and parsers.
    env = dict(os.environ, GRILLA_SPEECH_REPORTS=str(reports))
    package = args.root / 'Packages/MusicDomain'
    result = subprocess.run(['swift', 'test', '--filter', 'SpeechCorpusTests'], cwd=package, env=env, capture_output=True, text=True)
    print(result.stdout[-3000:])
    if result.returncode != 0:
        print(result.stderr[-3000:])
    metrics = json.loads((reports / 'metrics.json').read_text()) if (reports / 'metrics.json').exists() else {}
    for key, value in summary.items():
        value.update(metrics.get(key, {}))
    gate = summary.get(default.replace('.bin', '') + '.jsonl', {})
    verdict = {
        'intentClean': gate.get('intentClean', 0) >= GATE['intentClean'],
        'intentMusic': gate.get('intentMusic', 0) >= GATE['intentMusic'],
        'werRU': gate.get('werRU', 1) <= GATE['werRU'],
        'werEN': gate.get('werEN', 1) <= GATE['werEN'],
        'rtf': gate.get('rtfCommandP95', 1) <= GATE['rtf'],
        'peakMB': gate.get('peakRSSMB', 1e9) <= GATE['peakMB'],
        'loadSeconds': gate.get('loadSeconds', 1e9) <= GATE['loadSeconds'],
    }
    report = {'thresholds': GATE, 'default': default, 'verdict': verdict, 'runs': summary,
              'corpus': json.loads((corpus / 'corpus.json').read_text(encoding='utf-8'))}
    (reports / 'speech-gate.json').write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding='utf-8')
    for key, value in summary.items():
        print(key, json.dumps({k: (round(v, 4) if isinstance(v, float) else v) for k, v in value.items()}, ensure_ascii=False))
    print('verdict', verdict)
    return 0 if all(verdict.values()) and result.returncode == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
