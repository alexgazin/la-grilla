"""61 · The `.lgdm` container (group S, architect A1.5): writer and reader shared by the exporter and the
golden generator. The layout is documented in Packages/MusicDomain/Sources/StemsDSP/LGDM.hpp.

Only numpy is needed here; torch is used by the callers.
"""
import hashlib
import json
import struct

import numpy as np

MAGIC = b"LGDM"
VERSION = 1
HEADER = 4096
ENTRY = 128
NAME = 80
DTYPES = {np.dtype("float16"): 1, np.dtype("float32"): 2}


def _align(value, alignment):
    return (value + alignment - 1) // alignment * alignment


def write(path, architecture, config, tensors):
    """tensors: list of (name, numpy array f16 or f32), in file order."""
    payload = bytearray()
    entries = []
    for name, array in tensors:
        array = np.ascontiguousarray(array)
        if array.dtype not in DTYPES:
            raise ValueError(f"{name}: dtype {array.dtype} not supported")
        if not 1 <= array.ndim <= 4:
            raise ValueError(f"{name}: rank {array.ndim}")
        encoded = name.encode("utf-8")
        if len(encoded) >= NAME:
            raise ValueError(f"{name}: name too long")
        while len(payload) % 64:
            payload.append(0)
        offset = len(payload)
        data = array.astype(array.dtype.newbyteorder("<"), copy=False).tobytes()
        payload += data
        entries.append((encoded, DTYPES[array.dtype], array.shape, offset, len(data)))
    while len(payload) % 64:
        payload.append(0)
    table = bytearray()
    for encoded, dtype, shape, offset, length in entries:
        entry = bytearray(ENTRY)
        entry[0:len(encoded)] = encoded
        dims = list(shape) + [0] * (4 - len(shape))
        struct.pack_into("<II4IQQ", entry, NAME, dtype, len(shape), *dims, offset, length)
        table += entry
    payload_offset = _align(HEADER + len(table), 4096)
    config_text = json.dumps(config, sort_keys=True, separators=(",", ":")).encode("utf-8")
    if len(config_text) > HEADER - 108 - 32:
        raise ValueError("config too long")
    header = bytearray(HEADER)
    header[0:4] = MAGIC
    struct.pack_into("<IIIQQQ", header, 4, VERSION, HEADER, len(entries), HEADER, payload_offset, len(payload))
    header[40:72] = hashlib.sha256(payload).digest()
    arch = architecture.encode("utf-8")
    header[72:72 + len(arch)] = arch
    struct.pack_into("<I", header, 104, len(config_text))
    header[108:108 + len(config_text)] = config_text
    digest = hashlib.sha256(bytes(header[:HEADER - 32]) + bytes(table)).digest()
    header[HEADER - 32:] = digest
    with open(path, "wb") as handle:
        handle.write(header)
        handle.write(table)
        handle.write(b"\0" * (payload_offset - HEADER - len(table)))
        handle.write(payload)
    return hashlib.sha256(payload).hexdigest()


def read(path):
    """Returns (architecture, config, {name: array}) for checks and tools."""
    with open(path, "rb") as handle:
        blob = handle.read()
    if blob[:4] != MAGIC:
        raise ValueError("not an lgdm file")
    version, header, count, table_offset, payload_offset, payload_bytes = struct.unpack_from("<IIIQQQ", blob, 4)
    if version != VERSION or header != HEADER:
        raise ValueError("unsupported lgdm")
    architecture = blob[72:104].rstrip(b"\0").decode("utf-8")
    (config_length,) = struct.unpack_from("<I", blob, 104)
    config = json.loads(blob[108:108 + config_length].decode("utf-8"))
    tensors = {}
    for index in range(count):
        entry = blob[table_offset + index * ENTRY: table_offset + (index + 1) * ENTRY]
        name = entry[:NAME].rstrip(b"\0").decode("utf-8")
        dtype, rank, d0, d1, d2, d3, offset, length = struct.unpack_from("<II4IQQ", entry, NAME)
        shape = [d0, d1, d2, d3][:rank]
        kind = np.dtype("<f2") if dtype == 1 else np.dtype("<f4")
        start = payload_offset + offset
        tensors[name] = np.frombuffer(blob[start:start + length], dtype=kind).reshape(shape)
    return architecture, config, tensors
