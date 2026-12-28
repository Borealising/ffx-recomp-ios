# from_inc.py <lang.inc or launcher_lang.inc> <out list.py> [title]: the way back: the table T = {English: (French, Spanish, German, Italian, Japanese)} from a generated .inc
# (for when a text was changed in a game's .inc by hand or by a patch: bring it back here, so that the next game gets it)
import re, sys
def text(s, wide):
    out=[]; raw=bytearray(); i=0
    def flush():
        if raw: out.append(raw.decode('utf-8')); raw.clear()
    E={'n':'\n','t':'\t','"':'"','\\':'\\'}
    while i<len(s):
        if s[i]=='\\':
            if s[i+1]=='u' and wide: flush(); out.append(chr(int(s[i+2:i+6],16))); i+=6; continue
            if s[i+1]=='x' and not wide: raw.append(int(s[i+2:i+4],16)); i+=4; continue
            flush(); out.append(E[s[i+1]]); i+=2; continue
        flush(); out.append(s[i]); i+=1
    flush(); return ''.join(out)
def read(path):
    T={}
    for l in open(path,encoding='utf-8'):
        l=l.rstrip('\r\n')
        if not l.startswith('{'): continue
        wide=l.startswith('{L"'); f=re.findall(r'(?:L?"(?:[^"\\]|\\.)*"\s*)+', l); v=[]
        for x in f:
            if wide: x=re.sub(r'(?<!\\)"\s+L"','',x)          # two literals one after the other are one text
            v.append(''.join(text(m, wide) for m in ([x.strip()[2:-1]] if wide else re.findall(r'"((?:[^"\\]|\\.)*)"', x))) if wide else narrow(x))
        T[v[0]]=tuple(v[1:])
    return T
def narrow(x):
    b=bytearray()
    for s in re.findall(r'"((?:[^"\\]|\\.)*)"', x):
        i=0
        while i<len(s):
            if s[i]=='\\' and s[i+1]=='x': b.append(int(s[i+2:i+4],16)); i+=4
            elif s[i]=='\\': b+={'n':'\n','t':'\t','"':'"','\\':'\\'}[s[i+1]].encode(); i+=2
            else: b+=s[i].encode('utf-8'); i+=1
    return b.decode('utf-8')
if __name__=='__main__':
    T=read(sys.argv[1]); n={len(v) for v in T.values()}; assert len(n)==1, n
    title=sys.argv[3] if len(sys.argv)>3 else 'English -> (French, Spanish, German, Italian, Japanese). Format specifiers stay in the same order.'
    open(sys.argv[2],'w',encoding='utf-8',newline='\n').write('# '+title+'\nT = {\n'+''.join('%r: (%s),\n'%(k,', '.join(repr(x) for x in v)) for k,v in T.items())+'}\n'); print(len(T),'texts,',n.pop(),'languages')
