"""census.py <tool>: compare the timing groups of every used cell in the source with those in the timing view."""
import re,subprocess,collections,sys
L="lib/"
def src(path):
    out={};cell=None;depth=0;cd=0;tl=None
    t=re.sub(r'/\*.*?\*/',lambda m:'\n'*m[0].count('\n'),open(path).read(),flags=re.S)
    t=re.sub(r'"[^"]*"',lambda m:m[0].replace('{','').replace('}','').replace('(','').replace(')',''),t,flags=re.S)
    stack=[]
    for m in re.finditer(r'(\w+)\s*\(([^()]*)\)\s*\{|\{|\}|timing_type\s*:\s*"?(\w+)',t):
        if m[0]=='}':
            g=stack.pop()
            if g[0]=='timing': out[cell][g[2]]+=1
        elif m[3]: stack[-1][2]=m[3]
        elif m[0]=='{': stack.append(['?','',''])
        else:
            stack.append([m[1],m[2],'combinational'])
            if m[1]=='cell': cell=m[2].strip().strip('"'); out[cell]=collections.Counter()
    return out
libs={'s':['sky130_fd_sc_hd__tt_025C_1v80.lib','sky130_sram_1kbyte_1rw1r_32x256_8_TT_1p8V_25C.lib'],'i':['sg13g2_stdcell_typ_1p20V_25C.lib','RM_IHPSG13_1P_64x64_c2_bm_bist_typ_1p20V_25C.lib']}
import glob
for p in 'si':
    ref={}
    for l in libs[p]: ref.update(src(L+l))
    # all cells of the libraries as one netlist is refused by design, so use the cells of the designs
    used=set()
    for f in glob.glob('nets/'+('sky' if p=='s' else 'ihp')+'*'): used|={l.rstrip('\n').split('\t')[2] for l in open(f) if l[0]=='I'}
    open('census.net','w').write('D\tx\n'+''.join(f'I\tu{i}\t{c}\n' for i,c in enumerate(sorted(used))))
    r=subprocess.run([sys.argv[1],'census.net','designs/sky130hd-gcd/mapped.sdc',','.join(L+l for l in libs[p]),'0','0','census'],capture_output=True,text=True)
    n=bad=0;om=collections.Counter()
    for l in r.stdout.splitlines():
        f=l.split(' '); 
        if f[0]!='CENSUS': continue
        n+=1; c=ref[f[2]]; o=collections.Counter({a:int(b) for a,b in (x.split('=') for x in f[5].split(',') if x)}); om+=o
        checks=sum(v for k,v in c.items() if k.startswith(('setup','recovery'))); rest=sum(c.values())-checks-sum(v for k,v in o.items())
        if any(c[k]!=v for k,v in o.items()) or checks!=int(f[4]) or rest!=int(f[3]): bad+=1; print('MISMATCH',f,dict(c))
    print(p,'used',len(used),'cells',n,'mismatch',bad,'omitted',dict(om),r.stderr[-200:] if n==0 else '')
