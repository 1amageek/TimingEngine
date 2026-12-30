"""netlist.py <mapped.v> <output>: write the ports, instances and nets of a flat netlist, one on each line."""
import re,sys
src=open(sys.argv[1]).read()
src=re.sub(r'\(\*.*?\*\)\s*module .*?endmodule','',src,flags=re.S)
tok=re.compile(r'\s*(?://[^\n]*|/\*.*?\*/|(\\\S+)|([A-Za-z_][\w$]*)|(\d+\'[bh][0-9a-fA-F]+)|(\d+)|([\[\]:(){},.;=]))',re.S)
T=[];p=0
while True:
    m=tok.match(src,p)
    if not m: break
    p=m.end()
    if m[1]: T.append(('n',m[1][1:]))
    elif m[2]: T.append(('w',m[2]))
    elif m[3]: T.append(('c',m[3]))
    elif m[4]: T.append(('d',m[4]))
    elif m[5]: T.append(('s',m[5]))
assert not src[p:].strip(),src[p:p+80]
i=0
def nx():
    global i; i+=1; return T[i-1]
def sym(s):
    t=nx(); assert t==('s',s),(t,s,i,T[i-5:i+5])
ports=[];pdir={};width={};insts=[];nets={}
assert nx()==('w','module'); top=nx()[1]; 
while nx()!=('s',';'): pass
def ref():
    # list of bits, msb first
    k,v=nx()
    if (k,v)==('s','{'):
        r=[]
        while True:
            r+=ref(); t=nx()
            if t==('s','}'): return r
            assert t==('s',',')
    if k=='c': return [None]*int(v.split("'")[0]) if True else 0
    if T[i]==('s','[') :
        nx(); a=int(nx()[1])
        if T[i]==('s',':'):
            nx(); b=int(nx()[1]); sym(']')
            return [f'{v}[{x}]' for x in (range(a,b-1,-1) if a>=b else range(a,b+1))]
        sym(']'); return [f'{v}[{a}]']
    if k=='w' and v in width:
        a,b=width[v]; return [f'{v}[{x}]' for x in range(a,b-1,-1)]
    return [v]
alias={}
while True:
    k,v=nx()
    if v=='endmodule' and k=='w': break
    if k=='w' and v in('input','output','wire'):
        w=None
        if T[i]==('s','['):
            nx(); a=int(nx()[1]); sym(':'); b=int(nx()[1]); sym(']'); w=(a,b)
        while True:
            n=nx()[1]
            if w: width[n]=w
            if v!='wire':
                for x in ([f'{n}[{y}]' for y in range(w[0],w[1]-1,-1)] if w else [n]):
                    pdir[x]=v; ports.append(x)
            t=nx()
            if t==('s',';'): break
            assert t==('s',',')
    elif k=='w' and v=='assign':
        a=ref(); sym('='); b=ref(); sym(';')
        for x,y in zip(a,b): alias[x]=y
    else:
        cell=v; name=nx()[1]; sym('('); idx=len(insts); insts.append((name,cell))
        while True:
            t=nx()
            if t==('s',')'): break
            if t==('s',','): continue
            assert t==('s','.'); pin=nx()[1]; sym('(')
            if T[i]==('s',')'): nx(); continue
            bits=ref(); sym(')')
            if len(bits)==1 and not re.search(r'din|DIN|ADDR|addr|dout|DOUT|wmask|BM',pin): nets.setdefault(bits[0],[]).append(f'I {idx} {pin}')
            else:
                for j,b in enumerate(reversed(bits)): nets.setdefault(b,[]).append(f'I {idx} {pin}[{j}]')
        sym(';')
def root(n):
    while n in alias: n=alias[n]
    return n
m={}
for n,t in nets.items():
    if n is not None: m.setdefault(root(n),[]).extend(t)
for j,q in enumerate(ports): m.setdefault(root(q),[]).append(f'P {j}')
if None in nets: print('literal constants on',nets[None],file=sys.stderr)
o=open(sys.argv[2],'w')
o.write(f'D\t{top}\n'); 
for q in ports: o.write(f'P\t{q}\t{pdir[q]}\n')
for n,c in insts: o.write(f'I\t{n}\t{c}\n')
for n,t in m.items(): o.write('N\t'+n+'\t'+'\t'.join(t)+'\n')
