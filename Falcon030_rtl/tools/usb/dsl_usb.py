#!/usr/bin/env python3
"""dsl_usb.py - decode USB low/full-speed packets from a DSLogic recording of D+ and D-.

Input: a raw capture of the DSLogic MCP server (NAME.bin + NAME.bin.json, format
"dslogic-cross-v1"), first listed channel = D+, second = D-.

  dsl_usb.py NAME.bin                    print a summary and the first packets
  dsl_usb.py NAME.bin --packets OUT.txt  write every packet, one per line: "<pid hex> <len> <crc> <payload hex>"
                                         (crc: 1 good, 0 bad, - none; len/payload: bytes after the PID,
                                         CRC included). This is what sim/usbh/tb_usbh_rx_replay.v must log.
  dsl_usb.py NAME.bin --stim OUT.txt     write the line as stimulus for the same testbench: one line per
                                         change, "<ticks since the last change> <dp> <dn>", ticks = samples.
                                         Quiet gaps longer than --maxgap seconds (default 200e-6) are cut to
                                         that length: the receiver only needs the edges.
  --speed low|full                       default: from the idle level (D+ high = full, D- high = low)

Needs numpy:  uv run --with numpy python dsl_usb.py ...
"""
import sys, json, argparse
import numpy as np

PIDS = {0x1: 'OUT', 0x9: 'IN', 0x5: 'SOF', 0xD: 'SETUP', 0x3: 'DATA0', 0xB: 'DATA1', 0x7: 'DATA2',
        0xF: 'MDATA', 0x2: 'ACK', 0xA: 'NAK', 0xE: 'STALL', 0x6: 'NYET', 0xC: 'PRE', 0x8: 'SPLIT', 0x4: 'PING'}


def load_edges(path):
    meta = json.load(open(path + '.json'))
    n = len(meta['channels'])
    w = np.fromfile(path, dtype='<u8').reshape(-1, n)
    chans = []
    for j in range(2):
        bits = np.unpackbits(w[:, j].copy().view(np.uint8), bitorder='little')
        e = np.flatnonzero(bits[1:] != bits[:-1]) + 1
        chans.append((int(bits[0]), e))
        del bits
    return meta, chans, w.shape[0] * 64


def line_states(chans):
    """merged change list: positions (samples) and state after each (bit0 = D+, bit1 = D-)"""
    (p0, ep), (n0, en) = chans
    pos = np.union1d(ep, en)
    dp = (np.searchsorted(ep, pos, side='right') + p0) & 1
    dn = (np.searchsorted(en, pos, side='right') + n0) & 1
    return pos, (dp | (dn << 1)).astype(np.uint8), p0 | (n0 << 1)


def crc16(data):
    c = 0xFFFF
    for b in data:
        for i in range(8):
            fb = ((b >> i) & 1) ^ (c >> 15)
            c = ((c << 1) & 0xFFFF) ^ (0x8005 if fb else 0)
    return c


def crc5(v11):
    c = 0x1F
    for i in range(11):
        fb = ((v11 >> i) & 1) ^ (c >> 4)
        c = ((c << 1) & 0x1F) ^ (0x05 if fb else 0)
    return c


