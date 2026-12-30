"""transistors.py <cell> <input transition in s>: simulate a SKY130 cell with capacitances and with wires of placed nets."""
import re,sys,subprocess,pathlib,os
from math import log,exp,expm1,sqrt
P=os.environ['PDK_ROOT']+'/sky130A'
CELLS={'buf_1':('A',{},1),'buf_4':('A',{},1),'nand2_1':('A',{'B':1},-1),'nor3_1':('A',{'B':0,'C':0},-1),'a221oi_1':('A1',{'A2':1,'B1':0,'B2':0,'C1':0},-1)}
R,C=1.20565,0.172375e-15; PIN=2e-15; VDD=1.8
rows=[l.rstrip('\n').split('\t') for l in open('trees/sky130hd-jpeg')]
trees=[[(int(a),int(b),float(l)) for a,b,l in (x.split() for x in r if x)] for r in rows]
trees=[t for t in trees if t]; size=lambda t:sum(e[2] for e in t); trees.sort(key=size)
def near(L): return min((t for t in trees if len(t)<60),key=lambda t:abs(size(t)-L))
NETS=[near(L) for L in (40,100,200,400,800,1600,3000,4900)]
def graph(t):
    n=len(t)+1; own=[PIN]*n; own[0]=0; adj=[[] for _ in range(n)]
    for a,b,l in t: own[a]+=C*l/2; own[b]+=C*l/2; adj[a].append((b,max(R*l,1e-3))); adj[b].append((a,max(R*l,1e-3)))
    order=[0];par={0:None};res={0:0}
    for x in order:
        for y,r in adj[x]:
            if y not in par: par[y]=x;res[y]=r;order.append(y)
    dn=own[:]
    for x in reversed(order[1:]): dn[par[x]]+=dn[x]
    d={0:0}
    for x in order[1:]: d[x]=d[par[x]]+res[x]*dn[x]
    w=[own[x]*d[x] for x in range(n)]
    for x in reversed(order[1:]): w[par[x]]+=w[x]
    m={0:0}
    for x in order[1:]: m[x]=m[par[x]]+res[x]*w[x]
    s=sum(own[x]*m[x] for x in range(n)); f=w[0]
    return sum(own),f*f/s,s/f,d,own,par,res
G=[graph(t) for t in NETS]; far=[max(g[3],key=g[3].get) for g in G]
CAPS=[1e-15*x for x in (2,5,10,20,40,80,160,320,640,1000,1400)]
def deck(cell,slew):
    pin,ties,sign=CELLS[cell]; ports=next(l for l in open(P+'/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice') if l.lower().startswith(f'.subckt sky130_fd_sc_hd__{cell} ')).split()[2:]
    out='X' if 'X' in ports else 'Y'; ramp=slew/.6; W=60e-9
    o=[f'* {cell}',f'.lib {P}/libs.tech/ngspice/sky130.lib.spice tt',f'.include {P}/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice','.temp 25',f'vd vdd 0 {VDD}',f'vi in 0 pulse(0 {VDD} 1n {ramp} {ramp} {W} {2*W+10e-9})']
    def inst(i):
        c={'VGND':'0','VNB':'0','VPWR':'vdd','VPB':'vdd',pin:'in',out:f'o{i}',**{k:('vdd' if v else '0') for k,v in ties.items()}}
        o.append(f'x{i} '+' '.join(c[p] for p in ports)+f' sky130_fd_sc_hd__{cell}')
    probes=[]
    for i,c in enumerate(CAPS): inst(i); o.append(f'cl{i} o{i} 0 {c}'); probes.append((f'c{i}',f'o{i}'))
    for j,g in enumerate(G):
        i=100+j; inst(i); nm=lambda x: f'o{i}' if x==0 else f'n{i}_{x}'
        for x in range(len(g[4])):
            o.append(f'cn{i}_{x} {nm(x)} 0 {g[4][x]}')
            if g[5][x] is not None: o.append(f'rn{i}_{x} {nm(g[5][x])} {nm(x)} {g[6][x]}')
        probes+= [(f'd{j}',nm(0)),(f's{j}',nm(far[j]))]
    o+=['.option method=gear reltol=1e-4','.tran 5p 121n','.control','run']
    for p,node in probes:
        for e,ie in (('rise','fall'),('fall','rise')) if sign<0 else (('rise','rise'),('fall','fall')):
            a,b=(.2,.8) if e=='rise' else (.8,.2)
            o.append(f'meas tran {p}_{e}_d trig v(in) val={VDD/2} {ie}=1 targ v({node}) val={VDD/2} {e}=1'); o.append(f'meas tran {p}_{e}_t trig v({node}) val={a*VDD} {e}=1 targ v({node}) val={b*VDD} {e}=1')
    return '\n'.join(o+['quit','.endc','.end'])+'\n'
if __name__=='__main__':
    cell,slew=sys.argv[1],float(sys.argv[2]); n=f'{cell}-{slew}'; pathlib.Path(n+'.sp').write_text(deck(cell,slew))
    r=subprocess.run(['ngspice','-b',n+'.sp'],capture_output=True,text=True,timeout=570); pathlib.Path(n+'.out').write_text(r.stdout+r.stderr)
    print(n,len(re.findall(r'^\w+_(?:rise|fall)_[dt]\s*=',r.stdout,re.M)))
