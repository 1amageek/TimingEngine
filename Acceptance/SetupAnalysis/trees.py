"""trees.py key: write edges of a spanning tree over the placed terminals of each net, in the order of nets/key."""
import sys,re,pathlib
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parent)); import cells as abstracts
k=sys.argv[1]; cells=abstracts.masters(sorted(pathlib.Path('lef').glob('*.lef')))
text=pathlib.Path(f'placed/{k}.def').read_text(); T=abstracts.TURN
section=lambda name: re.search(rf"^\s*{name} \d+ ;(.*?)^\s*END {name}",text,re.M|re.S)[1].split(";")
un=lambda s:s.replace('\\','')
unit=int(re.search(r'UNITS DISTANCE MICRONS (\d+)',text)[1])
where={};port={}
for s in section("COMPONENTS"):
    t=s.split(); p=re.search(r"\+ (?:PLACED|FIXED) \( (-?\d+) (-?\d+) \) (\w+)",s)
    if p: where[un(t[1])]=(t[2],int(p[1]),int(p[2]),p[3])
for s in section("PINS"):
    t=s.split(); p=re.search(r"\+ (?:PLACED|FIXED) \( (-?\d+) (-?\d+) \)",s)
    if p: port[un(t[1])]=(int(p[1]),int(p[2]))
ports=[];insts=[];missing=0;out=[]
for l in open(f'nets/{k}'):
    f=l.rstrip('\n').split('\t')
    if f[0]=='P': ports.append(un(f[1]))
    elif f[0]=='I': insts.append(un(f[1]))
    elif f[0]=='N':
        pts=[]
        for t in f[2:]:
            g=t.split(' ')
            if g[0]=='P': q=port.get(ports[int(g[1])])
            else:
                c=where.get(insts[int(g[1])]); q=None
                if c:
                    w,h,pins=cells[c[0]]; dx,dy=T[c[3]](*pins[g[2]],w,h); q=(c[1]+dx*unit/1000,c[2]+dy*unit/1000)
            if q is None: missing+=1; q=pts[0] if pts else (0,0)
            pts.append(q)
        n=len(pts); e=[]
        if n>1:
            best=[(abs(p[0]-pts[0][0])+abs(p[1]-pts[0][1]),0) for p in pts]; left=set(range(1,n))
            while left:
                j=min(left,key=lambda i:(best[i][0],i)); left.remove(j); e.append(f'{best[j][1]} {j} {best[j][0]/unit:.4f}')
                x,y=pts[j]
                for i in left:
                    d=abs(pts[i][0]-x)+abs(pts[i][1]-y)
                    if d<best[i][0]: best[i]=(d,j)
        out.append('\t'.join(e))
open(f'trees/{k}','w').write('\n'.join(out)+'\n'); print(k,'missing',missing,'nets',len(out))
