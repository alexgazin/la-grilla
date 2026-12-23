"""Every file format the pipeline writes, in one place (the step-0 contract reconciles here).

- Zone table `<id>.json` (core and packs): format "LGS3", fields named after `LGSampleZone3`
  (pitch, velocityTop, variant, kind, offset, frames, loopStart, loopEnd, tuneCents, gainDB) plus
  `channels` for stereo pack zones. `offset` counts frames of the decoded stream after the encoder
  priming; loopStart/loopEnd are zone-relative, loopEnd exclusive, both 0 without a loop. In the
  core, loopEnd always equals frames (the zone ends at its loop end), so the LGS2 rule
  "loop = [loopStart, frames)" also holds. Loop points follow the kernel's convention
  (GrillaKernel.cpp sampleFrame): the last 256 frames before loopEnd crossfade into
  [loopStart, loopStart + 256) and playback continues at loopStart + 256; the loop material was
  found and crossfaded for exactly that, so a v3 kernel must keep the 256-frame convention.
  Rows also carry their provenance (source, sourceSha256, collection) and, where the recipe or a
  measurement changed the library's own tuning, that tuning as `libraryCents` (84); the app reads
  none of these. Two layers may share one take (the same offset and frames, their own gainDB).
- `Resources/Instruments/manifest.json`: one entry per core bank with provenance and level.
- Pack container `<packID>-v<version>.tar`: an uncompressed POSIX ustar archive, flat names,
  `pack.json` first, then per instrument `<id>.m4a` + `<id>.json`, then `LICENSES/<collection>.txt`.
- `packs.json`: the remote catalog (uploaded next to the packs, identical to the committed copy).
"""
from __future__ import annotations

import io
import json
import tarfile
from pathlib import Path

ZONE_FORMAT = "LGS3"
ZONE_FORMAT_VERSION = 1
# LG_V3_* flags (GrillaKernel.h, step 0). STREAMED is set by the installer, never in a table;
# STEREO marks a 2-channel pack table.
FLAG_RINGS_OUT, FLAG_HERMITE, FLAG_KIT, FLAG_STREAMED, FLAG_STEREO = 1, 2, 4, 8, 16
KIND_NOTE, KIND_RELEASE = 0, 1
PACK_CONTAINER = "tar"
PACKS_BASE_URL = "https://packs-production-6306167c.up.railway.app/v1/"
GAP_FRAMES = 2048
# The shortest zone that is a recording (84). lgs_lab prep leaves 2 ms of a file with nothing but noise in it, and
# until 84 those passed as takes and played as silent notes.
MIN_ZONE_SECONDS = 0.05


def zone(pitch, velocity_top, variant, kind, offset, frames, loop_start=0, loop_end=0, tune_cents=0.0, gain_db=0.0,
         source=None, source_sha256=None, collection=None, library_cents=None) -> dict:
    record = {
        "pitch": int(pitch), "velocityTop": int(velocity_top), "variant": int(variant), "kind": int(kind),
        "offset": int(offset), "frames": int(frames), "loopStart": int(loop_start), "loopEnd": int(loop_end),
        "tuneCents": round(float(tune_cents), 2), "gainDB": round(float(gain_db), 2),
    }
    if source:
        record["source"] = source
        record["sourceSha256"] = source_sha256
        if collection:
            record["collection"] = collection
    # 84: the library's own tuning, kept where the row plays another one: `retune` adds a new correction to this.
    if library_cents is not None and round(float(library_cents), 2) != record["tuneCents"]:
        record["libraryCents"] = round(float(library_cents), 2)
    return record


