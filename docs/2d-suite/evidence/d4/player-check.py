import sys, zlib, struct

def read_png(path):
    data = open(path, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n', path
    pos = 8; idat = b''; w = h = None; depth = ctype = None
    while pos < len(data):
        n, = struct.unpack('>I', data[pos:pos+4]); t = data[pos+4:pos+8]
        d = data[pos+8:pos+8+n]; pos += 12 + n
        if t == b'IHDR':
            w, h, depth, ctype = struct.unpack('>IIBB', d[:10])
        elif t == b'IDAT':
            idat += d
    assert depth == 8 and ctype in (2, 6), (depth, ctype)
    bpp = 4 if ctype == 6 else 3
    raw = zlib.decompress(idat); stride = w * bpp
    out = bytearray(); prev = bytearray(stride); i = 0
    for _ in range(h):
        f = raw[i]; i += 1
        line = bytearray(raw[i:i+stride]); i += stride
        for x in range(stride):
            a = line[x-bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x-bpp] if x >= bpp else 0
            v = line[x]
            if f == 1: v += a
            elif f == 2: v += b
            elif f == 3: v += (a + b) // 2
            elif f == 4:
                p = a + b - c; pa = abs(p-a); pb = abs(p-b); pc = abs(p-c)
                v += a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
            line[x] = v & 255
        out += line; prev = line
    return w, h, bpp, out

def px(img, x, y):
    w, h, bpp, out = img
    o = (y*w + x) * bpp
    return tuple(out[o:o+3])

def main(a, b):
    i1 = read_png(a); i2 = read_png(b)
    print('size', i1[0], i1[1])
    assert i1[0] == 960 and i1[1] == 540
    assert bytes(i1[3]) == bytes(i2[3]), 'two runs differ'
    print('two runs: identical pixels')
    def dom(name, x, y, channel):
        c = px(i1, x, y); other = [c[i] for i in range(3) if i != channel]
        ok = c[channel] >= 200 and max(other) <= 40
        print(f'{name} ({x},{y}) = {c} expected {"RGB"[channel]}: {"PASS" if ok else "FAIL"}')
        return ok
    ok = True
    ok &= dom('alignment', 200, 248, 1)
    ok &= dom('layer/order top', 435, 247, 2)
    ok &= dom('ID tie top', 675, 247, 2)
    def expect(name, x, y, want):
        c = px(i1, x, y)
        good = (max(c) <= 16) if want == 'black' else (c[0] >= 200 and c[1] >= 200 and c[2] >= 200)
        print(f'{name} ({x},{y}) = {c} expected {want}: {"PASS" if good else "FAIL"}')
        return good
    for name, x, y in [('background', 240, 100), ('left of sprite', 149, 248), ('above sprite', 200, 224)]:
        ok &= expect(name, x, y, 'black')
    for name, x, y in [('left edge in', 150, 248), ('right edge in', 329, 248), ('top edge in', 200, 225), ('bottom edge in', 200, 314)]:
        c = px(i1, x, y); good = c[1] >= 200 and max(c[0], c[2]) <= 40
        print(f'{name} ({x},{y}) = {c} expected green: {"PASS" if good else "FAIL"}'); ok &= good
    for name, x, y in [('right edge out', 330, 248), ('bottom edge out', 200, 315)]:
        ok &= expect(name, x, y, 'black')
    # The plain picture's bottom-right quarter is black: it proves the exported texture was sampled, not the white fallback.
    for name, x, y in [('texture top-left', 195, 427), ('texture top-right', 285, 427), ('texture bottom-left', 195, 472)]:
        ok &= expect(name, x, y, 'white')
    ok &= expect('texture bottom-right', 285, 472, 'black')
    w, h, bpp, out = i1
    magenta = sum(1 for y in range(h) for x in range(w)
                  if (p := px(i1, x, y))[0] > 200 and p[1] < 40 and p[2] > 200)
    print(f'magenta (culled sprite) pixels: {magenta} expected 0: {"PASS" if magenta == 0 else "FAIL"}')
    ok &= magenta == 0
    print('RESULT', 'PASS' if ok else 'FAIL')
    return 0 if ok else 1

sys.exit(main(sys.argv[1], sys.argv[2]))
