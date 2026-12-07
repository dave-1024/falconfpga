# Hatari io trace (run3.out) -> replay events for tb_dsp_soc +REPLAY: 32-bit hex: type<<24 | data
# type 1 = host word write (24-bit), 3 = PSG reg14 write (data = value), 255 = end
import re,sys
lo=int(sys.argv[1]); hi=int(sys.argv[2]); out=sys.argv[3]
sel=None; cur=0; ev=[]
for n,l in enumerate(open('run3.out',errors='replace'),1):
    if n<lo: continue
    if n>hi: break
    m=re.match(r'IO (write|read)\.b \$ffff(8800|8802|a205|a206|a207) = \$([0-9a-f]+) pc=([0-9a-f]+)',l)
    if not m: continue
    rw,a,v,pc=m.groups(); v=int(v,16)
    if a=='8800' and rw=='write': sel=v
    elif a=='8802' and rw=='write' and sel==14: ev.append((3,v))
    elif a=='a205' and rw=='write': cur=v<<16
    elif a=='a206' and rw=='write': cur|=v<<8
    elif a=='a207' and rw=='write': cur|=v; ev.append((1,cur))
ev.append((255,0))
open(out,'w').write('\n'.join('%08x'%((t<<24)|d) for t,d in ev)+'\n')
print(len(ev),'events', sum(1 for t,d in ev if t==3),'psg', sum(1 for t,d in ev if t==1),'words')
