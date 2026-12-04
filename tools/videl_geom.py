#!/usr/bin/env python3
"""BLI-55: VIDEL picture geometry model (screenmodes1).

Works out the visible picture width/height from the Videl timing registers, the same way the
planned falcon_videl_geom.v does. Two shifter paths:

  falcon  Falcon-shifter modes: width from the H counter vs HDB/HDE, reversing the pipeline
          delays D1/D2 of TOS 4 bios/vtg.c (dovtg). HDB bit 9 (0x200) = display starts in the
          previous line.
            L    = HHT + 2                         (counter ticks per line)
            HDBI = (HDB & 0x3ff) - (L + 512 if HDB bit 9 else 0) + D1[idx] + 1
            HDEI = HDE + D2[idx];  if HDEI <= HDBI: HDEI += L
            width = (HHT + HDEI - HDBI) * ppp
            ppp  = 2 for VGA 80-column except VGA 80-column true colour, else 1
            idx  = (VGA ? 0x10 : 0) | (80col ? 0x08 : 0) | bpp_code
          h-offset (left border, in counter ticks) = HDBI - HBE

  st      ST-shifter path: all 2bpp modes, and ST-compat (mode bit 7) modes that use the STE
          hardware timing (HHT $3E TV/RGB, $17 VGA, $1A ST high mono). Decision (David): the
          geometry stays exactly as the current RTL does it: fixed 320 (40-column) / 640
          (80-column) pixels, borders from the existing fixed timing. ST-compat 1bpp modes on a
          colour monitor use Falcon-computed registers (TOS 4 vtg.c note) and are 'falcon'.

  height  (VDE - VDB) >> (0 if VMODE bit 1 interlace else 1) >> (1 if VMODE bit 0 else 0),
          as videl_regs.v / EmuTOS get_videl_height. The EmuTOS init tables hold no VMODE, so the
          self-test uses VMODE = 0.

Usage: videl_geom.py [--tables FILE] [--list] [--selftest] [--emit-vh FILE]
"""
import argparse, os, re, sys

# TOS 4 bios/vtg.c D1TAB / D2TAB (lines 297-355), index = (VGA<<4)|(80col<<3)|bpp_code
D1 = [161, 25, 67, 51, 33, 0, 0, 0,  177, 23, 83, 67, 47, 0, 0, 0,
      177, 17, 84, 68, 50, 0, 0, 0,  107, 22, 59, 51, 46, 0, 0, 0]
D2 = [ 80, 19, 37, 21,  3, 0, 0, 0,  131,  9, 37, 21,  1, 0, 0, 0,
      128, 11, 38, 22,  0, 0, 0, 0,   65, 10, 21, 13,  8, 0, 0, 0]

HERE = os.path.dirname(os.path.abspath(__file__))
TABLES = os.path.join(HERE, "emutos_videl_tables.txt")

# One BlowUP-style overscan set (synthetic): PAL RGB 40-column 16 colours, Falcon shifter,
# HDB/HDE moved out to give 416 x 276. Expected values from this model.
BLOWUP = dict(name="blowup416", mode=0x0022, hht=0x0FE, hbb=0x0CB, hbe=0x027, hdb=0x2EC,
              hde=0x0AD, vdb=0x033, vde=0x25B, vmode=0)


def bpp_of(mode):
    return {0: 1, 1: 2, 2: 4, 3: 8, 4: 16}.get(mode & 7, 0)


def classify(mode, hht):
    """'st' = ST-shifter path, 'falcon' = Falcon-shifter path."""
    if (mode & 7) == 1:                      # all 2bpp modes (TOS: STE hardware)
        return "st"
    if hht in (0x3E, 0x17, 0x1A):   # STE timing (S11: TOS only loads it for ST-compat; bit 7 not needed)
        return "st"
    return "falcon"


def geometry(mode, hht, hbe, hdb, hde, vdb, vde, vmode=0):
    vga, c80 = bool(mode & 0x10), bool(mode & 0x08)
    bpp = bpp_of(mode)
    cls = classify(mode, hht)
    L = hht + 2
    idx = ((0x10 if vga else 0) | 0x08 | 1) if bpp == 2 else (mode & 0x1F)
    hdbi = (hdb & 0x3FF) - ((L + 512) if (hdb & 0x200) else 0) + D1[idx] + 1
    hdei = hde + D2[idx]
    if hdei <= hdbi:
        hdei += L
    ticks = hht + (hdei - hdbi)
    ppp = 2 if (vga and c80 and bpp != 16) else 1
    hoff = hdbi - hbe
    if cls == "st":
        width = 640 if c80 else 320          # current RTL ST-shifter widths
    else:
        width = ticks * ppp
    h = vde - vdb if vde > vdb else 0
    h >>= 0 if (vmode & 2) else 1
    h >>= 1 if (vmode & 1) else 0
    return dict(width=width, height=h, hoff=hoff, cls=cls, hdbi=hdbi, hdei=hdei, ticks=ticks)


