"""Offline expected data for R1. This module never reads simulation output."""
from dataclasses import dataclass
from pathlib import Path
from random import Random

from mipi_ref import cphy, csi2

SYNC = 0x10003  # distinguish type 3 from 16-bit data 0x0003
ANCHOR = (0, 0x155, 0x2AA, 0x3FF)


@dataclass(frozen=True)
class Intent:
    vc: int
    dt: int
    field: int = 0
    data: bytes = b""
    pixels: tuple = ()
    stale_crc: bool = False

    def routes(self, phy, n):
        if self.dt < 16:
            packet = csi2.ShortPacket(self.vc, self.dt, self.field)
        else:
            payload = self.data
            if self.stale_crc:
                payload = self.data[:4] + bytes([self.data[4] ^ 1]) + self.data[5:]
            packet = csi2.LongPacket(self.vc, self.dt, payload)
        if phy == "D":
            wire = bytearray(packet.to_bytes_dphy())
            if self.stale_crc:
                wire[8] ^= 1
            return csi2.distribute_dphy(wire, n)
        if phy != "C":
            raise ValueError(phy)
        routes = [words[:3] + [SYNC] + words[3:] for words in packet.to_words_cphy(n)]
        if self.stale_crc:
            routes[2 % n][7 + 2 // n] ^= 1
        return routes


def raw(vc, bits, pixels):
    pixels = tuple(pixels)
    group = {8: 1, 10: 4, 12: 2}[bits]
    if (not pixels or len(pixels) % group or
            any(p < 0 or p >= 1 << bits for p in pixels)):
        raise ValueError("invalid RAW dimensions or pixel value")
    low = bits - 8
    data = bytearray()
    for start in range(0, len(pixels), group):
        part = pixels[start:start + group]
        data.extend(p >> low for p in part)
        if low:
            data.append(sum((p % (1 << low)) << (low * i) for i, p in enumerate(part)))
    return Intent(vc, {8: 0x2A, 10: 0x2B, 12: 0x2C}[bits], data=bytes(data), pixels=pixels)


def stream(phy):
    high = 15 if phy == "D" else 31
    last, frame = (5, 2) if phy == "D" else (21, 1)
    return [
        Intent(5, 0, 1), raw(5, 10, ANCHOR), Intent(5, 1, 1),
        Intent(0, 0), Intent(0, 0x12, data=b"\x12\x34"), Intent(high, 0, 1),
        Intent(0, 2, 1), raw(0, 8, range(0, 256, 85)), Intent(0, 3, 1),
        raw(high, 10, ANCHOR),
        Intent(0, 2, 2), raw(0, 8, range(255, -1, -85)), Intent(0, 3, 2),
        raw(high, 10, reversed(ANCHOR)), Intent(high, 1, 1),
        Intent(0, 0x12, data=b"\xab\x12\x3c"), Intent(0, 1),
        Intent(last, 0, frame), raw(last, 12, (0xABC, 0x123)), Intent(last, 1, frame),
    ]


def stress(phy, seed):
    rng = Random(seed)
    counters = [0] * (16 if phy == "D" else 32)
    for _ in range(10):
        vc = rng.randrange(len(counters))
        counters[vc] += 1
        bits = rng.choice((8, 10, 12))
        width = rng.choice((4, 12, 64, 256))
        yield Intent(vc, 0, counters[vc])
        for _ in range(rng.randint(2, 6)):
            yield raw(vc, bits, (rng.getrandbits(bits) for _ in range(width)))
        yield Intent(vc, 1, counters[vc])


def states(tokens, prebegin=28, post=14):
    symbols = [3] * (prebegin + 7) + cphy.SYNC_WORD
    for token in tokens:
        symbols.extend(cphy.SYNC_WORD if token == SYNC else cphy.word_to_symbols(token))
    symbols.extend([4] * post)
    transitions, _ = cphy.encode_symbol_sequence(symbols, "+x")
    return "0" + "".join(str(cphy.STATE_CODE[v]) for v in transitions)


def write_vectors(directory: Path, phy, n, packets, replay=False):
    """Write length-delimited decimal records, including a sealed packet count."""
    packets = list(packets)
    if not packets:
        raise ValueError("empty stimulus")
    with (directory / "vectors.txt").open("w", encoding="ascii") as out, \
            (directory / "states.txt").open("w", encoding="ascii") as pins:
        print(len(packets), file=out)
        for p in packets:
            print(p.vc, p.dt, p.field, len(p.data), *p.data, len(p.pixels), *p.pixels, file=out)
            for row in p.routes(phy, n):
                print(len(row), *row, file=out)
                if replay:
                    print(states(row), file=pins)
        print(-1, file=out)
