# mkprog_rxw.py - BLI-67 DSP program for tb_dsp_soc +RXWAIT: 8 host words $000100+k, each after REP #24 NOP.
import sys; sys.path[:0] = ['/workspace/falcon_dsp_private/tools', '/workspace/falcon_dsp_private/tests']
from dsp56asm import *
from tests import halt
def prog(p):
    JMP(p, 0x40, clk=None)
    p.org(0x40)
    for k in range(8):
        REP(p, 24); NOP(p, clk=None)
        p.L('w%d' % k); JBIT(p, 'JCLR', 1, 'X', ('pp', 0xFFE9), p.at('w%d' % k))   # wait HTDE
        p.par(0, mem('X', ('imm', 0x100 + k), 'X0', 1), clk=None); MOVEPr(p, 0xFFEB, 'X0', True, clk=None)
    halt(p)
p = build(prog)
n = max(a for a in p.mem if a < 512) + 1
open('rxw_boot.hex', 'w').write('\n'.join('%06x' % p.mem.get(a, 0) for a in range(n)) + '\n')
print('words', n)
