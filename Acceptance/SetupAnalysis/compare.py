"""compare.py <key> <limit in ns>: compare out/<key>.mine with out/<key>.end of OpenSTA."""
import sys,re
tol=float(sys.argv[2]); a={}
for l in open(f'out/{sys.argv[1]}.mine'):
    f=l.rstrip('\n').split('\t'); a[f[0]]=(float(f[1]),f[2])
b={}
for l in open(f'out/{sys.argv[1]}.end'):
    m=re.match(r'(\S+) \(.*\)\s+(-?[\d.]+)\s+(-?[\d.]+)\s+(-?[\d.]+) \((MET|VIOLATED)\)',l)
    if m: b[m[1]]=min(b.get(m[1],9e9),float(m[4]))
only_a=[k for k in a if k not in b]; only_b=[k for k in b if k not in a]
d=sorted(((a[k][0]-b[k],k,a[k],b[k]) for k in a if k in b),key=lambda t:-abs(t[0]))
P=float(re.search(r'period ([0-9.]+)',open('designs/'+sys.argv[1]+'/mapped.sdc').read())[1]); print('within 2% of the period',round(sum(abs(x[0])<=.02*P for x in d)/len(d),4),'mean',round(sum(x[0] for x in d)/len(d)/P*100,3),'% max',round(abs(d[0][0])/P*100,3),'%');print(sys.argv[1],'endpoints',len(a),len(b),'only mine',len(only_a),only_a[:3],'only sta',len(only_b),only_b[:3],'max diff ps',round(abs(d[0][0])*1e3,4),'over',sum(abs(x[0])>tol for x in d),'within',round(sum(abs(x[0])<=tol for x in d)/len(d),4))
for x in d[:4]:
    if abs(x[0])>tol: print('   ',x)
