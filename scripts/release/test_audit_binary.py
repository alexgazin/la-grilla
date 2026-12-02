#!/usr/bin/env python3
"""Build 59: the binary audit refuses Apple AI frameworks (FoundationModels and Speech); build 60 adds CoreML and
keeps our own speech recognizer (`SpeechDSP`, whisper.cpp on the CPU) allowed.

The audit normally needs an archived app, which only Xcode builds. These tests feed it a small
synthetic arm64 iOS Mach-O with the load commands it reads, so the rule runs anywhere.
"""
import pathlib
import struct
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import audit_binary  # noqa: E402

SYSTEM = '/usr/lib/libSystem.B.dylib'
AVFOUNDATION = '/System/Library/Frameworks/AVFoundation.framework/AVFoundation'
SPEECH = '/System/Library/Frameworks/Speech.framework/Speech'
MODELS = '/System/Library/Frameworks/FoundationModels.framework/FoundationModels'
COREML = '/System/Library/Frameworks/CoreML.framework/CoreML'
ACCELERATE = '/System/Library/Frameworks/Accelerate.framework/Accelerate'


def pad8(data):
    return data + b'\0' * (-len(data) % 8)


def macho(dylibs=(SYSTEM, AVFOUNDATION), symbols=(), imports=(), weak=()):
    """A thin arm64 MH_EXECUTE with LC_UUID, LC_BUILD_VERSION (iOS 26), dylibs, symbols and
    chained-fixup imports: just what `audit_binary` parses."""
    commands = [struct.pack('<II16s', 0x1B, 24, bytes(range(16))),
                struct.pack('<IIIIII', 0x32, 24, 2, 26 << 16, 26 << 16, 0)]
    for name, command in [(name, audit_binary.LC_LOAD_DYLIB) for name in dylibs] + [(name, audit_binary.LC_LOAD_WEAK_DYLIB) for name in weak]:
        text = pad8(name.encode() + b'\0')
        commands.append(struct.pack('<IIIIII', command, 24 + len(text), 24, 0, 0, 0) + text)
    header_size = 32 + sum(len(command) for command in commands) + 24 + 16
    strings = b'\0' + b''.join(name.encode() + b'\0' for name in symbols)
    table, position = b'', 1
    for name in symbols:
        table += struct.pack('<IBBHQ', position, 0x01, 0, 0, 0)
        position += len(name.encode()) + 1
    pool = b''.join(name.encode() + b'\0' for name in imports)
    entries, position = b'', 0
    for name in imports:
        entries += struct.pack('<I', (position << 9) | 1)
        position += len(name.encode()) + 1
    fixups = struct.pack('<7I', 0, 28, 28, 28 + len(entries), len(imports), 1, 0) + entries + pool
    symbol_offset = header_size
    strings_offset = symbol_offset + len(table)
    fixups_offset = strings_offset + len(strings)
    commands.append(struct.pack('<IIIIII', 2, 24, symbol_offset, len(symbols), strings_offset, len(strings)))
    commands.append(struct.pack('<IIII', 0x80000034, 16, fixups_offset, len(fixups)))
    body = b''.join(commands)
    header = struct.pack('<IiiIIIII', audit_binary.MH_MAGIC_64, audit_binary.CPU_TYPE_ARM64, 0, 2, len(commands), len(body), 0, 0)
    return header + body + table + strings + fixups


class AppleAIFrameworkTests(unittest.TestCase):
    def test_clean_binary_passes_and_spoken_count_in_stays_allowed(self):
        synth = '_OBJC_CLASS_$_AVSpeechSynthesizer'
        report = audit_binary.audit_binary(macho(symbols=(synth, '_main'), imports=(synth, '_objc_msgSend')))
        self.assertFalse(report['speechFrameworkLinked'])
        self.assertFalse(report['systemModelFrameworkLinked'])
        self.assertEqual(report['chainedImports'], 2)

    def assertRefused(self, data, word):
        with self.assertRaises(ValueError) as caught:
            audit_binary.audit_binary(data)
        self.assertIn(word, str(caught.exception))

    def test_speech_framework_load_command_is_refused(self):
        self.assertRefused(macho(dylibs=(SYSTEM, SPEECH)), 'Speech')

    def test_weakly_linked_speech_framework_is_refused(self):
        self.assertRefused(macho(weak=(SPEECH,)), 'Speech')

    def test_speech_recognizer_symbol_is_refused(self):
        self.assertRefused(macho(symbols=('_OBJC_CLASS_$_SFSpeechRecognizer',)), 'Speech')

    def test_speech_chained_import_is_refused(self):
        self.assertRefused(macho(imports=('_OBJC_CLASS_$_SFSpeechAudioBufferRecognitionRequest',)), 'Speech')

    def test_swift_speech_api_symbol_is_refused(self):
        self.assertRefused(macho(imports=('_$s6Speech14SpeechAnalyzerCMa',)), 'Speech')

    def test_foundation_models_stays_refused(self):
        self.assertRefused(macho(dylibs=(SYSTEM, MODELS)), 'FoundationModels')
        self.assertRefused(macho(imports=('_$s16FoundationModels20LanguageModelSessionCMa',)), 'FoundationModels')

    def test_coreml_is_refused(self):
        self.assertRefused(macho(dylibs=(SYSTEM, COREML)), 'CoreML')
        self.assertRefused(macho(weak=(COREML,)), 'CoreML')
        self.assertRefused(macho(imports=('_OBJC_CLASS_$_MLModel',)), 'CoreML')
        self.assertRefused(macho(imports=('_$s6CoreML7MLModelC',)), 'CoreML')

    def test_whisper_coreml_encoder_is_refused(self):
        self.assertRefused(macho(symbols=('_whisper_coreml_init',)), 'CoreML')

    def test_our_speech_recognizer_stays_allowed(self):
        # 60: SpeechDSP (whisper.cpp, ggml on the CPU with Accelerate) must never look like Apple Speech or CoreML.
        names = ('_lg_speech_load', '_lg_speech_transcribe', '_lg_front_push', '_whisper_full', '_ggml_graph_compute',
                 '_$s9SpeechDSP12SpeechEngineC', '_vDSP_vadd', '_cblas_sgemm', '_OBJC_CLASS_$_AVSpeechSynthesizer')
        report = audit_binary.audit_binary(macho(dylibs=(SYSTEM, AVFOUNDATION, ACCELERATE), symbols=names, imports=names))
        self.assertFalse(report['coreMLLinked'])
        self.assertFalse(report['speechFrameworkLinked'])
        for name in names:
            self.assertFalse(audit_binary.apple_ai_symbol(name), name)

    def test_rule_helpers(self):
        self.assertEqual(audit_binary.apple_ai_dylibs([SYSTEM, AVFOUNDATION]), [])
        self.assertEqual(audit_binary.apple_ai_dylibs([SPEECH, MODELS]), [SPEECH, MODELS])
        self.assertFalse(audit_binary.apple_ai_symbol('_OBJC_CLASS_$_AVSpeechUtterance'))
        self.assertFalse(audit_binary.apple_ai_symbol('_AVSpeechUtteranceDefaultSpeechRate'))
        self.assertTrue(audit_binary.apple_ai_symbol('_SFSpeechRecognizerAuthorizationStatus'))
        self.assertTrue(audit_binary.apple_ai_symbol('_OBJC_CLASS_$_SFTranscriptionSegment'))


if __name__ == '__main__':
    unittest.main()
