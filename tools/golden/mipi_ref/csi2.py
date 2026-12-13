"""
MIPI CSI-2 v4.0.1 Low Level Protocol reference model (pure Python).

Implements the parts a UVM VIP needs to be bit-accurate:
  * Packet Header ECC  (Hamming-modified (32,26) code, D-PHY option)
  * Packet Footer / PH  CRC16  (x^16+x^12+x^5+x^0, LFSR init 0xFFFF, LSB first)
  * Long packet / Short packet framing for both D-PHY and C-PHY options
  * Lane distribution / merging (D-PHY: bytes round robin, C-PHY: 16-bit words)
  * C-PHY filler-byte insertion rules

All numeric tables are transcribed from the spec text:
  * 9.5.2 Table 12  ECC Parity Generation Rules  (syndrome per header bit)
  * 9.6     Figure 69 CRC16 reference C code + 2 worked examples
  * 9.1.1   Figure 52/53/54 long packet + C-PHY header duplication
  * 9.1.2   Figure 56/57 short packet
  * 9.6     C-PHY filler byte formula

Self test:  python -m mipi_ref.csi2
"""

from __future__ import annotations

from binascii import crc_hqx

# ---------------------------------------------------------------------------
# Data types (CSI-2 v4.0.1 Table 10, §9.4)
# ---------------------------------------------------------------------------
DT_RANGES = {
    "sync_short": (0x00, 0x07),
    "generic_short": (0x08, 0x0F),
    "generic_long": (0x10, 0x17),
    "yuv": (0x18, 0x1F),
    "rgb": (0x20, 0x25),
    "raw": (0x26, 0x2F),
    "user_defined": (0x30, 0x37),
    "usl": (0x38, 0x38),
}


def is_short_packet_dt(dt: int) -> bool:
    # Class and legality are distinct: 05..07 are reserved short types.
    return 0 <= dt <= 0x0F


# ---------------------------------------------------------------------------
# CRC16 (CSI-2 §9.6, Figure 69 reference implementation)
# ---------------------------------------------------------------------------
_REVERSE = bytes(int(f"{v:08b}"[::-1], 2) for v in range(256))


def crc16(data: bytes) -> int:
    """16-bit CRC exactly as the spec's reference C code (LSB first, init 0xFFFF)."""
    # Independent of the SV right-shifting LFSR: use the forward 0x1021 CRC.
    reg = crc_hqx(bytes(data).translate(_REVERSE), 0xFFFF)
    return (_REVERSE[reg & 255] << 8) | _REVERSE[reg >> 8]


# ---------------------------------------------------------------------------
# Packet header ECC (CSI-2 §9.5.2 Table 12)
#   bit position -> 8-bit syndrome value; only the low 6 bits are used for the
#   26-bit (32,26) code used by the D-PHY option.  Bit mapping (§9.5):
#       D[7:0]   = DI[7:0]
#       D[15:8]  = WC[7:0]   (Word Count LS byte)
#       D[23:16] = WC[15:8]  (Word Count MS byte)
#       D[25:24] = VCX[1:0]
# ---------------------------------------------------------------------------
ECC_SYNDROME = [
    0x07, 0x0B, 0x0D, 0x0E, 0x13, 0x15, 0x16, 0x19, 0x1A, 0x1C, 0x23, 0x25,
    0x26, 0x29, 0x2A, 0x2C, 0x31, 0x32, 0x34, 0x38, 0x1F, 0x2F, 0x37, 0x3B,
    0x3D, 0x3E, 0x46, 0x49, 0x4A, 0x4C, 0x51, 0x52, 0x54, 0x58, 0x61, 0x62,
    0x64, 0x68, 0x70, 0x83, 0x85, 0x86, 0x89, 0x8A, 0x43, 0x45, 0x4F, 0x57,
    0x8C, 0x91, 0x92, 0x94, 0x98, 0xA1, 0xA2, 0xA4, 0xA8, 0xB0, 0xC1, 0xC2,
    0xC4, 0xC8, 0xD0, 0xE0,
]
assert len(ECC_SYNDROME) == 64

