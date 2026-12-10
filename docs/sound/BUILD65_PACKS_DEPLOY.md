# Build 65 sound packs: how to deploy

Four new lossless packs (P21–P24) for the Railway pack server. They add new instruments and replace nothing. The packs on the server, the model packs (speech, stems) and every installed copy stay as they are. Read `docs/ops/PACK_SERVER.md` first: it explains the server, its access rules and how earlier packs were uploaded. These steps use the same tool (`scripts/instruments/upload_packs.py`) with one new flag.

## What is ready

Folder: `/home/user/sound-build/build65/` (outside the repo; packs are never committed).

| Code | Pack file | Download | On iPhone | Instruments | sha256 |
|---|---|---|---|---|---|
| P21 | `salamander-grand-full-v1.tar` | 149.2 MB | 1104 MB | grand-salamander | `d79d8e38b4e2388951a01e450fc59e1eddf18a2bfabc31abc583071771ac3405` |
| P22 | `black-and-blue-basses-full-v1.tar` | 74.4 MB | 524 MB | bass-fivestring, bass-pick | `0f4efbcf97e1041c0e3f2a198f2892bc0e956b48f7e351d8fcda8803d32efaf3` |
| P23 | `clean-amp-guitar-full-v1.tar` | 31.3 MB | 220 MB | electric-clean-amp | `440242cf6949336d7ef083e6af49c67a22f798e8120b3e146af2864d1271f7df` |
| P24 | `steel-pan-full-v1.tar` | 22.6 MB | 122 MB | steel-pan | `a49c9d2ce931a6f08b0619532137296cdd7e663aab3b42d0e798017d959bb4fc` |

The folder also holds these files:

- `packs.json`: the catalog to upload. It is the server's live catalog from 10 December 2026, with the four new entries added after `rhodes-full`. The 20 sound packs and 4 model packs already on the server are kept byte for byte, and the totals count sound packs only, as before.
- `packs.server.json`: the server's catalog as it was before this change. It is the rollback.
- `packs.built.json`: the catalog `build.py pack` wrote. It is the same as the committed `Resources/Instruments/packs.json` and has no model packs, so never upload it.
- `SHA256SUMS`: hashes of the four packs and `packs.json`.

Every new pack has `minAppBuild` 65, so builds 59–64 never offer or install it. Each pack is a plain, unencrypted ustar archive with no DRM, which CC BY requires. Inside each pack: `pack.json`, one `.flac` stream and one zone table per instrument, and `LICENSES/<collection>.txt`. The installer decodes the FLAC to the `.lgs3` cache and checks `pcmSha256`. This FLAC path has been in the app since build 59.

All four were read like the installer reads them (`packs.check`: file sha256, `pack.json`, every member, every zone table) and installed and rendered through the kernel (`scripts/instruments/probe_packs.py`). No problems were found. A dry run of the upload against the live server reported: 24 listed packs already on the server, 4 to upload, then `packs.json` last.

## Before you start

- Use a checkout of this branch, with the commit that adds `scripts/instruments/merge_catalog.py` and the `--keep-remote` flag of `upload_packs.py`.
- The admin password is the `DUFS_AUTH` service variable on Railway, also stored as the GitHub secret `LA_GRILLA_PACKS_ADMIN_PASSWORD`. Never print it, never paste it into a command line (it would stay in shell history), and never commit it. The script reads it only from the environment and never logs it.
- Do not deploy these through the `instruments.yml` workflow with `publish: true`. That run uploads a `packs.json` built from the committed catalog, which has no model packs, so it would hide the speech and stems models from the apps.

## Steps

Run these from the repo root.

1. **Check the files.**
   ```sh
   (cd /home/user/sound-build/build65 && sha256sum -c SHA256SUMS)
   ```
   All five lines must say `OK`.

2. **Merge again with the live catalog** (in case the server changed since 10 December). This only reads from the server.
   ```sh
   python3 scripts/instruments/merge_catalog.py --dir /home/user/sound-build/build65
   ```
   Expected output: `packs.json: 28 entries (4 from build65: …; 24 kept from the server)`. A larger "kept" count means someone added packs since then. That is fine: they are kept. The script also rewrites `packs.server.json` and `SHA256SUMS`.

