#!/usr/bin/env python3
"""lod2hex.py: DSP56000 .LOD (P: blocks) -> 512-word bootstrap hex ($readmemh), as Dsp_ExecBoot would feed the host port.
usage: lod2hex.py in.lod out.hex"""
import sys
mem = {}; blk = None; addr = 0
for line in open(sys.argv[1], errors='replace'):
    t = line.split()
    if not t: continue
    if t[0] == '_DATA': blk = t[1]; addr = int(t[2], 16); continue
    if t[0].startswith('_'): blk = None; continue
    if blk == 'P':
        for w in t: mem[addr] = int(w, 16); addr += 1
assert max(mem) < 512, 'program does not fit the 512-word bootstrap'
open(sys.argv[2], 'w').write('\n'.join('%06x' % mem.get(a, 0) for a in range(512)) + '\n')
print('P words', len(mem), 'max addr %x' % max(mem))