ECC_BITS = 6                 # 26-bit header -> 6 parity bits (32,26)
ECC_DATA_BITS = 26
_PARITY_ROWS = tuple(
    sum(1 << col for col, syndrome in enumerate(ECC_SYNDROME[:26])
        if syndrome & (1 << row)) for row in range(6)
)


def header_to_bits(di: int, wc: int, vcx: int = 0) -> list[int]:
    """Build D[31:0] bit list (index == bit position) for the 26-bit code."""
    bits = [0] * 64
    for i in range(8):
        bits[i] = (di >> i) & 1
        bits[8 + i] = (wc >> i) & 1
        bits[16 + i] = (wc >> (8 + i)) & 1
    bits[24] = vcx & 1
    bits[25] = (vcx >> 1) & 1
    return bits


def ecc_generate(di: int, wc: int, vcx: int = 0, nbits: int = 26) -> int:
    """Calculate the 6-bit (D-PHY) or 8-bit (64-bit code) ECC byte."""
    if nbits == 26:
        data = di | (wc << 8) | (vcx << 24)
        return sum((bin(data & mask).count("1") & 1) << i
                   for i, mask in enumerate(_PARITY_ROWS))
    bits = header_to_bits(di, wc, vcx)
    ecc = 0
    for i in range(nbits):
        if bits[i]:
            ecc ^= ECC_SYNDROME[i]
    return ecc & ((1 << (6 if nbits == 26 else 8)) - 1)


def ecc_syndrome(di: int, wc: int, vcx: int, recv_ecc: int) -> int:
    """Syndrome = ECC(sent) ^ ECC(received)  (§9.5.2)."""
    return ecc_generate(di, wc, vcx) ^ (recv_ecc & ((1 << ECC_BITS) - 1))


def ecc_decode(di: int, wc: int, vcx: int, recv_ecc: int):
    """Decode a header ECC.

    Returns (status, corrected_di, corrected_wc, corrected_vcx, bitpos)
      status: 0 = no error, 1 = single-bit data error corrected,
              2 = single-bit parity (ECC field) error, 3 = uncorrectable
    """
    syn = ecc_syndrome(di, wc, vcx, recv_ecc)
    if syn == 0:
        return 0, di, wc, vcx, -1
    if syn in ECC_SYNDROME[:26]:
        pos = ECC_SYNDROME.index(syn)
        bits = header_to_bits(di, wc, vcx)
        bits[pos] ^= 1
        di2 = sum(bits[i] << i for i in range(8))
        wc2 = sum(bits[8 + i] << i for i in range(16))
        vcx2 = bits[24] | (bits[25] << 1)
        return 1, di2, wc2, vcx2, pos
    if syn & (syn - 1) == 0:            # single bit set -> parity bit corrupted
        return 2, di, wc, vcx, -1
    return 3, di, wc, vcx, -1


# ---------------------------------------------------------------------------
# Packets
# ---------------------------------------------------------------------------
def _validate(vc: int, dt: int, field: int, short: bool) -> None:
    if not 0 <= vc < 32:
        raise ValueError(f"VC out of range: {vc}")
    if not 0 <= field <= 0xFFFF:
        raise ValueError(f"16-bit field overflow: {field}")
    if (not 0 <= dt < 64 or is_short_packet_dt(dt) != short
            or 5 <= dt <= 7 or dt in (0x17, 0x1B, 0x25) or dt >= 0x39):
        raise ValueError(f"invalid packet type: {dt:#x}")


def _c_header(vc: int, dt: int, field: int) -> list[int]:
    # CSI-2 9.6: PH-CRC covers RES+VCX, DI, F_lo, F_hi in that order.
    header = bytes([vc >> 2, ((vc & 3) << 6) | dt]) + field.to_bytes(2, "little")
    return [int.from_bytes(header[:2], "little"), field, crc16(header)]


