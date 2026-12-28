#!/usr/bin/env python3
# letras_ja.py <pasta dos .ttf da M PLUS 1p> <pasta do motor já com patch_ja> <pasta do jogo já com patch_ja_l> <pasta de saída>: as letras japonesas do launcher e do F1: só os caracteres que os textos usam
# (mais kana, latim e setas), com as medidas da Segoe UI para o texto ficar à mesma altura. A licença (OFL) vai ao lado e o nome muda, porque é uma versão alterada
import sys, os, re, glob, shutil
from fontTools import subset
from fontTools.ttLib import TTFont
T, M, J, S = sys.argv[1:5]; os.makedirs(S, exist_ok=True)
usados = set()
def lê(p): return open(p, encoding='utf-8', errors='strict').read()
def junta(t):
    t = re.sub(r'((?:\\x[0-9A-Fa-f]{2})+)', lambda m: bytes.fromhex(m[1].replace('\\x', '')).decode('utf-8', 'ignore'), t)
    t = re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m[1], 16)), t); usados.update(c for c in t if ord(c) > 126)
for p in [M + '/host/' + n for n in ('lang.inc', 'keymap.cpp', 'quickmenu.cpp', 'window.cpp')] + glob.glob(J + '/launcher/*.cpp') + glob.glob(J + '/launcher/*.inc') + glob.glob(J + '/assets/cheats/*'): junta(lê(p))
base = set(map(chr, range(0x20, 0x7F))) | set(map(chr, range(0xA0, 0x180))) | set(map(chr, range(0x3000, 0x3100))) | set(map(chr, range(0xFF01, 0xFF5F))) | set('‹›«»·…–—‘’“”„•←→↑↓△○×□●■▲▼◆★☆※〜−')
quer = base | usados
for n, peso in (('Regular', 'regular'), ('Bold', 'bold')):
    f = TTFont(os.path.join(T, 'MPLUS1p-%s.ttf' % n)); tem = set(f.getBestCmap()); fora = sorted(c for c in usados if ord(c) not in tem)
    o = subset.Options(); o.layout_features = []; o.name_IDs = ['*']; o.name_languages = ['*']; o.notdef_outline = True; o.hinting = False; o.recalc_bounds = True; o.drop_tables += ['DSIG', 'GSUB', 'GPOS', 'GDEF', 'vhea', 'vmtx', 'VORG']
    s = subset.Subsetter(o); s.populate(unicodes=[ord(c) for c in quer if ord(c) in tem]); s.subset(f)
    u = f['head'].unitsPerEm; a, d = round(u * 1.079), round(u * 0.251)   # (as medidas da Segoe UI)
    f['hhea'].ascent, f['hhea'].descent, f['hhea'].lineGap = a, -d, 0; q = f['OS/2']; q.usWinAscent, q.usWinDescent = a, d; q.sTypoAscender, q.sTypoDescender, q.sTypoLineGap = a, -d, 0
    for r in list(f['name'].names):
        if r.nameID in (16, 17, 21, 22, 25): f['name'].removeNames(nameID=r.nameID)
    for r in f['name'].names:
        if r.nameID == 1: r.string = 'Recomp Sans JP'
        elif r.nameID == 2: r.string = n
        elif r.nameID == 3: r.string = 'Recomp Sans JP %s (a part of M PLUS 1p)' % n
        elif r.nameID == 4: r.string = 'Recomp Sans JP' + ('' if n == 'Regular' else ' Bold')
        elif r.nameID == 6: r.string = 'RecompSansJP-' + n
        elif r.nameID == 10: r.string = 'A part of M PLUS 1p (The M+ Project Authors) with the characters this program shows'
    p = os.path.join(S, 'ja-%s.ttf' % peso); f.save(p); print(p, os.path.getsize(p), 'bytes', len(f.getBestCmap()), 'caracteres; usados que a letra não tem:', ' '.join('%s(%04X)' % (c, ord(c)) for c in fora))
shutil.copy(os.path.join(T, 'OFL.txt'), os.path.join(S, 'OFL.txt'))
print(len(usados), 'usados;', sum(0x4E00 <= ord(c) < 0xA000 for c in usados), 'kanji')
