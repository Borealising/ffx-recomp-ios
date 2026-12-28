#!/usr/bin/env python3
# varre_zip.py <compilador clang++> <pasta de trabalho> <zip ou pasta> <disco.iso>... [--sem prefixo,prefixo]: procura bocados dos discos dentro do que se vai publicar (varre_zip.cpp). Um zip é aberto na pasta de trabalho.
# De fora por defeito: o compilador (LLVM-MinGW) e as bibliotecas de outros, que vêm tal como o seu autor as publica
import sys, os, shutil, subprocess, zipfile
sem = ['compiler/', 'bin/SDL2.dll', 'bin/dxcompiler.dll', 'bin/dxil.dll', 'sdk/lib/libwgpu_native.a', 'sdk/lib/libSDL2.dll.a']; a = sys.argv[1:]
if '--sem' in a: i = a.index('--sem'); sem = [x for x in a[i + 1].split(',') if x]; a = a[:i] + a[i + 2:]
cc, W, o, isos = a[0], a[1], a[2], a[3:]; os.makedirs(W, exist_ok=True); d = os.path.join(W, 'aberto')
if os.path.isdir(d): shutil.rmtree(d)
fora = lambda n: any(('/' + n).find('/' + s) >= 0 for s in sem); n = f = 0
if os.path.isdir(o):
    for r, _, fs in os.walk(o):
        for x in fs:
            p = os.path.join(r, x); q = os.path.relpath(p, o).replace('\\', '/')
            if fora(q): f += 1; continue
            t = os.path.join(d, *q.split('/')); os.makedirs(os.path.dirname(t), exist_ok=True); shutil.copyfile(p, t); n += 1
else:
    z = zipfile.ZipFile(o)
    for i in z.infolist():
        if i.is_dir(): continue
        if fora(i.filename): f += 1; continue
        z.extract(i, d); n += 1
print(n, 'ficheiros a ver,', f, 'de outros autores de fora'); sys.stdout.flush()
exe = os.path.join(W, 'varre_zip.exe' if os.name == 'nt' else 'varre_zip')
subprocess.run([cc, '-O3', '-std=c++20', '-static', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'varre_zip.cpp'), '-o', exe], check=True)
r = subprocess.run([exe, d] + isos).returncode; shutil.rmtree(d); sys.exit(r)
