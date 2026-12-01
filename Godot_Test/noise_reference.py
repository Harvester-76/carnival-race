"""Reference implementation of terrain_noise.gd in Python (IEEE doubles, 32-bit ints).

Mirrors the GDScript operation order exactly so that results can be compared
bit-for-bit. Prints the expected float64 bit patterns as hex.
"""
import math
import struct

M = 0xFFFFFFFF


def mix32(v):
    v = (v ^ (v >> 16)) & M
    v = (v * 0x7F4A7C15) & M
    v = (v ^ (v >> 15)) & M
    v = (v * 0x636A4E19) & M
    v = (v ^ (v >> 16)) & M
    return v


def hash2(ix, iz, seed):
    v = ((ix & M) * 0x7F4A7C15) & M
    v ^= mix32(iz & M)
    v ^= mix32((seed & M) ^ 0x9E3779B9)
    return float(mix32(v) & 0xFFFFFF) / 16777216.0


def hash1(i, seed):
    return float(mix32((i ^ seed ^ 0x68BC21EB) & M) & 0xFFFFFF) / 16777216.0


def value2(x, z, cell, seed):
    fx = x / cell
    fz = z / cell
    ix = math.floor(fx)
    iz = math.floor(fz)
    tx = fx - float(ix)
    tz = fz - float(iz)
    tx = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
    tz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)
    h00 = hash2(ix, iz, seed)
    h10 = hash2(ix + 1, iz, seed)
    h01 = hash2(ix, iz + 1, seed)
    h11 = hash2(ix + 1, iz + 1, seed)
    a = h00 + (h10 - h00) * tx
    b = h01 + (h11 - h01) * tx
    return (a + (b - a) * tz) * 2.0 - 1.0


def fbm2(x, z, cell, seed, octaves=2, gain=0.45, lacunarity=2.7):
    total = 0.0
    amp = 1.0
    norm = 0.0
    c = cell
    s = seed
    for _ in range(octaves):
        total += amp * value2(x, z, c, s)
        norm += amp
        amp *= gain
        c /= lacunarity
        s = (s + 0x9E3779B1) & M
    return total / norm


def bits(v):
    return struct.pack("<d", v).hex()


def max_product():
    return M * max(0x7F4A7C15, 0x636A4E19), 2 ** 63 - 1


if __name__ == "__main__":
    print("max product", max_product())
    cases = [
        ("hash2", hash2(0, 0, 0)),
        ("hash2", hash2(-123, 456, 789)),
        ("hash2", hash2(100000, -99999, 17)),
        ("hash2", hash2(564, -1187, 11208267380)),
        ("hash2", hash2(1 << 20, -(1 << 21) + 3, (1 << 32) - 1)),
        ("hash1", hash1(3, 17)),
        ("hash1", hash1(17, 2020)),
        ("value2", value2(12345.678, -23456.789, 620.0, 2020)),
        ("value2", value2(-0.5, 0.25, 620.0, 0)),
        ("value2", value2(310.0, 620.0, 620.0, 7)),
        ("fbm2", fbm2(12345.678, -23456.789, 620.0, 2020)),
        ("fbm2", fbm2(-98765.4321, 13579.2468, 620.0, 2020)),
    ]
    for name, v in cases:
        print(name, repr(v), bits(v))
    # quick statistics of the hash
    import statistics
    n = 200000
    xs = [hash2(i % 1000 - 500, (i * 7919) % 1000 - 500, 2020) for i in range(n)]
    print("hash2 mean %.5f sd %.5f min %.6f max %.6f" % (statistics.fmean(xs), statistics.pstdev(xs), min(xs), max(xs)))
    vs = [value2(i * 37.13, i * 11.71, 620.0, 2020) for i in range(0, 200000, 7)]
    print("value2 mean %.5f sd %.5f min %.4f max %.4f" % (statistics.fmean(vs), statistics.pstdev(vs), min(vs), max(vs)))
    fs = [fbm2(i * 37.13, i * 11.71, 620.0, 2020) for i in range(0, 60000, 3)]
    print("fbm2 mean %.5f sd %.5f min %.4f max %.4f p>.5 %.3f p<-.5 %.3f" % (
        statistics.fmean(fs), statistics.pstdev(fs), min(fs), max(fs),
        sum(1 for v in fs if v > 0.5) / len(fs), sum(1 for v in fs if v < -0.5) / len(fs)))
