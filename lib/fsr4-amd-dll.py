#!/usr/bin/env python3
"""lib/fsr4-amd-dll.py DEST: fetch AMD's amdxcffx64.dll (FSR 4.1.2) without redistributing it.

The DLL only ships inside AMD's Adrenalin installer (a 1.7 GB 7z SFX of a few solid LZMA2+BCJ blocks). 7-Zip resets
the LZMA2 dictionary every so often, so decoding can start at a reset chunk shortly before the DLL: one HTTP range
request (~43 MB) fetches just that stretch, and the DLL is decoded from it. Both the stretch and the DLL are checked
against pinned SHA-256 values; DEST is written (atomically) only when both match. Standard library only.

The recipe (offsets, sizes, hashes) and the approach come from FSR4 Injector by Rayekkk (BSD-3-Clause, fsr4_dll.py).
Fetching the file means accepting AMD's Software EULA: https://www.amd.com/en/legal/eula/amd-software-eula.html"""
import hashlib, lzma, os, sys, tempfile, urllib.request

RECIPE = {
    "url": "https://drivers.amd.com/drivers/whql-amd-software-adrenalin-edition-26.10.1-win11-c.exe",
    "referer": "https://www.amd.com/",
    "packed_offset": 857273233,
    "packed_size": 44843008,
    "packed_sha256": "820aeb5ad7e077e5a380551d9e604d0cae413c08c3576fa9002dfedf33b84be7",
    "unpacked_offset": 1610612736,
    "dict_size": 2 ** 24,
    "dll_offset": 124861144,
    "dll_size": 85684104,
    "sha256": "c33a287f3048bf02311cae430b6a977500b94ca7b315cd7bff751e6b03e483e3",
}
CHUNK = 1 << 20


def fetch(dest, r=RECIPE):
    first, size = r["packed_offset"], r["packed_size"]
    req = urllib.request.Request(r["url"], headers={
        "User-Agent": "Mozilla/5.0 (FSR4Injector)", "Referer": r["referer"],
        "Range": f"bytes={first}-{first + size - 1}"})
    d = os.path.dirname(os.path.abspath(dest))
    packed = tempfile.NamedTemporaryFile(dir=d, prefix='.amd-packed.', delete=True)
    with packed, urllib.request.urlopen(req, timeout=60) as resp:
        if resp.status != 206:
            raise SystemExit(f"AMD's server did not honour the range request (HTTP {resp.status})")
        h = hashlib.sha256()
        while True:
            b = resp.read(CHUNK)
            if not b:
                break
            h.update(b); packed.write(b)
        if packed.tell() != size or h.hexdigest() != r["packed_sha256"]:
            raise SystemExit("the downloaded stretch does not match the recipe (AMD changed the package?)")
        packed.seek(0)
        dec = lzma.LZMADecompressor(lzma.FORMAT_RAW, filters=[
            {"id": lzma.FILTER_X86, "start_offset": r["unpacked_offset"] % 2 ** 32},
            {"id": lzma.FILTER_LZMA2, "dict_size": r["dict_size"]}])
        skip, got, dh = r["dll_offset"], 0, hashlib.sha256()
        tmp = tempfile.NamedTemporaryFile(dir=d, prefix='.amdxcffx64.', delete=False)
        try:
            with tmp:
                while got < r["dll_size"]:
                    chunk = packed.read(CHUNK)
                    if not chunk:
                        raise SystemExit("download ended before the DLL was complete")
                    data = dec.decompress(chunk)
                    if skip:
                        cut = min(skip, len(data)); skip -= cut; data = data[cut:]
                    data = data[:r["dll_size"] - got]
                    got += len(data); dh.update(data); tmp.write(data)
            if dh.hexdigest() != r["sha256"]:
                raise SystemExit("DLL checksum mismatch: AMD changed the package, a new recipe is needed")
            os.chmod(tmp.name, 0o644)
            os.replace(tmp.name, dest)
        except BaseException:
            try: os.unlink(tmp.name)
            except OSError: pass
            raise


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    try:
        fetch(sys.argv[1])
    except (OSError, lzma.LZMAError) as e:
        print(f"fsr4-amd-dll: {e}", file=sys.stderr); sys.exit(1)