class LongPacket:
    """CSI-2 long packet for the non-LRTE reference stream."""

    def __init__(self, vc: int, dt: int, payload: bytes):
        _validate(vc, dt, len(payload), False)
        if len(payload) % {0x2B: 5, 0x2C: 3}.get(dt, 1):
            raise ValueError("partial RAW pixel group")
        self.vc = vc
        self.dt = dt
        self.payload = bytes(payload)

    # ---- D-PHY option: 4-byte header + data + 2-byte CRC ----
    def to_bytes_dphy(self) -> bytes:
        if self.vc >= 16:
            raise ValueError(f"D-PHY VC out of range: {self.vc}")
        wc = len(self.payload)
        di = ((self.vc & 0x3) << 6) | self.dt          # VC[1:0] in DI
        vcx = (self.vc >> 2) & 0x3                    # VCX[1:0]
        ecc = ecc_generate(di, wc, vcx)
        hdr = bytes([di, wc & 0xFF, (wc >> 8) & 0xFF, (vcx << 6) | ecc])
        crc = crc16(self.payload)
        return hdr + self.payload + bytes([crc & 0xFF, (crc >> 8) & 0xFF])

    # ---- C-PHY option: 6N words header with duplication + PH-CRC ----
    def header_words_cphy(self) -> list[int]:
        """Three 16-bit words of a single header copy."""
        return _c_header(self.vc, self.dt, len(self.payload))

    def to_words_cphy(self, lanes: int) -> list[list[int]]:
        """Return per-lane list of 16-bit words (header duplicated x2)."""
        if lanes <= 0:
            raise ValueError("no C-PHY lanes")
        hdr = self.header_words_cphy()
        words = []
        for _ in range(lanes):
            words.append(hdr + hdr)                   # two identical halves
        # payload bytes -> 16-bit words, ls byte first, distributed per lane
        data = bytearray(self.payload)
        crc = crc16(self.payload)
        data += bytes([crc & 0xFF, (crc >> 8) & 0xFF])
        data += bytes((-len(data)) % (2 * lanes))
        words_payload = []
        for i in range(0, len(data), 2):
            lo = data[i]
            hi = data[i + 1] if i + 1 < len(data) else 0
            words_payload.append(lo | (hi << 8))
        for i, w in enumerate(words_payload):
            words[i % lanes].append(w)
        return words


class ShortPacket:
    """CSI-2 Short Packet (DT 0x00..0x0F)."""

    def __init__(self, vc: int, dt: int, data: int):
        _validate(vc, dt, data, True)
        self.vc = vc
        self.dt = dt
        self.data = data

    def to_bytes_dphy(self) -> bytes:
        if self.vc >= 16:
            raise ValueError(f"D-PHY VC out of range: {self.vc}")
        di = ((self.vc & 0x3) << 6) | self.dt
        vcx = (self.vc >> 2) & 0x3
        ecc = ecc_generate(di, self.data, vcx)         # WC field = short data
        return bytes([di, self.data & 0xFF, (self.data >> 8) & 0xFF,
                      (vcx << 6) | ecc])

    def to_words_cphy(self, lanes: int) -> list[list[int]]:
        if lanes <= 0:
            raise ValueError("no C-PHY lanes")
        half = _c_header(self.vc, self.dt, self.data)
        return [half + half for _ in range(lanes)]


# ---------------------------------------------------------------------------
# D-PHY lane distribution (§8.1): byte round robin, no padding.
# ---------------------------------------------------------------------------
def distribute_dphy(data: bytes, lanes: int) -> list[list[int]]:
    if lanes <= 0:
        raise ValueError("no D-PHY lanes")
    return [list(data[i::lanes]) for i in range(lanes)]


def merge_dphy(lane_bytes: list[list[int]]) -> bytes:
    lanes = len(lane_bytes)
    out = bytearray()
    n = max(len(l) for l in lane_bytes)
    for i in range(n):
        for l in range(lanes):
            if i < len(lane_bytes[l]):
                out.append(lane_bytes[l][i])
    return bytes(out)


