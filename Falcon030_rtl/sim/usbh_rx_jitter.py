#!/usr/bin/env python3
"""usbh_rx_jitter.py - DATA packets with random payload and moved edges, as stimulus for
tb_usbh_rx_replay.v (tick 100 ps), to measure what hdl/usbh/usbh_rx.v tolerates.

    usbh_rx_jitter.py N JITTER_PS SKEW_PS PPM STIM WANT [SEED] [ls|lshub]

N packets. Every edge is moved by a uniform random value in +-JITTER_PS, so the time between
two edges is off by up to twice that. D- changes SKEW_PS after D+ (before it if negative):
for that long the two lines agree, as they do while real lines cross. PPM is the error of the
device clock. "ls": low speed on the root port; "lshub": low-speed bit rate with full-speed
levels (behind a hub). WANT gets the packets in the format the testbench writes.
Run by run_usbh_rx_jitter.sh."""
import random, sys

n, jit, skew, ppm, stim, want = int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5], sys.argv[6]
random.seed(int(sys.argv[7]) if len(sys.argv) > 7 else 1)
mode = sys.argv[8] if len(sys.argv) > 8 else "fs"
BIT = (83333.333 if mode == "fs" else 666666.667) * (1 + ppm * 1e-6)
INV = mode == "ls"                 # low-speed levels: J is D- high


def crc16(data):
    c = 0xFFFF
    for b in data:
        for i in range(8):
            fb = ((b >> i) & 1) ^ (c >> 15)
            c = (c << 1) & 0xFFFF
            if fb:
                c ^= 0x8005
    c ^= 0xFFFF
    r = 0
    for i in range(16):
        r |= ((c >> (15 - i)) & 1) << i
    return [r & 0xFF, r >> 8]


ev = []                            # (time in ps, line, value)
t = 20 * BIT


def edge(t_nom, j):                # j: 1 = J
    tj = t_nom + random.uniform(-jit, jit)
    a, b = (tj, tj + skew) if skew >= 0 else (tj - skew, tj)
    ev.append((a, 'p', j ^ INV))
    ev.append((b, 'n', 1 - (j ^ INV)))


wf = open(want, "w")
for k in range(n):
    payload = [random.randrange(256) for _ in range(random.choice([4, 8, 8, 8, 16, 64] if mode == "fs" else [1, 4, 8, 8]))]
    pid = random.choice([0xC3, 0x4B])
    body = payload + crc16(payload)
    wf.write("%02x %d 1 %s\n" % (pid, len(body), "".join("%02x" % b for b in body)))
    bits, ones = [], 0
    for i, b in enumerate([0x80, pid] + body):
        for j in range(8):
            v = (b >> j) & 1
            bits.append(v)
            if i == 0:
                continue           # SYNC: not stuffed
            ones = ones + 1 if v else 0
            if ones == 6:
                bits.append(0)
                ones = 0
    lvl = 1
    for v in bits:
        if v == 0:
            lvl ^= 1
            edge(t, lvl)
        t += BIT
    tj = t + random.uniform(-jit, jit)                 # EOP: SE0 for two bits, then J
    ev.append((tj, 'p', 0)); ev.append((tj, 'n', 0))
    t += 2 * BIT
    ev.append((t, 'p', 1 ^ INV)); ev.append((t, 'n', 0 ^ INV))
    t += BIT * random.uniform(6, 14)
wf.close()
ev.sort()
dp, dn, last = 1 ^ INV, 0 ^ INV, 0
with open(stim, "w") as f:
    f.write("0 %d %d\n" % (dp, dn))
    for tt, w, v in ev:
        if w == 'p':
            dp = v
        else:
            dn = v
        ti = int(round(tt / 100))
        f.write("%d %d %d\n" % (ti - last, dp, dn))
        last = ti
    f.write("%d %d %d\n" % (int(20 * BIT / 100), dp, dn))