3. **Dry run.** It uploads nothing and needs no password.
   ```sh
   python3 scripts/instruments/upload_packs.py --dir /home/user/sound-build/build65 --keep-remote --dry-run
   ```
   Expected output:
   ```
   = 24 listed packs are already on the server and not in /home/user/sound-build/build65
   would upload salamander-grand-full-v1.tar (149.2 MB)
   would upload black-and-blue-basses-full-v1.tar (74.4 MB)
   would upload clean-amp-guitar-full-v1.tar (31.3 MB)
   would upload steel-pan-full-v1.tar (22.6 MB)
   would upload packs.json last
   ```
   If a listed pack is neither in the folder nor on the server with the same sha256, the script stops before uploading anything.

4. **Upload.** About 278 MB.
   ```sh
   read -rs LA_GRILLA_PACKS_ADMIN_PASSWORD && export LA_GRILLA_PACKS_ADMIN_PASSWORD
   python3 scripts/instruments/upload_packs.py --dir /home/user/sound-build/build65 --keep-remote
   unset LA_GRILLA_PACKS_ADMIN_PASSWORD
   ```
   For each pack the script sends a `PUT`, then checks that the server's `?hash` equals the local sha256. It uploads `packs.json` last, so an app never sees a catalog that points at missing files. A failed check stops the run before `packs.json`.

5. **Check anonymously.**
   ```sh
   BASE=https://packs-production-6306167c.up.railway.app/v1
   curl -fsS "$BASE/packs.json?hash"; echo; sha256sum /home/user/sound-build/build65/packs.json
   for f in salamander-grand-full-v1.tar black-and-blue-basses-full-v1.tar clean-amp-guitar-full-v1.tar steel-pan-full-v1.tar; do
     echo "$f $(curl -fsS "$BASE/$f?hash")"; done
   curl -fsS -r 0-1023 -o /dev/null -w '%{http_code}\n' "$BASE/steel-pan-full-v1.tar"   # 206: resumable downloads work
   ```
   The hashes must match `SHA256SUMS`.

6. **On an iPhone with build 65.** Open the sound library: the four new packs are listed under their EN/RU titles, for example "Steel pan (lossless)" / "Стил-пэн (без потерь)". Install Steel pan first, since it is the smallest, and play it. Then install the Salamander grand: it needs about 1.1 GB free after the download, and the installer asks for 1.5 times the install size. Open Settings › About La Grilla › Sound sources and check the Accurate-Salamander and jRhodes3d credits and the CC0 thanks line.

## Rollback

Nothing on the server is deleted or overwritten except `packs.json`. To undo, upload the old catalog:

```sh
mkdir -p /home/user/sound-build/rollback65
cp /home/user/sound-build/build65/packs.server.json /home/user/sound-build/rollback65/packs.json
read -rs LA_GRILLA_PACKS_ADMIN_PASSWORD && export LA_GRILLA_PACKS_ADMIN_PASSWORD
python3 scripts/instruments/upload_packs.py --dir /home/user/sound-build/rollback65 --keep-remote
unset LA_GRILLA_PACKS_ADMIN_PASSWORD
```

Every pack the old catalog lists is already on the server, so only `packs.json` is uploaded. The four new tar files can stay on the volume: nothing points at them. If you want them gone, delete them afterwards with an authenticated `DELETE` (see `PACK_SERVER.md`).

## Costs and space

- Volume: about 278 MB more, on a 50 GB volume.
- Egress: a tester who installs all four packs downloads about 278 MB, roughly $0.014 at Railway's $0.05/GB.
- On the iPhone: 1.97 GB after install if a tester installs all four. Each pack is optional and installed only when the musician asks.

## How the packs were built (to rebuild)

```sh
LG_SOUND_PACKS=/home/user/sound-build/build65 python3 scripts/instruments/build.py fetch accurate-salamander karoryfer-black-and-blue jsteeldrum freepats-guitar-clean
LG_SOUND_PACKS=/home/user/sound-build/build65 python3 scripts/instruments/build.py pack P21 P22 P23 P24 -j 2
python3 scripts/instruments/merge_catalog.py --dir /home/user/sound-build/build65
```

The build is deterministic: the same sources and recipes give the same sha256 values. Sources are kept outside the repo in `/home/user/sound-sources/`, at the versions pinned in `scripts/instruments/sources.json` and `sources.lock.json`. Licences were checked against each collection's own files; see "Источники и лицензии" in `docs/SOUND_LIBRARY.md`.
