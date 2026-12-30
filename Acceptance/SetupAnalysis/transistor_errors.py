"""transistor_errors.py: errors of four models of a driving cell against the results of transistors.py in this directory."""
import re,glob,transistors as sp
from math import log,exp,expm1,sqrt
def bis(f,p,hi):
    lo=0
    for _ in range(90):
        m=(lo+hi)/2
        if f(m)<p: lo=m
        else: hi=m
    return lo
def rampf(T,t): return lambda x: 0 if x<=0 else ((x-t*(1-exp(-x/t)))/T if x<T else 1-t/T*(1-exp(-T/t))*exp(-(x-T)/t)) if T>1e-9*t else 1-exp(-x/t)
def interp(xs,ys):
    def f(c):
        i=max(0,min(len(xs)-2,sum(x<=c for x in xs)-1)); return ys[i]+(ys[i+1]-ys[i])*(c-xs[i])/(xs[i+1]-xs[i])
    return f
def lumped(tot,far,tau,D,X): return D(tot),X(tot)
def ramp(tot,far,tau,D,X):
    q=lambda t:tot-far*(1-exp(-t/tau))/(t/tau); C=tot
    for _ in range(50): T=X(C)/.6; C=q(.8*T)
    return D(q(.5*T)),X(C)
def thev(scale,wave=False):
    def f(tot,far,tau,D,X):
        near=tot-far; R=(D(tot)-D(near))/far/log(2)*scale; L=log(4); C=tot
        for _ in range(60):
            st=X(C); si=R*C*L
            rs,T=(st/(C*L),0) if si>st else (R,sqrt(st*st-si*si)/.6)
            a=rs*near*tau;b=rs*tot+tau;r=sqrt(max(b*b-4*a,0));p1=2/(b+r);p2=(b+r)/(2*a);s=(b+r)/(2*r);n=s*(1-tau*p1)
            term=lambda t,p: exp(-p*t) if T*p<1e-9 else 1-(t+expm1(-p*t)/p)/T if t<T else exp(-p*(t-T))*-expm1(-p*T)/(p*T)
            v=lambda t,q:1-q*term(t,p1)-(1-q)*term(t,p2); tm=lambda x:bis(lambda t:v(t,n),x,T+60/p1)
            C2=near+far*v(tm(.5),s)/.5
            if abs(C2-C)<1e-8*tot: break
            C=C2
        g=rampf(T,rs*C); H=T+60*rs*C; ref=bis(g,.8,H)-bis(g,.2,H)
        return D(C),st*(tm(.8)-tm(.2))/ref
    return f
M={'lumped':lumped,'ramp':ramp,'thev':thev(1),'thev.48':thev(log(2)**2)}
def sink(d,s,el):
    T=s/.6; g=rampf(T,el); H=T+60*el; return d+bis(g,.5,H)-T/2,bis(g,.8,H)-bis(g,.2,H)
acc={}
if __name__=='__main__':
    for f in sorted(glob.glob('*.out')):
        v={m[1]:float(m[2]) for m in re.finditer(r'^(\w+_(?:rise|fall)_[dt])\s*=\s*([-\d.e+]+)',open(f).read(),re.M)}
        for e in('rise','fall'):
            D,X=(interp(sp.CAPS,[v[f'c{i}_{e}_{q}'] for i in range(len(sp.CAPS))]) for q in 'dt')
            for j,g in enumerate(sp.G):
                if g[0]>1.4e-12: continue
                dr,ds=v[f'd{j}_{e}_d'],v[f'd{j}_{e}_t']; sr,ss=v[f's{j}_{e}_d'],v[f's{j}_{e}_t']
                for n,m in M.items():
                    a,b=m(g[0],g[1],g[2],D,X); c,h=sink(a,b,g[3][sp.far[j]])
                    acc.setdefault((j,n),[]).append((a/dr-1,b/ds-1,c/sr-1,h/ss-1,(c-sr)*1e12))
    print('error in %: driver delay, driver slew, delay to far sink, slew at far sink: mean (worst); ps = mean error to sink')
    for j,g in enumerate(sp.G):
        for n in M:
            r=acc.get((j,n)); 
            if r: print(f'net {sp.size(sp.NETS[j]):6.0f} um {len(sp.NETS[j]):3} sinks tau {g[2]*1e12:7.1f} ps {n:8}','  '.join(f'{100*sum(x[q] for x in r)/len(r):+6.1f} ({100*max((x[q] for x in r),key=abs):+6.1f})' for q in range(4)),f'{sum(x[4] for x in r)/len(r):+8.1f} ps')
