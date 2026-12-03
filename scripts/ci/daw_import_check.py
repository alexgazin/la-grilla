#!/usr/bin/env python3
"""Build 60 · DAW import check for the sung line (group H, architect A6/A9).

Reads the files `LyricAlignerTests.dawImportFixtures` writes to LG_DAW_EXPORT_DIR (sung-line.mid,
sung-line.musicxml, expect.json) and checks them the way an importer sees them: the MIDI file's track
count, the sung line's notes and lyric meta events, the harmony track, and MusicXML's `syllabic`
sequence (begin/middle/end/single) with `<extend/>` over melismas. With --mscore (a MuseScore 4 CLI,
GPL-3, a CI tool only and never shipped) it also converts the MusicXML to MIDI and compares the
re-imported note and lyric counts with ours. Standard library only.
"""
import argparse, json, pathlib, subprocess, sys, tempfile
import xml.etree.ElementTree as ET


def vlq(data, i):
    value = 0
    while True:
        byte = data[i]; i += 1
        value = (value << 7) | (byte & 0x7F)
        if byte < 0x80:
            return value, i


def read_midi(path):
    """Tracks as dicts: name, note-ons (velocity > 0) and lyric texts, in file order."""
    data = pathlib.Path(path).read_bytes()
    assert data[:4] == b'MThd', 'not a MIDI file'
    count = int.from_bytes(data[10:12], 'big')
    i, tracks = 14, []
    while i < len(data):
        kind, size = data[i:i + 4], int.from_bytes(data[i + 4:i + 8], 'big')
        body, i = data[i + 8:i + 8 + size], i + 8 + size
        if kind != b'MTrk':
            continue
        j, status, track = 0, 0, {'name': '', 'notes': 0, 'lyrics': []}
        while j < len(body):
            _, j = vlq(body, j)
            if body[j] == 0xFF:
                meta, length = body[j + 1], 0
                length, k = vlq(body, j + 2)
                text = body[k:k + length]
                if meta == 0x03 and not track['name']:
                    track['name'] = text.decode('utf-8', 'replace')
                if meta == 0x05:
                    track['lyrics'].append(text.decode('utf-8', 'replace'))
                j = k + length
                continue
            if body[j] in (0xF0, 0xF7):
                length, k = vlq(body, j + 1); j = k + length; continue
            if body[j] & 0x80:
                status = body[j]; j += 1
            size = 1 if status & 0xF0 in (0xC0, 0xD0) else 2
            if status & 0xF0 == 0x90 and body[j + 1] > 0:
                track['notes'] += 1
            j += size
        tracks.append(track)
    assert len(tracks) == count, f'header says {count} tracks, file has {len(tracks)}'
    return tracks


def read_musicxml(path):
    root = ET.parse(path).getroot()
    lyrics = root.findall('.//note/lyric')
    syllabic = [lyric.findtext('syllabic') for lyric in lyrics]
    texts = [lyric.findtext('text') for lyric in lyrics]
    extends = sum(1 for lyric in lyrics if lyric.find('extend') is not None)
    pitched = sum(1 for note in root.findall('.//note') if note.find('pitch') is not None)
    return {'syllabic': syllabic, 'texts': texts, 'extends': extends, 'notes': pitched}


def check(folder, mscore=None):
    folder = pathlib.Path(folder)
    expect = json.loads((folder / 'expect.json').read_text())
    problems = []
    tracks = read_midi(folder / 'sung-line.mid')
    if len(tracks) != expect['midiTracks']:
        problems.append(f"MIDI tracks: {len(tracks)} != {expect['midiTracks']}")
    sung = next((t for t in tracks if t['name'] == expect['sungLine']['name']), None)
    if sung is None:
        problems.append('no sung-line track')
    else:
        if sung['notes'] != expect['sungLine']['notes']:
            problems.append(f"sung notes: {sung['notes']} != {expect['sungLine']['notes']}")
        if sung['lyrics'] != expect['sungLine']['lyrics']:
            problems.append(f"lyrics: {sung['lyrics']} != {expect['sungLine']['lyrics']}")
    harmony = next((t for t in tracks if t['name'] == expect['harmony']['name']), None)
    if harmony is None or harmony['notes'] != expect['harmony']['notes']:
        problems.append('harmony track missing or wrong')
    xml = read_musicxml(folder / 'sung-line.musicxml')
    for key in ('syllabic', 'texts', 'extends'):
        if xml[key] != expect['musicxml'][key]:
            problems.append(f"MusicXML {key}: {xml[key]} != {expect['musicxml'][key]}")
    if mscore:
        with tempfile.TemporaryDirectory() as temporary:
            out = pathlib.Path(temporary) / 'reimport.mid'
            subprocess.run([mscore, '-o', str(out), str(folder / 'sung-line.musicxml')], check=True, timeout=120)
            reimported = read_midi(out)
            notes = sum(t['notes'] for t in reimported)
            words = sum(len(t['lyrics']) for t in reimported)
            if notes != xml['notes']:
                problems.append(f'MuseScore re-import: {notes} notes, the lead sheet has {xml["notes"]}')
            if words != len(xml['texts']):
                problems.append(f'MuseScore re-import: {words} lyric events, the lead sheet has {len(xml["texts"])}')
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('folder')
    parser.add_argument('--mscore', help='MuseScore 4 CLI for the re-import check')
    arguments = parser.parse_args()
    problems = check(arguments.folder, arguments.mscore)
    for problem in problems:
        print('DAW import:', problem, file=sys.stderr)
    if problems:
        sys.exit(1)
    print('DAW import check passed: MIDI tracks, sung-line notes and lyric events, harmony track, MusicXML syllabic and extend'
          + (', MuseScore re-import' if arguments.mscore else '') + '.')


if __name__ == '__main__':
    main()