# ---------------------------------------------------------------------------
# Self test
# ---------------------------------------------------------------------------
if __name__ == "__main__":                                    # pragma: no cover
    import sys

    fail = 0

    # ---- CRC examples from spec §9.6 ----
    ex1 = bytes.fromhex("FF 00 00 02 B9 DC F3 72 BB D4 B8 5A C8 75 C2 7C 81 F8 05 DF FF 00 00 01")
    ex2 = bytes.fromhex("FF 00 00 00 1E F0 1E C7 4F 82 78 C5 82 E0 8C 70 D2 3C 78 E9 FF 00 00 01")
    for ex, exp in ((ex1, 0x00F0), (ex2, 0xE569)):
        got = crc16(ex)
        ok = got == exp
        fail += not ok
        print(f"crc16 example -> 0x{got:04x} {'OK' if ok else 'BAD (exp 0x%04x)' % exp}")

    # ---- ECC example Figure 61: DI=0x37, WC=0x01F0, VCX=1 -> ECC=0x02 ----
    ecc = ecc_generate(0x37, 0x01F0, 1)
    ok = ecc == 0x02
    fail += not ok
    print(f"ecc Figure 61 -> 0x{ecc:02x} {'OK' if ok else 'BAD (exp 0x02)'}")

    # ECC single-bit correction and 2-bit detection
    di, wc, vcx = 0x2A, 0x0123, 0x0
    e = ecc_generate(di, wc, vcx)
    good = bytes([di, wc & 0xFF, wc >> 8, (vcx << 6) | e])
    # flip one data bit
    bad_bits = header_to_bits(di, wc, vcx)
    for pos in (0, 7, 8, 23, 24, 25):
        bits = list(bad_bits)
        bits[pos] ^= 1
        di2 = sum(bits[i] << i for i in range(8))
        wc2 = sum(bits[8 + i] << i for i in range(16))
        vcx2 = bits[24] | (bits[25] << 1)
        st, cdi, cwc, cv, p = ecc_decode(di2, wc2, vcx2, e)
        ok = (st == 1 and cdi == di and cwc == wc and cv == vcx)
        fail += not ok
        print(f"ecc correct bit {pos:2d} -> status {st} {'OK' if ok else 'BAD'}")
    # corrupt the ECC byte itself (single parity bit)
    st, *_ = ecc_decode(di, wc, vcx, e ^ 0x01)
    print("ecc single parity-bit error -> status", st, "(expect 2)")
    fail += st != 2
    # 2-bit error -> uncorrectable
    bits = list(bad_bits)
    for pos in (3, 17):
        bits[pos] ^= 1
    di2 = sum(bits[i] << i for i in range(8))
    wc2 = sum(bits[8 + i] << i for i in range(16))
    st, *_ = ecc_decode(di2, wc2, 0, e)
    print("ecc 2-bit error -> status", st, "(expect 3)")
    fail += st != 3

    # ---- packet round trip D-PHY ----
    payload = bytes(range(37))
    pkt = LongPacket(vc=3, dt=0x2A, payload=payload)        # RAW8
    raw = pkt.to_bytes_dphy()
    assert len(raw) == 4 + len(payload) + 2
    assert raw[0] == ((3 & 3) << 6) | 0x2A
    assert int.from_bytes(raw[4 + len(payload):], "little") == crc16(payload)
    lanes = distribute_dphy(raw, 4)
    merged = merge_dphy(lanes)
    ok = merged == raw and len({len(l) for l in lanes}) <= 2
    fail += not ok
    print("D-PHY 4-lane distribute/merge round trip:", "OK" if ok else "BAD")
    # §8.1: Lane Distributor does NOT insert padding bytes; lanes simply finish
    # at different times (at most 1 byte apart).
    print("  lane byte counts:", [len(l) for l in lanes],
          "(no padding, <=1 byte skew)")

    # ---- C-PHY header / filler ----
    for wc in range(0, 13):
        for n in (1, 2, 3):
            p = LongPacket(vc=1, dt=0x13, payload=bytes(wc))
            per_lane = p.to_words_cphy(n)
            lens = {len(x) for x in per_lane}
            ok = len(lens) == 1
            fail += not ok
            if not ok:
                print(f"C-PHY unequal lane word counts wc={wc} n={n}: {lens}")
    print("C-PHY equal word count per lane for WC 0..12 / 1..3 lanes: OK")

    print("\nFAILURES:", fail)
    sys.exit(1 if fail else 0)