def expected_nominal(mode):
    """Width/height a Vsetmode mode word asks for (EmuTOS: width = VWRAP*16/bpp, overscan x1.2)."""
    bpp = bpp_of(mode)
    vga, c80, ov = bool(mode & 0x10), bool(mode & 0x08), bool(mode & 0x40)
    w = (640 if c80 else 320)
    if ov and not vga:
        w = w * 6 // 5
    return w


def read_tables(path):
    rows, tbl = [], None
    for line in open(path):
        if line.startswith("=="):
            tbl = line.split()[1]
            continue
        v = [int(x, 16) for x in re.findall(r"0x[0-9a-fA-F]+", line)]
        if len(v) >= 13:
            rows.append(dict(tbl=tbl, mode=v[0], hht=v[1], hbb=v[2], hbe=v[3], hdb=v[4], hde=v[5],
                             hss=v[6], vft=v[7], vbb=v[8], vbe=v[9], vdb=v[10], vde=v[11], vss=v[12]))
    return rows


def expected_height(r):
    # EmuTOS init tables carry no VMODE: VDE-VDB is in half-lines.
    return (r["vde"] - r["vdb"]) >> 1


def evaluate(rows):
    out = []
    for r in rows:
        g = geometry(r["mode"], r["hht"], r["hbe"], r["hdb"], r["hde"], r["vdb"], r["vde"])
        ew = expected_nominal(r["mode"])
        if g["cls"] == "st":                 # current RTL: fixed ST widths, no ST overscan
            ew = 640 if (r["mode"] & 0x08) else 320
        eh = expected_height(r)
        # 'st' rows: checked against the current RTL's fixed ST widths (320/640), which is what
        # expected_nominal gives without the overscan factor; overscan ST rows keep RTL 320/640.
        ok = (g["width"] == ew) and (g["height"] == eh)
        out.append((r, g, ew, eh, ok))
    return out


def blowup_row():
    b = BLOWUP
    g = geometry(b["mode"], b["hht"], b["hbe"], b["hdb"], b["hde"], b["vdb"], b["vde"], b["vmode"])
    return b, g


def emit_mem(path, res):
    """Bench vectors, one line per row, 12 hex fields:
    mode hht hbb hbe hdb hde vdb vde vmode  exp_width exp_height exp_hoff
    exp_hoff is 12-bit two's complement. exp_st is derived by the bench from the same rule, and is
    also written as a trailing comment (st/falcon)."""
    b, bg = blowup_row()
    allrows = []
    for r, g, ew, eh, ok in res:
        allrows.append((r["mode"], r["hht"], r["hbb"], r["hbe"], r["hdb"], r["hde"], r["vdb"], r["vde"], 0,
                        g["width"], g["height"], g["hoff"], g["cls"], "%s %04x" % (r["tbl"], r["mode"])))
    allrows.append((b["mode"], b["hht"], b["hbb"], b["hbe"], b["hdb"], b["hde"], b["vdb"], b["vde"], b["vmode"],
                    bg["width"], bg["height"], bg["hoff"], bg["cls"], b["name"]))
    lines = ["// generated by tools/videl_geom.py --emit-mem; do not edit",
             "// mode hht hbb hbe hdb hde vdb vde vmode exp_width exp_height exp_hoff(12-bit signed)"]
    for a in allrows:
        *f, cls, name = a
        lines.append(" ".join("%04x" % (x & 0xFFFF) for x in f) + "  // %s %s" % (name, cls))
    open(path, "w").write("\n".join(lines) + "\n")
    return len(allrows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tables", default=TABLES)
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--emit-mem", metavar="FILE")
    a = ap.parse_args()
    rows = read_tables(a.tables)
    res = evaluate(rows)
    stats = {}
    if a.list:
        print("%-5s %-4s %-6s %-4s %5s %6s %5s %6s %6s" % ("tbl", "mode", "class", "res", "width", "exp_w", "hgt", "exp_h", "hoff"))
    for r, g, ew, eh, ok in res:
        s = stats.setdefault(g["cls"], [0, 0])
        s[0] += ok
        s[1] += 1
        if a.list:
            print("%-5s %04x %-6s %-4s %5d %6d %5d %6d %6d" % (r["tbl"], r["mode"], g["cls"], "OK" if ok else "FAIL",
                                                           g["width"], ew, g["height"], eh, g["hoff"]))
    b, bg = blowup_row()
    for k in sorted(stats):
        print("%-6s %d/%d OK" % (k, stats[k][0], stats[k][1]))
    tot = sum(s[0] for s in stats.values()), sum(s[1] for s in stats.values())
    print("total  %d/%d OK; rows=%d" % (tot[0], tot[1], len(rows)))
    print("blowup %s: class=%s width=%d height=%d hoff=%d" % (b["name"], bg["cls"], bg["width"], bg["height"], bg["hoff"]))
    if a.emit_mem:
        n = emit_mem(a.emit_mem, res)
        print("wrote %s (%d vectors)" % (a.emit_mem, n))
    if a.selftest:
        if len(rows) != 141 or tot[0] != tot[1]:
            print("SELFTEST FAIL")
            return 1
        print("SELFTEST PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
