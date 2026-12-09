"""Pinned sample collections: fetch outside the repository, licence gate, per-file sha256.

Every collection in `sources.json` is fetched once into `$LG_SOUND_SOURCES/<id>@<commit12>/`
(default `/home/user/sound-sources`), never inside a git worktree. Git collections are fetched at
their pinned commit with `git fetch --depth 1` (sparse where the recipe needs only a part), then the
`.git` folder is removed so the cache holds one copy of the audio. Archives are downloaded, checked
and unpacked with path-traversal checks; nothing from a download is ever executed.

After a fetch the folder holds `.lg-source.json`: the commit, the licence evidence and the size and
sha256 of every file. `sources.lock.json` (committed) keeps the licence evidence and a digest of
that listing, so a rebuild can prove it used the same inputs.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import tarfile
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
SOURCES_JSON = HERE / "sources.json"
LOCK_JSON = HERE / "sources.lock.json"
STAMP = ".lg-source.json"
ALLOWED_LICENCES = {"CC0-1.0", "public-domain"}
CREDIT_ONLY_LICENCES = {"CC-BY-4.0"}   # jrhodes3d: owner's decision, credit line in the app


def sources_root() -> Path:
    root = Path(os.environ.get("LG_SOUND_SOURCES", "/home/user/sound-sources")).resolve()
    _refuse_worktree(root)
    return root


def _refuse_worktree(path: Path) -> None:
    """Sources never live inside a git checkout (they would end up in a commit)."""
    probe = path
    while True:
        if (probe / ".git").exists():
            raise SystemExit(f"Refusing to keep sources inside the git checkout {probe}")
        if probe.parent == probe:
            return
        probe = probe.parent


def load_sources() -> dict[str, dict]:
    data = json.loads(SOURCES_JSON.read_text())
    return {item["id"]: item for item in data["sources"]}


def source_dir(source: dict, root: Path | None = None) -> Path:
    root = root or sources_root()
    return root / f"{source['id']}@{source['commit'][:12]}"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def _git(*args: str, cwd: Path | None = None) -> str:
    return subprocess.check_output(["git", *args], cwd=cwd, text=True, stderr=subprocess.STDOUT).strip()


def _fetch_git(source: dict, partial: Path) -> None:
    _git("init", "-q", str(partial))
    _git("-C", str(partial), "remote", "add", "origin", source["url"])
    fetch = ["-C", str(partial), "fetch", "-q", "--depth", "1"]
    if source.get("sparse"):
        _git("-C", str(partial), "config", "core.sparseCheckout", "true")
        (partial / ".git" / "info").mkdir(parents=True, exist_ok=True)
        (partial / ".git" / "info" / "sparse-checkout").write_text("\n".join(source["sparse"]) + "\n")
        fetch += ["--filter=blob:none"]
    _git(*fetch, "origin", source["commit"])
    # Check out the blobs byte for byte: a collection's own .gitattributes must never rewrite
    # line endings (Black And Green ships "* text eol=crlf", which turns every LF byte of a WAV
    # into CR LF). info/attributes takes precedence over .gitattributes.
    (partial / ".git" / "info").mkdir(parents=True, exist_ok=True)
    (partial / ".git" / "info" / "attributes").write_text("* -text -eol -filter -diff\n")
    _git("-C", str(partial), "-c", "core.autocrlf=false", "-c", "advice.detachedHead=false", "checkout", "-q", "FETCH_HEAD")
    head = _git("-C", str(partial), "rev-parse", "HEAD")
    if head != source["commit"]:
        raise SystemExit(f"{source['id']}: fetched {head}, expected {source['commit']}")
    shutil.rmtree(partial / ".git")


def _fetch_archive(source: dict, partial: Path) -> None:
    partial.mkdir(parents=True)
    archive = partial.parent / f".{source['id']}.download"
    request = urllib.request.Request(source["url"], headers={"User-Agent": "la-grilla-instruments/1.0"})
    with urllib.request.urlopen(request, timeout=120) as response, archive.open("wb") as handle:
        shutil.copyfileobj(response, handle, 1 << 20)
    expected = source.get("sha256")
    actual = sha256_file(archive)
    if expected and actual != expected:
        raise SystemExit(f"{source['id']}: archive sha256 {actual} differs from {expected}")
    with tarfile.open(archive) as tar:
        for member in tar.getmembers():
            name = Path(member.name)
            if name.is_absolute() or ".." in name.parts or member.issym() or member.islnk():
                raise SystemExit(f"{source['id']}: unsafe archive member {member.name}")
        tar.extractall(partial, filter="data")
    source["_archiveSha256"] = actual
    archive.unlink()


def _licence_evidence(source: dict, folder: Path) -> dict:
    pattern = source["licenceFile"]
    licence_name = re.compile(r"(?i)^(licen[cs]e|copying|readme)")
    if pattern == "*":
        candidates = sorted(p for p in folder.rglob("*") if p.is_file() and licence_name.search(p.name))
    else:
        # The named file first, then any licence file at the top level (names differ per repo).
        candidates = [folder / pattern] + sorted(p for p in folder.iterdir() if p.is_file() and licence_name.search(p.name))
    for path in candidates:
        if path.exists():
            text = path.read_text(errors="replace")
            if source["licenceMarker"] in text:
                return {"file": str(path.relative_to(folder)), "sha256": sha256_file(path), "marker": source["licenceMarker"]}
    raise SystemExit(f"{source['id']}: licence marker {source['licenceMarker']!r} not found in {pattern}")


def _listing(folder: Path) -> dict[str, list]:
    files = {}
    for path in sorted(folder.rglob("*")):
        if path.is_file() and path.name != STAMP:
            files[str(path.relative_to(folder))] = [path.stat().st_size, sha256_file(path)]
    return files


def listing_digest(files: dict[str, list]) -> str:
    digest = hashlib.sha256()
    for name in sorted(files):
        size, sha = files[name]
        digest.update(f"{sha}  {size}  {name}\n".encode())
    return digest.hexdigest()


def fetch(source: dict, root: Path | None = None) -> dict:
    """Fetch one collection (idempotent) and return its stamp."""
    licence = source["licence"]
    if licence not in ALLOWED_LICENCES | CREDIT_ONLY_LICENCES:
        raise SystemExit(f"{source['id']}: licence {licence} is not allowed")
    root = root or sources_root()
    root.mkdir(parents=True, exist_ok=True)
    target = source_dir(source, root)
    stamp_path = target / STAMP
    if stamp_path.exists():
        return json.loads(stamp_path.read_text())
    partial = root / f".{source['id']}.partial"
    if partial.exists():
        shutil.rmtree(partial)
    if source["kind"] == "git":
        _fetch_git(source, partial)
    elif source["kind"] == "archive":
        _fetch_archive(source, partial)
    else:
        raise SystemExit(f"{source['id']}: unknown kind {source['kind']}")
    for path in partial.rglob("*"):
        if path.is_file() and path.stat().st_size < 200 and path.read_bytes().startswith(b"version https://git-lfs"):
            raise SystemExit(f"{source['id']}: {path} is a Git LFS pointer; fetch the LFS objects first")
    evidence = _licence_evidence(source, partial)
    files = _listing(partial)
    stamp = {
        "id": source["id"], "url": source["url"], "commit": source["commit"], "licence": licence,
        "licenceEvidence": evidence, "fileCount": len(files), "bytes": sum(size for size, _ in files.values()),
        "listingSha256": listing_digest(files), "files": files,
    }
    if "_archiveSha256" in source:
        stamp["archiveSha256"] = source.pop("_archiveSha256")
    (partial / STAMP).write_text(json.dumps(stamp, indent=1, sort_keys=True) + "\n")
    partial.rename(target)
    return stamp


def stamp(source: dict, root: Path | None = None) -> dict | None:
    path = source_dir(source, root) / STAMP
    return json.loads(path.read_text()) if path.exists() else None


def write_lock(stamps: list[dict]) -> None:
    """The committed lock: licence evidence and listing digest per collection (no audio)."""
    lock = json.loads(LOCK_JSON.read_text()) if LOCK_JSON.exists() else {"collections": {}}
    for item in stamps:
        lock["collections"][item["id"]] = {
            key: item[key] for key in ("url", "commit", "licence", "licenceEvidence", "fileCount", "bytes", "listingSha256")
        } | ({"archiveSha256": item["archiveSha256"]} if "archiveSha256" in item else {})
    lock["collections"] = dict(sorted(lock["collections"].items()))
    LOCK_JSON.write_text(json.dumps(lock, indent=2) + "\n")


def file_sha(source: dict, relative: str, root: Path | None = None) -> str:
    """sha256 of one source file from the stamp (computed at fetch time)."""
    record = stamp(source, root)
    if record and relative in record["files"]:
        return record["files"][relative][1]
    return sha256_file(source_dir(source, root) / relative)