def zone_table(*, instrument_id, file, codec, encoder, rate, channels, priming, frames, bytes_, sha256, pcm_sha256, flags,
               layers, zones, tier, kind, level=None, digest=None) -> dict:
    return {
        "format": ZONE_FORMAT, "formatVersion": ZONE_FORMAT_VERSION, "id": instrument_id, "kind": kind, "tier": tier,
        "file": file, "codec": codec, "encoder": encoder, "rate": rate, "channels": channels, "priming": priming,
        "frames": frames, "bytes": bytes_, "sha256": sha256, "pcmSha256": pcm_sha256, "flags": flags,
        "layers": layers, "level": level or {}, "digest": digest or {}, "zones": zones,
    }


def ram_bytes(table: dict) -> int:
    """Int16 bytes the bank takes in memory once decoded (zones only, gaps excluded)."""
    return sum(z["frames"] for z in table["zones"]) * 2 * table.get("channels", 1)


def manifest_entry(table: dict, *, json_sha256: str, json_bytes: int, recipe: dict, source: dict, source_files: list[dict],
                   recipe_sha256: str) -> dict:
    return {
        "file": f"core/{table['file']}", "zones": f"core/{table['id']}.json", "bytes": table["bytes"], "sha256": table["sha256"],
        "zonesBytes": json_bytes, "zonesSha256": json_sha256, "pcmSha256": table["pcmSha256"], "ramBytes": ram_bytes(table),
        "rate": table["rate"], "channels": table["channels"], "codec": table["codec"], "encoder": table["encoder"],
        "kind": table["kind"], "tier": table["tier"], "zoneCount": len(table["zones"]),
        "layers": len(table["layers"]), "variants": 1 + max((z["variant"] for z in table["zones"]), default=0),
        "level": table["level"], "recipeSha256": recipe_sha256,
        "source": {"collection": source["id"], "url": source["url"], "commit": source["commit"], "licence": source["licence"],
                   "credit": recipe.get("credit") or source["credit"], "creditRequired": bool(source.get("creditRequired"))},
        "sourceFiles": source_files,
    }


def write_json(path: Path, data) -> bytes:
    text = (json.dumps(data, indent=1, ensure_ascii=False, sort_keys=False) + "\n").encode()
    path.write_bytes(text)
    return text


# MARK: Pack container

def _tar_info(name: str, size: int) -> tarfile.TarInfo:
    info = tarfile.TarInfo(name)
    info.size = size
    info.mtime = 0
    info.mode = 0o644
    info.uid = info.gid = 0
    info.uname = info.gname = ""
    info.type = tarfile.REGTYPE
    return info


def write_pack_tar(target: Path, members: list[tuple[str, Path | bytes]]) -> None:
    """Deterministic ustar archive: fixed metadata, members in the given order, no compression."""
    with tarfile.open(target, "w", format=tarfile.USTAR_FORMAT) as tar:
        for name, payload in members:
            if "/" in name.strip("/") and not name.startswith("LICENSES/"):
                raise ValueError(f"pack member names are flat: {name}")
            data = payload if isinstance(payload, bytes) else payload.read_bytes()
            tar.addfile(_tar_info(name, len(data)), io.BytesIO(data))


def pack_manifest(*, pack_id, code, version, title, instruments, files, licences, credits, download_bytes, install_bytes,
                  min_app_build) -> dict:
    return {
        "format": "LGPACK", "formatVersion": 1, "id": pack_id, "code": code, "version": version, "title": title,
        "minAppBuild": min_app_build, "container": PACK_CONTAINER, "instruments": instruments, "files": files,
        "licences": licences, "credits": credits, "downloadBytes": download_bytes, "installBytes": install_bytes,
    }


def packs_catalog_entry(*, pack_id, code, version, title, file, bytes_, sha256, manifest_sha256, install_bytes, instruments,
                        licences, credits, min_app_build) -> dict:
    return {
        "id": pack_id, "code": code, "version": version, "title": title, "file": file, "url": PACKS_BASE_URL + file,
        "bytes": bytes_, "sha256": sha256, "manifestSha256": manifest_sha256, "installBytes": install_bytes,
        "minAppBuild": min_app_build, "instruments": instruments, "licences": licences, "credits": credits,
    }
