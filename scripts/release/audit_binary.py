#!/usr/bin/env python3
"""Audit the actual thin arm64 iPhone Mach-O with Python's standard library.

Build 59: the app's AI is Claude, reached over the network with the musician's consent. Apple's
AI frameworks must not be linked at all: neither the system language model (FoundationModels) nor
speech recognition (Speech, used by the removed voice dictation). No load command, no symbol and no
chained import may name them. Deployment target (iOS 26.0 since build 58), SDK and UUID are
checked too. This is a static gate, not a replacement for launching the signed app on the
minimum iOS.
"""
import argparse
import json
import pathlib
import struct
import sys
import uuid

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
LC_LOAD_DYLIB = 0xC
LC_LOAD_WEAK_DYLIB = 0x80000018
DYLIB_COMMANDS = {LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, 0x8000001F, 0x80000023, 0x20}
SYSTEM_MODEL_MODULE = 'FoundationModels'
# 59: no Apple speech recognition. Matched precisely: AVFoundation's AVSpeechSynthesizer (the
# spoken count-in) also contains "Speech" and stays allowed.
SPEECH_FRAMEWORK = '/Speech.framework/'
SPEECH_CLASS_PREFIXES = ('SFSpeech', 'SFTranscription', 'SFVoiceAnalytics', 'SFAcousticFeature')
SPEECH_SWIFT_PREFIXES = ('$s6Speech', '_$s6Speech')
# 60: no CoreML either. Voice 2.0 recognises speech with our own SpeechDSP (whisper.cpp on the CPU): the module
# name `SpeechDSP` matches none of the Speech patterns, and whisper.cpp's CoreML encoder (`whisper_coreml_*`) is
# never built.
COREML_FRAMEWORK = '/CoreML.framework/'
COREML_CLASS_PREFIXES = ('MLModel', 'MLFeatureProvider', 'MLMultiArray', 'MLPredictionOptions', 'MLDictionaryFeatureProvider')
COREML_SWIFT_PREFIXES = ('$s6CoreML', '_$s6CoreML')
WHISPER_COREML_PREFIXES = ('whisper_coreml_', '_whisper_coreml_')
# 58: iOS 26 is the minimum (project.yml and scripts/generate_project.py).
MINIMUM_OS = 26 << 16


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bounds(data, offset, size, context):
    require(offset >= 0 and size >= 0 and offset <= len(data) and size <= len(data) - offset,
            'Truncated/out-of-range ' + context)


def cstring(data, offset, end, context):
    require(0 <= offset < end <= len(data), 'Invalid string bounds: ' + context)
    terminator = data.find(b'\0', offset, end)
    require(terminator >= 0, 'Unterminated string: ' + context)
    return data[offset:terminator].decode('utf-8', errors='strict')


def apple_ai_dylibs(dylibs):
    """Load-command paths of Apple AI frameworks (system language model or speech recognition)."""
    return [name for name in dylibs if SYSTEM_MODEL_MODULE in name or SPEECH_FRAMEWORK in name or COREML_FRAMEWORK in name]


def apple_ai_symbol(name):
    """True for a symbol from FoundationModels or the Speech framework (ObjC class or Swift API)."""
    if SYSTEM_MODEL_MODULE in name:
        return True
    bare = name[len('_OBJC_CLASS_$_'):] if name.startswith('_OBJC_CLASS_$_') else name.lstrip('_')
    if name.startswith(COREML_SWIFT_PREFIXES) or name.startswith(WHISPER_COREML_PREFIXES):
        return True
    if name.startswith('_OBJC_CLASS_$_') and bare.startswith(COREML_CLASS_PREFIXES):
        return True
    return bare.startswith(SPEECH_CLASS_PREFIXES) or name.startswith(SPEECH_SWIFT_PREFIXES)


def version(value):
    return f'{value >> 16}.{(value >> 8) & 255}.{value & 255}'


