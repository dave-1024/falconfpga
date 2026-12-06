#!/usr/bin/env python3
"""upv_script.py - turn a USB Packet Viewer capture (PcapNG) into a transaction script
for sim/tb_usbh_sie.v: what the host asked and what the device answered, in order.

  upv_script.py CAPTURE.pcapng [-o OUT.txt] [--max N] [--run R]

One transaction per line (numbers decimal, payload bytes hex):
  S <addr> <ep> <data1> <n> <b0 .. bn-1> <resp>     SETUP + host data;  resp A ACK, N NAK, S STALL, T none
  O <addr> <ep> <data1> <n> <b0 .. bn-1> <resp>     OUT + host data
  I <addr> <ep> <resp> <data1> <n> <b0 .. bn-1>     IN; resp D data (ACKed by the host), N NAK, S STALL, T none
The testbench also knows two answers no capture holds: C (data with a bad CRC16) and B (70 bytes).

The script starts at the first SETUP to address 0 (the enumeration), if there is one. Polls
without data (NAK or no answer) are kept only --run times (default 3) per endpoint between two
transactions that carried something; --max stops after N lines. SOF, and packets that are not
part of a transaction, are skipped.
"""
import sys, struct, argparse


def packets(path):
    f = open(path, 'rb').read()
    o = 0
    ifs = []
    while o + 12 <= len(f):
        bt, bl = struct.unpack_from('<II', f, o)
        if bl < 12:
            break
        body = f[o + 8:o + bl - 4]
        if bt == 1:
            name = ''
            p = 8
            while p + 4 <= len(body):
                code, ln = struct.unpack_from('<HH', body, p)
                if code == 0:
                    break
                if code == 2:
                    name = body[p + 4:p + 4 + ln].decode('ascii', 'replace')
                p += 4 + ((ln + 3) & ~3)
            ifs.append(name)
        elif bt == 6:
            ifid, th, tl, cl, ol = struct.unpack_from('<IIIII', body, 0)
            name = ifs[ifid] if ifid < len(ifs) else ''
            if name.startswith('usb'):
                yield name, ((th << 32) | tl), body[20:20 + cl]
        o += bl


def transactions(path):
    speed = None
    cur = None          # [kind, addr, ep, data pid, payload, handshake]
    out = []

    def flush():
        nonlocal cur
        if cur is None:
            return
        kind, addr, ep, dpid, payload, hs = cur
        cur = None
        if kind in 'SO':
            if dpid is None:
                return                                      # token without data: not a transaction
            out.append('%s %d %d %d %d %s%s' % (kind, addr, ep, 1 if dpid == 0x4B else 0, len(payload),
                       ''.join('%02x ' % b for b in payload), {0xD2: 'A', 0x5A: 'N', 0x1E: 'S'}.get(hs, 'T')))
        else:
            if dpid is not None:
                if hs != 0xD2:
                    return                                  # data the host did not ACK: leave it out
                out.append('I %d %d D %d %d %s' % (addr, ep, 1 if dpid == 0x4B else 0, len(payload),
                           ' '.join('%02x' % b for b in payload)))
            else:
                out.append('I %d %d %s 0 0' % (addr, ep, {0x5A: 'N', 0x1E: 'S'}.get(hs, 'T')))

    for name, ts, p in packets(path):
        speed = speed or name
        if not p:
            continue
        pid = p[0]
        if (pid & 0xF) != ((~pid >> 4) & 0xF):
            continue
        if pid in (0x2D, 0xE1, 0x69) and len(p) == 3:
            flush()
            v = p[1] | (p[2] << 8)
            cur = [{0x2D: 'S', 0xE1: 'O', 0x69: 'I'}[pid], v & 0x7F, (v >> 7) & 0xF, None, b'', None]
        elif pid in (0xC3, 0x4B) and cur is not None and cur[3] is None and len(p) >= 3:
            cur[3] = pid
            cur[4] = p[1:-2]
        elif pid in (0xD2, 0x5A, 0x1E) and cur is not None:
            cur[5] = pid
            flush()
        elif pid == 0xA5:
            pass
    flush()
    return speed, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('file')
    ap.add_argument('-o', '--out')
    ap.add_argument('--max', type=int, default=0)
    ap.add_argument('--run', type=int, default=3)
    a = ap.parse_args()
    speed, tr = transactions(a.file)
    total = len(tr)
    for i, t in enumerate(tr):                  # start at the enumeration, if the capture has one
        if t.startswith('S 0 0 '):
            tr = tr[i:]
            break
    res = []
    seen = {}                                   # polls without data since the last line that carried something
    for t in tr:
        quiet = t.startswith('I ') and t.split()[3] in 'NT'
        if quiet:
            seen[t] = seen.get(t, 0) + 1
            if seen[t] > a.run:
                continue
        else:
            seen = {}
        res.append(t)
        if a.max and len(res) >= a.max:
            break
    head = '# %s (%s), %d of %d transactions\n' % (a.file.split('/')[-1], speed, len(res), total)
    text = head + '\n'.join(res) + '\n'
    if a.out:
        open(a.out, 'w').write(text)
        sys.stderr.write(head)
    else:
        sys.stdout.write(text)


if __name__ == '__main__':
    main()
