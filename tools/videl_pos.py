#!/usr/bin/env python3
"""BLI-55 S27 (item b): picture position on the 640x480 HDMI output from the Videl border registers.

Model of falcon_videl_geom.v xsh/ysh. A monitor shows the area between the border-blank edges
(HBE..HBB, VBE..VBB); the picture sits HDB-HBE in from the left and VDB-VBE down from the top
(Hatari src/falcon/videl.c VIDEL_getScreenWidth/Height: left border = hdb - hbe, right = hbb - hde,
upper = vdb - vbe, lower = vbb - vde). The HDMI 640x480 output plays a monitor whose position
controls were set for TOS: the picture centre offset (left-right)/2, (upper-lower)/2 is taken
relative to the offset the TOS 4.04 tables give for that monitor and line length, so every TOS
mode stays centred, and a program that moves HDB/HDE or VDB/VDE moves the picture by the same
amount, as on a real monitor.
  dh2 = (HDBI - HBE) - (HBB - HDEI)    (HDBI/HDEI as videl_geom.py, TOS 4 vtg.c D1/D2)
  sh  = dh2 - ref_h   ref_h: VGA +6, RGB HHT>$100 -37 (60 Hz -36), RGB -16 (60 Hz -14)
  dv2 = (VDB - VBE) - (VBB - VDE)      (VC units: half-lines, lines with VMODE bit 1)
  sv  = dv2 - ref_v   ref_v: VGA 0, RGB VFT<$240 (60 Hz) +18, RGB 50 Hz -7
  |s| <= 1 -> 0;  VGA monitor with VFT < $300 or RGB with VFT >= $300 (wrong line rate): 0
  xsh = floor(sh * ppp * (hdbl?2:1) / 2)          HDMI columns
  ysh = floor(sv * (vdbl?2:1) / (2 * (il?1:2) * (ld?2:1)))   HDMI rows
Usage: videl_pos.py --emit FILE   (bench vectors for sim/video/tb_videl_pos.v)
"""
import sys, videl_geom as vg

def position(r, hdbl, vdbl, vmode=0):
    g = vg.geometry(r["mode"], r["hht"], r["hbe"], r["hdb"], r["hde"], r["vdb"], r["vde"], vmode)
    vga = bool(r["mode"] & 0x10); bpp = vg.bpp_of(r["mode"])
    ppp = 2 if (vga and (r["mode"] & 8) and bpp != 16) else 1
    dh2 = (g["hdbi"] - (r["hbe"] & 0x3ff)) - ((r["hbb"] & 0x3ff) - g["hdei"])
    p60 = (r["vft"] & 0x7ff) < 0x240
    sh = dh2 - (6 if vga else ((-36 if p60 else -37) if (r["hht"] & 0x3ff) > 0x100 else (-14 if p60 else -16)))
    dv2 = ((r["vdb"] & 0x7ff) - (r["vbe"] & 0x7ff)) - ((r["vbb"] & 0x7ff) - (r["vde"] & 0x7ff))
    sv = dv2 - (0 if vga else (18 if (r["vft"] & 0x7ff) < 0x240 else -7))
    if -1 <= sh <= 1: sh = 0
    if vga != ((r["vft"] & 0x7ff) >= 0x300): sh = sv = 0   # timing for the other monitor: not modelled
    if -1 <= sv <= 1: sv = 0
    xsh = (sh * ppp * (2 if hdbl else 1)) >> 1
    il = bool(vmode & 2); ld = bool(vmode & 1)
    ysh = (sv * (2 if vdbl else 1)) >> (1 + (0 if il else 1) + (1 if ld else 0))
    return g, xsh, ysh

def dbl(g, vmode):
    hdbl = 0 < g["width"] < 512
    vdbl = bool(vmode & 1) or (0 < g["height"] <= 240)
    return int(hdbl), int(vdbl)

PAL = dict(vft=0x271, vbb=0x265, vbe=0x02f)
CUSTOM = [  # name, registers (TOS 4.04 PAL / VGA border+sync values kept, display window changed)
    dict(name="rgb_ovs416_4bpp", mode=0x22, hht=0xfe, hbb=0xcb, hbe=0x27, hdb=0x2ec, hde=0xad, vdb=0x033, vde=0x25b, **PAL),
    dict(name="rgb_offc320_r16d10", mode=0x22, hht=0xfe, hbb=0xcb, hbe=0x27, hdb=0x01c, hde=0x07d, vdb=0x07f+20, vde=0x20f+20, **PAL),
    dict(name="rgb_ovs8_left", mode=0x23, hht=0xfe, hbb=0xcb, hbe=0x27, hdb=0x2ec, hde=0x08d, vdb=0x040, vde=0x250, **PAL),
    dict(name="vga_ovs704x496", mode=0x1b, hht=0xc6, hbb=0x8d, hbe=0x15, hdb=0x29b, hde=0x94, vft=0x419, vbb=0x3ff, vbe=0x3f, vdb=0x2f, vde=0x40f),
    dict(name="vga_offc640_l12u20", mode=0x1b, hht=0xc6, hbb=0x8d, hbe=0x15, hdb=0x2ab-6, hde=0x84-6, vft=0x419, vbb=0x3ff, vbe=0x3f, vdb=0x3f-40, vde=0x3ff-40),
    dict(name="vga_ovs_tc", mode=0x1c, hht=0x18e, hbb=0x11d, hbe=0x2d, hdb=0x3f0, hde=0x129, vft=0x419, vbb=0x3ff, vbe=0x3f, vdb=0x2f, vde=0x40f),
    dict(name="vgatiming_on_rgb", mode=0x0a, hht=0xc6, hbb=0x8d, hbe=0x15, hdb=0x2a3, hde=0x7c, vft=0x419, vbb=0x3ff, vbe=0x3f, vdb=0x3f, vde=0x3ff),
    dict(name="rgb_ovs384_l16", mode=0x22, hht=0xfe, hbb=0xcb, hbe=0x27, hdb=0x2dc, hde=0x07d, vdb=0x057, vde=0x237, **PAL),
]

def rows():
    out = []
    for r in vg.read_tables(vg.TABLES):
        out.append(dict(r, name="%s_%03x" % (r["tbl"], r["mode"])))
    out += CUSTOM
    return out

if __name__ == "__main__":
    lines = []
    for r in rows():
        vm = 0
        g, xsh, ysh = position(r, *dbl(vg.geometry(r["mode"], r["hht"], r["hbe"], r["hdb"], r["hde"], r["vdb"], r["vde"], vm), vm), vm)
        hd, vd = dbl(g, vm)
        f = [r["mode"], r["hht"], r["hbb"], r["hbe"], r["hdb"], r["hde"], r.get("vft", 0x271), r["vbb"], r["vbe"], r["vdb"], r["vde"], vm, hd, vd, xsh & 0xfff, ysh & 0xfff]
        lines.append(" ".join("%04x" % v for v in f) + "  // %s %s w%d h%d x%+d y%+d" % (r["name"], g["cls"], g["width"], g["height"], xsh, ysh))
        if "--list" in sys.argv: print(lines[-1])
    if "--emit" in sys.argv:
        open(sys.argv[sys.argv.index("--emit") + 1], "w").write("\n".join(lines) + "\n")
