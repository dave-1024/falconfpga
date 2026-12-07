# mkprog.py - DSP program for tb_dsp_soc. It needs the DSP assembler and test sources, which are not in this repository yet (the .hex files next to it are the results).
import sys; sys.path[:0] = ['/workspace/falcon_dsp_private/tools', '/workspace/falcon_dsp_private/tests']
from dsp56asm import *
from tests import _perq, halt
def prog(p):
    JMP(p, 0x40, clk=None)
    p.org(0x24); BIT(p, 'BSET', 3, 'X', ('pp', 0xFFE8)); NOP(p, clk=None)      # host command HV=$12: HF2 (fast IRQ)
    p.org(0x40)
    BIT(p, 'BSET', 2, 'X', ('pp', 0xFFE8))                                    # HCR HCIE: host command IRQ enable (UM 10.2.1.3)
    _perq(p, 0xFFFF, 0x0800); ANDI(p, 0xFC, 'MR', clk=None)                   # IPR HPL = level 1, unmask
    p.L('w1'); JBIT(p, 'JCLR', 0, 'X', ('pp', 0xFFE9), p.at('w1'))            # wait HRDF
    MOVEPr(p, 0xFFEB, 'X0', False, clk=None); BIT(p, 'BCHG', 0, 'X', ('reg', 'X0'))   # X0 = HRX ^ 1
    p.L('w2'); JBIT(p, 'JCLR', 1, 'X', ('pp', 0xFFE9), p.at('w2'))            # wait HTDE
    MOVEPr(p, 0xFFEB, 'X0', True, clk=None)                                   # HTX = X0 -> host RXDF -> HREQ (RREQ)
    p.L('w3'); JBIT(p, 'JCLR', 3, 'X', ('pp', 0xFFE9), p.at('w3'))            # wait HF0 (host saw the IRQ + word)
    # pass 23: DSP writes to the external 32Kx24 RAM (Port A, Q_FALLBACK strobes): BCR reset value $FFFF (15 waits),
    # then BCR = 0 (zero wait, as TOS sets it), then a zero-wait external read back and write. TB checks falcon_dsp.dram.
    # (before the SSI part: _perq uses X0, which carries the SSI RX word back to the host at the end)
    p.par(0, mem('Y', ('imm', 0xA5A501), 'Y0', 1)); p.par(0, mem('X', ('abs', 0x0400), 'Y0', 0))
    p.par(0, mem('Y', ('imm', 0x5A5A02), 'Y1', 1)); p.par(0, mem('Y', ('abs', 0x0500), 'Y1', 0))
    MOVEM(p, ('abs', 0x1000), 'Y0', 0, clk=None)
    _perq(p, 0xFFFE, 0x0000)                                                  # BCR = 0
    p.par(0, mem('Y', ('imm', 0x123403), 'Y0', 1)); p.par(0, mem('X', ('abs', 0x0401), 'Y0', 0))
    p.par(0, mem('Y', ('imm', 0x456704), 'Y1', 1)); p.par(0, mem('Y', ('abs', 0x0501), 'Y1', 0))
    MOVEM(p, ('abs', 0x1001), 'Y1', 0, clk=None)
    p.par(0, mem('X', ('abs', 0x0400), 'Y1', 1)); p.par(0, mem('Y', ('abs', 0x0502), 'Y1', 0))   # ext read back -> ext write
    _perq(p, 0xFFEC, 0x4100); _perq(p, 0xFFED, 0x3800); _perq(p, 0xFFE1, 0x01F8)   # SSI WL16 DC=1, RE TE MOD, pins
    for k, v in enumerate((0x111100, 0x222200, 0x333300, 0x444400, 0x555500, 0x666600)):
        p.L('t%d' % k); JBIT(p, 'JCLR', 6, 'X', ('pp', 0xFFEE), p.at('t%d' % k))   # wait TDE
        p.par(0, mem('X', ('imm', v), 'X1', 1)); MOVEPr(p, 0xFFEF, 'X1', True, clk=None)
    for k in range(3):                                                        # 3 RX words: the first ones can be
        p.L('r%d' % k); JBIT(p, 'JCLR', 7, 'X', ('pp', 0xFFEE), p.at('r%d' % k))   # slots from before TX had data
        MOVEPr(p, 0xFFEF, 'X0', False, clk=None)
    p.L('w4'); JBIT(p, 'JCLR', 1, 'X', ('pp', 0xFFE9), p.at('w4'))
    MOVEPr(p, 0xFFEB, 'X0', True, clk=None)                                   # an SSI RX word back to the host
    halt(p)
p = build(prog)
n = max(a for a in p.mem if a < 512) + 1
open('dsp_boot.hex', 'w').write('\n'.join('%06x' % p.mem.get(a, 0) for a in range(n)) + '\n')
print('words', n)
