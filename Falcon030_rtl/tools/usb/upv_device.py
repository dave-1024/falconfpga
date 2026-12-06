#!/usr/bin/env python3
"""upv_device.py - take a device's descriptors and reports out of a USB Packet Viewer capture,
as a text file for the helper's host-stack test (helper/test/usbh_emu.c).

  upv_device.py CAPTURE.pcapng -o DEVICE.txt [--reports N]

Lines (bytes in hex):
  speed low|full
  dd  <device descriptor>
  cfg <configuration descriptor, whole>
  str <index> <string descriptor>              the longest answer seen for each index
  rd  <interface> <HID report descriptor>
  in  <endpoint number> <report>               interrupt IN data, in the order recorded (first N per endpoint,
                                               without reports that repeat the one before)
What the capture does not hold is not made up: a request for it gets a STALL in the test.
"""
import sys, argparse, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from upv_script import transactions


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('file')
    ap.add_argument('-o', '--out', required=True)
    ap.add_argument('--reports', type=int, default=120)
    a = ap.parse_args()
    speed, tr = transactions(a.file)
    dd = cfg = b''
    strs, rds, ins = {}, {}, {}
    setup, data = None, b''

    def close():
        nonlocal dd, cfg
        if setup is None or len(setup) != 8:
            return
        rt, req, vl, vh, il = setup[0], setup[1], setup[2], setup[3], setup[4]
        if req != 6 or not data:
            return
        if rt == 0x80 and vh == 1 and len(data) > len(dd):
            dd = data
        elif rt == 0x80 and vh == 2 and len(data) > len(cfg):
            cfg = data
        elif rt == 0x80 and vh == 3 and len(data) > len(strs.get(vl, b'')):
            strs[vl] = data
        elif rt == 0x81 and vh == 0x22 and len(data) > len(rds.get(il, b'')):
            rds[il] = data

    for t in tr:
        f = t.split()
        if f[0] == 'S':
            close()
            setup, data = bytes(int(x, 16) for x in f[5:5 + int(f[4])]), b''
        elif f[0] == 'I' and f[3] == 'D':
            payload = bytes(int(x, 16) for x in f[6:6 + int(f[5])])
            if f[2] == '0':
                data += payload
            else:
                lst = ins.setdefault(int(f[2]), [])
                # a report that only repeats the one before it (a keyboard's idle rate) is left out
                if len(lst) < a.reports and (not lst or lst[-1] != payload):
                    lst.append(payload)
    close()
    h = lambda b: ' '.join('%02x' % x for x in b)
    with open(a.out, 'w') as o:
        o.write('# %s\n' % os.path.basename(a.file))
        o.write('speed %s\n' % ('low' if 'low' in (speed or '') else 'full'))
        o.write('dd %s\ncfg %s\n' % (h(dd), h(cfg)))
        for i in sorted(strs):
            o.write('str %d %s\n' % (i, h(strs[i])))
        for i in sorted(rds):
            o.write('rd %d %s\n' % (i, h(rds[i])))
        for e in sorted(ins):
            for r in ins[e]:
                o.write('in %d %s\n' % (e, h(r)))
    sys.stderr.write('%s: %s speed, device %d, config %d bytes, %d string(s), report descriptors %s, reports %s\n' % (
        os.path.basename(a.out), 'low' if 'low' in (speed or '') else 'full', len(dd), len(cfg), len(strs),
        {i: len(rds[i]) for i in sorted(rds)}, {e: len(ins[e]) for e in sorted(ins)}))


if __name__ == '__main__':
    main()