def decode(pos, st, st0, total, T, full):
    """returns packets: dict(t = start sample, pid, data (bytes after PID), crc ('1','0','-'), err)"""
    J, K = (1, 2) if full else (2, 1)
    # segments (start, state), glitches shorter than T/3 dropped (D+/D- skew at a crossover)
    segs = []
    last_s, last_p = st0, 0
    P = pos.tolist(); S = st.tolist()
    P.append(total)
    cur_state, cur_start = st0, 0
    for i in range(len(S)):
        length = P[i + 1] - P[i]
        if length < T / 3:
            continue                      # glitch: the earlier state goes on
        if S[i] != cur_state:
            segs.append((cur_start, P[i], cur_state))
            cur_state, cur_start = S[i], P[i]
    segs.append((cur_start, total, cur_state))
    pkts = []
    events = {'keepalive': 0, 'reset': 0}
    i = 0
    n = len(segs)
    while i < n:
        s0, s1, state = segs[i]
        if state == 0:                    # SE0 outside a packet: keep-alive or reset
            if s1 - s0 > 2.5e-3 * T * (12e6 if full else 1.5e6) * 1.0:
                events['reset'] += 1
            else:
                events['keepalive'] += 1
            i += 1
            continue
        if state != K or i == 0 or segs[i - 1][2] != J:
            i += 1
            continue
        # start of packet: J -> K
        start = s0
        bits = []
        err = ''
        ones = 0
        j = i
        while j < n:
            a, b, sj = segs[j]
            if sj == 0:
                break
            if sj == 3:
                err = 'SE1'; break
            run = int(round((b - a) / T))
            if run < 1:
                run = 1
            if run > 7:
                err = 'stuff' if j + 1 < n and segs[j + 1][2] != 0 else err
                # the last J/K run before the EOP may be long only if the packet is broken
                run = 7
            # NRZI: a transition is 0, no transition is 1; drop the stuffed 0 after six 1s
            if ones == 6:
                ones = 0                  # this transition is the stuff bit
            else:
                bits.append(0); ones = 0
            for _ in range(run - 1):
                bits.append(1); ones += 1
                if ones > 6:
                    err = 'stuff'
            j += 1
        # EOP
        if j >= n or segs[j][2] != 0:
            err = err or 'noeop'
        i = j + 1
        # dribble: the level before SE0 may add a part of a bit; cut to whole bytes after SYNC
        try:
            k = bits.index(1)             # end of SYNC (KJKJKJKK -> 0000 0001)
        except ValueError:
            continue
        payload = bits[k + 1:]
        nb = len(payload) // 8
        if nb == 0:
            continue
        by = bytes(sum(payload[8 * q + r] << r for r in range(8)) for q in range(nb))
        pid = by[0]
        if (pid & 0xF) != ((~pid >> 4) & 0xF):
            err = err or 'pid'
        data = by[1:]
        t = pid & 3
        crc = '-'
        if t == 3:                        # data packet
            crc = '1' if len(data) >= 2 and crc16(data) == 0x800D else '0'
        elif t == 1 and (pid & 0xF) != 0xC:   # token (not PRE)
            if len(data) == 2:
                v = data[0] | (data[1] << 8)
                crc = '1' if crc5(v & 0x7FF) ^ 0x1F == _rev5(v >> 11) else '0'
            else:
                crc = '0'
        pkts.append(dict(t=start, pid=pid, data=data, crc=crc, err=err, sync=k + 1))
    return pkts, events


def _rev5(x):
    return int('{:05b}'.format(x)[::-1], 2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('file')
    ap.add_argument('--speed', choices=['low', 'full'])
    ap.add_argument('--packets')
    ap.add_argument('--stim')
    ap.add_argument('--maxgap', type=float, default=200e-6)
    ap.add_argument('--show', type=int, default=40)
    a = ap.parse_args()
    meta, chans, total = load_edges(a.file)
    fs = meta['samplerate_hz']
    pos, st, st0 = line_states(chans)
    if a.speed:
        full = a.speed == 'full'
    else:                                 # idle level: the state held longest
        d = np.diff(np.append(pos, total))
        held = [int(d[st == s].sum()) for s in range(4)]
        full = held[1] > held[2]
    T = fs / (12e6 if full else 1.5e6)
    pkts, ev = decode(pos, st, st0, total, T, full)
    cnt = {}
    for p in pkts:
        name = PIDS.get(p['pid'] & 0xF, '?%02x' % p['pid']) if not p['err'] or p['err'] != 'pid' else 'badpid'
        cnt[name] = cnt.get(name, 0) + 1
    bad = [p for p in pkts if p['crc'] == '0' or p['err']]
    print('%s: %d Hz, %s speed, %d line changes, %d packets, %d with errors, keep-alives %d, resets %d' % (
        a.file.split('/')[-1], fs, 'full' if full else 'low', len(pos), len(pkts), len(bad), ev['keepalive'], ev['reset']))
    print('  ' + ', '.join('%s %d' % kv for kv in sorted(cnt.items(), key=lambda kv: -kv[1])))
    for p in bad[:10]:
        print('  error at %.6f s: pid %02x len %d crc %s %s %s' % (p['t'] / fs, p['pid'], len(p['data']), p['crc'], p['err'], p['data'].hex()))
    shown = 0
    for p in pkts:
        if shown >= a.show:
            break
        if (p['pid'] & 0xF) in (0x5,) or ((p['pid'] & 0xF) in (0x9, 0xA) and shown > 8 and len(p['data']) <= 2):
            continue
        print('  %10.6f %-6s %s crc=%s %s' % (p['t'] / fs, PIDS.get(p['pid'] & 0xF, '?'), p['data'].hex(), p['crc'], p['err']))
        shown += 1
    if a.packets:
        with open(a.packets, 'w') as f:
            for p in pkts:
                f.write('%02x %d %s %s\n' % (p['pid'], len(p['data']), p['crc'], p['data'].hex() or '-'))
    if a.stim:
        maxgap = int(a.maxgap * fs)
        with open(a.stim, 'w') as f:
            f.write('%d %d %d\n' % (0, st0 & 1, st0 >> 1))
            last = 0
            for p, s in zip(pos.tolist(), st.tolist()):
                f.write('%d %d %d\n' % (min(p - last, maxgap), s & 1, s >> 1))
                last = p
        print('  stimulus: %s (%d changes, tick %.3f ns)' % (a.stim, len(pos), 1e9 / fs))


if __name__ == '__main__':
    main()
