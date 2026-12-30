#!/usr/bin/env python3
"""lib/optiscaler-ini.py: keep the changes made in OptiScaler's own menu between runs.

Proton puts a fresh OptiScaler.ini back whenever it reinstalls OptiScaler (every launch with Venom/OpenNR or
swapped DLLs, since their files no longer match Proton's md5 list), so Save INI in the menu seemed to do nothing.

  snapshot INI BASE_FILE        remember every key's value as it is now (baseline)
  save     INI BASE_FILE SAVED  keys that differ from the baseline were changed by the user: add them to SAVED
  restore  INI SAVED BASE_FILE  put SAVED keys back, but only where the key still has its baseline value
                                (a key a conf set through PROTON_OPTISCALER_CONFIG wins over a saved menu value)

Files are "Section.Key=value" lines; comments and layout of the ini are kept. Standard library only."""
import re, sys

KEY = re.compile(r'^(\s*)([^=;#\[\s][^=]*?)(\s*=\s*)(.*?)\s*$')
SEC = re.compile(r'^\s*\[([^\]]+)\]')


def parse(path):
    lines = open(path, encoding='utf-8', errors='surrogateescape').read().split('\n')
    sec, out = '', {}
    for i, l in enumerate(lines):
        m = SEC.match(l)
        if m:
            sec = m.group(1); continue
        m = KEY.match(l)
        if m and sec:
            out[(sec.lower(), m.group(2).strip().lower())] = (i, sec, m.group(2).strip(), m.group(4))
    return lines, out


def read_pairs(path):
    d = {}
    try:
        for l in open(path, encoding='utf-8'):
            l = l.strip()
            if not l or l.startswith('#') or '=' not in l or '.' not in l.split('=', 1)[0]:
                continue
            k, v = l.split('=', 1)
            s, o = k.rsplit('.', 1)   # plugin sections have a dot themselves: [Plugin.NoExcuse-FG]
            d[(s.strip().lower(), o.strip().lower())] = (s.strip(), o.strip(), v.strip())
    except OSError:
        pass
    return d


def write_pairs(path, d, header):
    with open(path, 'w', encoding='utf-8') as f:
        f.write(header)
        for _, (s, o, v) in sorted(d.items()):
            f.write(f'{s}.{o}={v}\n')


def same(a, b):
    return a.strip().lower() == b.strip().lower()


def main(a):
    cmd = a[0]
    if cmd == 'snapshot':
        _, cur = parse(a[1])
        write_pairs(a[2], {k: (v[1], v[2], v[3]) for k, v in cur.items()}, '# OptiScaler.ini as it was when the game started\n')
    elif cmd == 'save':
        ini, base, saved = a[1:4]
        _, cur = parse(ini)
        old = read_pairs(base)
        sv = read_pairs(saved)
        n = 0
        for k, (i, s, o, v) in cur.items():
            if k in old and not same(old[k][2], v):
                sv[k] = (s, o, v); n += 1
        if n:
            write_pairs(saved, sv, '# Changes you saved in OptiScaler\'s menu for this game (Section.Key=value). Edit or delete lines freely.\n')
        print(n)
    elif cmd == 'restore':
        ini, saved, base = a[1:4]
        lines, cur = parse(ini)
        sv, old = read_pairs(saved), read_pairs(base)
        n = 0
        # OptiScaler 0.9.4+ split FGType into FGInput + FGOutput; a FGType saved by an older menu would be dropped
        # (the key is gone) and the game would fall back to no frame generation. Carry it over to both new keys.
        for k, (s, o, v) in list(sv.items()):
            if k[1] == 'fgtype' and k not in cur:
                for new in ('fginput', 'fgoutput'):
                    if (k[0], new) in cur and (k[0], new) not in sv:
                        sv[(k[0], new)] = (s, cur[(k[0], new)][2], v)
        for k, (s, o, v) in sv.items():
            if k not in cur:
                continue
            i, _, ko, cv = cur[k]
            baseline = old[k][2] if k in old else 'auto'
            if same(cv, baseline) and not same(cv, v):
                m = KEY.match(lines[i])
                lines[i] = f'{m.group(1)}{m.group(2)}{m.group(3)}{v}'
                n += 1
        if n:
            open(ini, 'w', encoding='utf-8', errors='surrogateescape').write('\n'.join(lines))
        print(n)
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except (OSError, IndexError) as e:
        print(f'optiscaler-ini: {e}', file=sys.stderr); sys.exit(1)