class MachO:
    def __init__(self, data):
        bounds(data, 0, 32, 'Mach-O header')
        magic, cpu, subtype, kind, count, command_bytes, flags, reserved = struct.unpack_from('<IiiIIIII', data)
        require(magic == MH_MAGIC_64, 'Expected a thin little-endian 64-bit Mach-O; FAT/other formats are not supported')
        require(cpu == CPU_TYPE_ARM64 and subtype == 0, 'Expected the arm64 iPhone architecture')
        require(count <= 4096, 'Unreasonable load-command count')
        bounds(data, 32, command_bytes, 'load commands')
        self.data, self.kind, self.commands, self.dylibs, self.sections = data, kind, [], [], []
        self.binary_uuid = None
        position, end = 32, 32 + command_bytes
        for _ in range(count):
            require(position + 8 <= end, 'Truncated load-command header')
            command, size = struct.unpack_from('<II', data, position)
            require(size >= 8 and size % 8 == 0 and size <= end - position, 'Invalid load-command size')
            self.commands.append((command, position, size))
            if command in DYLIB_COMMANDS:
                require(size >= 24, 'Truncated dylib command')
                name_offset = struct.unpack_from('<I', data, position + 8)[0]
                require(name_offset >= 24, 'Invalid dylib name offset')
                self.dylibs.append((command, cstring(data, position + name_offset, position + size, 'dylib name')))
            elif command == 0x1B:
                require(size == 24 and self.binary_uuid is None, 'Invalid/duplicate LC_UUID')
                self.binary_uuid = str(uuid.UUID(bytes=bytes(data[position + 8:position + 24]))).upper()
            elif command == 0x19:
                require(size >= 72, 'Truncated LC_SEGMENT_64')
                section_count = struct.unpack_from('<I', data, position + 64)[0]
                require(section_count <= (size - 72) // 80, 'Truncated segment sections')
                for index in range(section_count):
                    entry = position + 72 + index * 80
                    section_name, segment_name, address, length, offset, align, reloc, relocs, section_flags, r1, r2, r3 = struct.unpack_from('<16s16sQQIIIIIIII', data, entry)
                    self.sections.append({'name': section_name.split(b'\0')[0].decode(),
                                          'segment': segment_name.split(b'\0')[0].decode(),
                                          'address': address, 'size': length, 'offset': offset, 'flags': section_flags})
            position += size
        require(position == end, 'Load-command count/size mismatch')
        require(self.binary_uuid is not None, 'Missing LC_UUID')

    def only_command(self, kind, minimum):
        matches = [(offset, size) for command, offset, size in self.commands if command == kind]
        require(len(matches) == 1 and matches[0][1] >= minimum, f'Missing/invalid/duplicate load command {kind:#x}')
        return matches[0][0]

    def symbols(self):
        position = self.only_command(2, 24)
        symbol_offset, symbol_count, strings_offset, strings_size = struct.unpack_from('<IIII', self.data, position + 8)
        require(symbol_count <= 1_000_000, 'Unreasonable symbol count')
        bounds(self.data, symbol_offset, symbol_count * 16, 'symbol table')
        bounds(self.data, strings_offset, strings_size, 'symbol strings')
        for index in range(symbol_count):
            offset = symbol_offset + index * 16
            name_offset, kind, section, description, value = struct.unpack_from('<IBBHQ', self.data, offset)
            require(name_offset < strings_size, 'Invalid symbol name offset')
            name = cstring(self.data, strings_offset + name_offset, strings_offset + strings_size, 'symbol name')
            yield name, kind, section, description, value, offset


def chained_imports(image, data):
    """The symbol names of the dyld chained-fixup imports (what the loader actually binds)."""
    fixups = image.only_command(0x80000034, 16)
    offset, size = struct.unpack_from('<II', data, fixups + 8)
    bounds(data, offset, size, 'dyld chained fixups')
    require(size >= 28, 'Truncated chained-fixups header')
    fixup_version, starts, imports, strings, count, format_id, strings_format = struct.unpack_from('<7I', data, offset)
    require(fixup_version == 0 and strings_format == 0, 'Unsupported chained-fixups/symbols format')
    stride = {1: 4, 2: 8, 3: 16}.get(format_id)
    require(stride is not None, 'Unsupported chained-import format')
    require(imports <= size and count <= (size - imports) // stride and strings < size, 'Invalid chained-import bounds')
    names = []
    for index in range(count):
        entry = offset + imports + index * stride
        if format_id in (1, 2):
            name_offset = struct.unpack_from('<I', data, entry)[0] >> 9
        else:
            name_offset = struct.unpack_from('<Q', data, entry)[0] >> 32
        names.append(cstring(data, offset + strings + name_offset, offset + size, 'chained-import name'))
    return names


def audit_binary(data, dsym_data=None):
    image = MachO(data)
    require(image.kind == 2, 'Expected MH_EXECUTE application binary')
    build = image.only_command(0x32, 24)
    platform, minimum, sdk, tool_count = struct.unpack_from('<IIII', data, build + 8)
    require(platform == 2, 'Expected PLATFORM_IOS, not Simulator/macOS')
    require(minimum == MINIMUM_OS, f'Deployment target drift: expected iOS {version(MINIMUM_OS)}, found {version(minimum)}')
    require(sdk >= (26 << 16), 'App Store archive requires iOS SDK 26 or later')
    # 59: fail closed if an Apple AI framework comes back (FoundationModels or Speech).
    model_dylibs = apple_ai_dylibs(name for command, name in image.dylibs)
    require(not model_dylibs, 'Apple AI frameworks (FoundationModels, Speech, CoreML) must not be linked: ' + ', '.join(model_dylibs))
    model_symbols = [name for name, kind, section, description, value, offset in image.symbols() if apple_ai_symbol(name)]
    require(not model_symbols, 'Unexpected Apple AI (FoundationModels/Speech/CoreML) symbols: ' + ', '.join(model_symbols[:5]))
    imports = chained_imports(image, data)
    ai_imports = [symbol for symbol in imports if apple_ai_symbol(symbol)]
    require(not ai_imports, 'Unexpected Apple AI (FoundationModels/Speech/CoreML) chained imports: ' + ', '.join(ai_imports[:5]))
    if dsym_data is not None:
        dsym = MachO(dsym_data)
        require(dsym.kind == 10 and dsym.binary_uuid == image.binary_uuid, 'Executable and dSYM LC_UUID mismatch')
    initializers = [section['segment'] + ',' + section['name'] for section in image.sections
                    if section['flags'] & 255 in (9, 0x16) and section['size']]
    return {'architecture': 'arm64', 'platform': 'iOS', 'minimumOS': version(minimum), 'sdk': version(sdk),
            'uuid': image.binary_uuid, 'dsymUUIDMatches': True if dsym_data is not None else None,
            'systemModelFrameworkLinked': False, 'speechFrameworkLinked': False, 'coreMLLinked': False, 'chainedImports': len(imports),
            'initializerSections': initializers,
            'hasCodeSignatureCommand': any(command == 0x1D for command, _, _ in image.commands),
            'runtimeValidation': 'Static binary checks only; signed-device startup on iOS 26.0 still requires device QA.'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('binary', type=pathlib.Path)
    parser.add_argument('--dsym', type=pathlib.Path, help='Optional DWARF Mach-O to compare LC_UUID directly')
    parser.add_argument('--report', type=pathlib.Path, help='Optional JSON receipt (a .log file is preserved in CI artifacts)')
    args = parser.parse_args()
    try:
        report = audit_binary(args.binary.read_bytes(), args.dsym.read_bytes() if args.dsym else None)
        if args.report:
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(json.dumps(report, indent=2) + '\n')
        print(f"Binary audit passed: arm64 iOS {report['minimumOS']}, SDK {report['sdk']}, no FoundationModels, Speech or CoreML framework, {report['chainedImports']} chained imports, UUID {report['uuid']}")
    except (OSError, ValueError, UnicodeError, struct.error) as error:
        print('Binary audit failed: ' + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
