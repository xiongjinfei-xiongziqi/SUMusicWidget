#!/usr/bin/env python3
"""Verify SUMusicWidget class layout (zero-ivar contract).

Reads the Mach-O ObjC metadata for the SUMusicWidget class from a thin arm64
binary and prints: instanceSize, ivar count, property count, method count.
Used to prove a build has no new ivars/properties (Airaw crashes if the class
instance layout changes).
"""
import struct, subprocess, sys, os

def thin(path, out):
    subprocess.run(['xcrun','lipo',path,'-thin','arm64','-output',out], check=True)
    return open(out,'rb').read()

def u32(d,o): return struct.unpack_from('<I',d,o)[0]
def u64(d,o): return struct.unpack_from('<Q',d,o)[0]
def i64(d,o): return struct.unpack_from('<q',d,o)[0]

def parse(path):
    d = thin(path, '/tmp/_verify_thin')
    magic = u32(d,0)
    assert magic == 0xfeedfacf, hex(magic)
    ncmds = u32(d,16); sizeofcmds = u32(d,20)
    off = 32
    segs = []  # (vmaddr, vmsize, fileoff, filesize)
    sections = {}  # name -> (addr, size, offset)
    for _ in range(ncmds):
        cmd = u32(d,off); cmdsize = u32(d,off+4)
        if cmd == 0x19:  # LC_SEGMENT_64
            vmaddr = u64(d,off+24); vmsize = u64(d,off+32)
            fileoff = u64(d,off+40); filesize = u64(d,off+48)
            nsects = u32(d,off+64)
            so = off+72
            for s in range(nsects):
                sectname = d[so:so+16].split(b'\0')[0].decode()
                addr = u64(d,so+32); size = u64(d,so+40); offset = u32(d,so+48)
                sections.setdefault(sectname,[]).append((addr,size,offset))
                so += 80
            segs.append((vmaddr,vmsize,fileoff,filesize))
        off += cmdsize

    def v2f(addr):
        # arm64e signed pointers carry a high 0x100000000 prefix; strip it.
        addr &= 0x00000000ffffffff
        for vmaddr,vmsize,fileoff,filesize in segs:
            if vmaddr <= addr < vmaddr+vmsize:
                return fileoff + (addr-vmaddr)
        return None

    # classlist: array of 8-byte pointers to objc_class
    cl = sections.get('__objc_classlist',[[]])[0]
    cl_addr, cl_size, cl_off = cl
    classes = []
    for i in range(cl_size//8):
        class_ptr = u64(d, cl_off+i*8) & 0x00000000ffffffff
        classes.append(class_ptr)

    result = {}
    for cp in classes:
        f = v2f(cp)
        if f is None: continue
        # objc_class: isa(8) super(8) cache(16) [unused] then data/bits(8)
        # layout: isa+super = 16, cache {mask:4,occupied:4,buckets:8}=16 -> 32, bits at +32
        bits = u64(d, f+32)
        data_ptr = bits & 0x0000fffffffffff8  # FAST_DATA_MASK (arm64e may vary)
        ro = v2f(data_ptr)
        if ro is None: continue
        # class_ro_t: flags(4) ivarOffset(4) name(8) baseMethods(8) baseProtocols(8) ivars(8) ...
        name_ptr = u64(d, ro+8)
        if name_ptr == 0: continue
        nf = v2f(name_ptr)
        if nf is None: continue
        name = d[nf:d.find(b'\0',nf)].decode(errors='replace')
        ivarOffset = u32(d, ro+4)
        ivars_ptr = u64(d, ro+32)
        properties_ptr = u64(d, ro+48)  # class_ro_t: flags,ivarOffset,name,baseMethods,baseProtocols,ivars,weakIvarLayout,baseProperties
        methods_ptr = u64(d, ro+16)
        result[name] = {
            'instanceSize': ivarOffset,
            'ivars_ptr': ivars_ptr,
            'methods_ptr': methods_ptr,
            'properties_ptr': properties_ptr,
        }
    return result, d, v2f

def count_list(d, v2f, ptr, entsize):
    if not ptr: return 0
    f = v2f(ptr)
    if f is None: return 0
    return u32(d, f+4)  # count at +4

def report(path, label):
    res, d, v2f = parse(path)
    print(f"=== {label}: {path} ===")
    for name, info in res.items():
        if name == 'SUMusicWidget':
            n_ivar = count_list(d, v2f, info['ivars_ptr'], 32)
            n_prop = count_list(d, v2f, info['properties_ptr'], 16)
            n_meth = count_list(d, v2f, info['methods_ptr'], 24)
            print(f"  SUMusicWidget: instanceSize={info['instanceSize']} ivars={n_ivar} properties={n_prop} methods={n_meth}")
            return info['instanceSize'], n_ivar, n_prop, n_meth
    print("  SUMusicWidget NOT FOUND. classes:", list(res.keys()))
    return None

if __name__ == '__main__':
    new = report(sys.argv[1], 'NEW')
    old = report(sys.argv[2], 'OLD(v7.3)') if len(sys.argv)>2 else None
    if old:
        print("--- difference ---")
        labels=['instanceSize','ivars','properties','methods']
        diff = [a-b for a,b in zip(new,old)]
        print("  delta:", dict(zip(labels,diff)))
        if diff[0]==0 and diff[1]==0 and diff[2]==0:
            print("  ✅ ZERO-IVAR CONTRACT HELD (instanceSize/ivars/properties unchanged)")
        else:
            print("  ❌ LAYOUT CHANGED")
