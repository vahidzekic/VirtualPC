"""Python mirror of app/VirtualPC/Templates/ISO9660Writer.swift: run.sh checks that both write identical bytes."""
import struct, sys, os

SECTOR = 2048
def both16(v): return struct.pack('<H', v) + struct.pack('>H', v)
def both32(v): return struct.pack('<I', v) + struct.pack('>I', v)
def pad(b, n, fill=b' '): return (b + fill * n)[:n]
def ucs2(s): return s.encode('utf-16-be')
def ucs2pad(s, n):
    b = ucs2(s)
    while len(b) < n: b += b'\x00\x20'
    return b[:n]

def rec_date(t):  # t = (Y,M,D,h,m,s)
    Y, M, D, h, m, s = t
    return bytes([Y - 1900, M, D, h, m, s, 0])
def vol_date(t):
    Y, M, D, h, m, s = t
    return ('%04d%02d%02d%02d%02d%02d00' % (Y, M, D, h, m, s)).encode() + b'\x00'

def dir_record(lba, size, is_dir, name, date):
    n = len(name)
    l = 33 + n + (1 if n % 2 == 0 else 0)
    r = bytes([l, 0]) + both32(lba) + both32(size) + rec_date(date) + bytes([2 if is_dir else 0, 0, 0]) + both16(1) + bytes([n]) + name
    return pad(r, l, b'\x00')

def path_table(lba, big):
    return bytes([1, 0]) + struct.pack('>I' if big else '<I', lba) + struct.pack('>H' if big else '<H', 1) + b'\x00\x00'

def build(volume, files, date):
    files = sorted(files, key=lambda f: f[0].upper())
    root_lba, jroot_lba, first = 23, 24, 25
    lbas, nxt = [], first
    for name, data in files:
        lbas.append(nxt); nxt += max(1, (len(data) + SECTOR - 1) // SECTOR)
    total = nxt

    def root(joliet):
        own = jroot_lba if joliet else root_lba
        d = dir_record(own, SECTOR, True, b'\x00', date) + dir_record(own, SECTOR, True, b'\x01', date)
        for (name, data), lba in zip(files, lbas):
            ident = ucs2(name) if joliet else (name.upper() + ('' if '.' in name else '.') + ';1').encode()
            d += dir_record(lba, len(data), False, ident, date)
        assert len(d) <= SECTOR
        return pad(d, SECTOR, b'\x00')

    def vd(joliet):
        v = bytes([2 if joliet else 1]) + b'CD001' + b'\x01\x00'
        v += ucs2pad('', 32) if joliet else b' ' * 32
        v += ucs2pad(volume, 32) if joliet else pad(volume.encode(), 32)
        v += b'\x00' * 8 + both32(total)
        v += pad(b'%/E', 32, b'\x00') if joliet else b'\x00' * 32
        v += both16(1) + both16(1) + both16(SECTOR) + both32(10)
        lp, mp = (21, 22) if joliet else (19, 20)
        v += struct.pack('<I', lp) + b'\x00' * 4 + struct.pack('>I', mp) + b'\x00' * 4
        v += dir_record(jroot_lba if joliet else root_lba, SECTOR, True, b'\x00', date)
        for n in (128, 128, 128, 128, 37, 37, 37):
            v += ucs2pad('', n - n % 2) + (b'\x00' if n % 2 else b'') if joliet else b' ' * n
        v += vol_date(date) + vol_date(date) + b'0' * 16 + b'\x00' + vol_date(date)
        v += b'\x01'
        assert len(v) == 882, len(v)
        return pad(v, SECTOR, b'\x00')

    out = bytearray(b'\x00' * 16 * SECTOR)
    out += vd(False) + vd(True) + pad(b'\xffCD001\x01', SECTOR, b'\x00')
    for lba, big in ((root_lba, False), (root_lba, True), (jroot_lba, False), (jroot_lba, True)):
        out += pad(path_table(lba, big), SECTOR, b'\x00')
    out += root(False) + root(True)
    for (name, data), lba in zip(files, lbas):
        assert len(out) == lba * SECTOR
        out += data + b'\x00' * ((-len(data)) % SECTOR or (SECTOR if not data else 0))
    assert len(out) == total * SECTOR
    return bytes(out)

if __name__ == '__main__':
    src, dst = sys.argv[1], sys.argv[2]
    files = [(n, open(os.path.join(src, n), 'rb').read()) for n in ('meta-data', 'user-data')]
    open(dst, 'wb').write(build('cidata', files, (2026, 1, 1, 0, 0, 0)))
