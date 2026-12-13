import unittest
from itertools import combinations

from mipi_ref import cphy, csi2
from r1_vectors import ANCHOR, SYNC, raw, states, stream


class KnownAnswers(unittest.TestCase):
    def test_raw10_independent_answers(self):
        line = raw(5, 10, ANCHOR)
        self.assertEqual(line.data, bytes.fromhex("00 55 aa ff e4"))
        self.assertEqual(line.routes("D", 2),
                         [[0x6B, 0, 0, 0xAA, 0xE4, 0xA9], [5, 0x45, 0x55, 0xFF, 0x8E]])
        for vc, first, ph_crc in ((5, 0x6B01, 0x4DC9), (21, 0x6B05, 0x3F25)):
            head = [first, 5, ph_crc]
            prefix = head + [SYNC] + head
            self.assertEqual(raw(vc, 10, ANCHOR).routes("C", 2),
                             [prefix + [0x5500, 0x8EE4], prefix + [0xFFAA, 0x00A9]])
        self.assertEqual(csi2.crc16(line.data[:-1] + b"\xe5"), 0xB807)

    def test_short_and_limits(self):
        self.assertEqual(csi2.ShortPacket(5, 0, 1).to_bytes_dphy(), bytes.fromhex("40010071"))
        self.assertEqual(csi2.ShortPacket(5, 1, 1).to_words_cphy(1),
                         [[0x4101, 1, 0x5AE8] * 2])
        for vc in range(32):
            head = csi2.ShortPacket(vc, 0, 1).to_words_cphy(1)[0]
            self.assertEqual(head[0], ((vc % 4) << 14) + vc // 4)
        for p in [csi2.ShortPacket(16, 0, 1), csi2.LongPacket(21, 0x13, b"")]:
            with self.assertRaises(ValueError):
                p.to_bytes_dphy()
        for dt in range(5, 8):
            with self.assertRaises(ValueError):
                csi2.ShortPacket(0, dt, 0)
        with self.assertRaises(ValueError):
            csi2.LongPacket(0, 0x13, bytes(65536))
        self.assertEqual(csi2.LongPacket(0, 0x13, b"").to_bytes_dphy()[-2:], b"\xff\xff")
        for n in (1, 2, 3):
            for wc in (*range(13), 4097, 65535):
                rows = csi2.LongPacket(31, 0x13, bytes(wc)).to_words_cphy(n)
                self.assertEqual({len(row) for row in rows}, {6 + (wc + 1 + 2*n) // (2*n)})

    def test_ecc_fault_positions(self):
        header = 0x4500056B
        for k in (1, 2):
            for positions in combinations(range(32), k):
                value = header ^ sum(1 << pos for pos in positions)
                status, di, wc, vcx, _ = csi2.ecc_decode(
                    value & 255, (value >> 8) & 65535, value >> 30, (value >> 24) & 63)
                if k == 2:
                    self.assertEqual(status, 3)
                else:
                    self.assertEqual(status, 2 if 24 <= positions[0] < 30 else 1)
                    self.assertEqual((di, wc, vcx), (0x6B, 5, 1))

    def test_states_and_frame_totals(self):
        self.assertEqual(cphy.word_to_symbols(0x8EE4), [0, 1, 2, 3, 4, 2, 3])
        for prev in cphy.STATE_NAMES:
            for sym in range(5):
                self.assertEqual(cphy.decode_symbol(prev, cphy.encode_symbol(sym, prev)), sym)
        self.assertEqual(len(states(raw(5, 10, ANCHOR).routes("C", 2)[0])), 1+35+70+14)
        for phy in "DC":
            items = stream(phy)
            self.assertEqual(len(items), 20)
            self.assertEqual(sum(len(p.pixels) for p in items), 22)
            self.assertEqual(sum(p.dt == 1 for p in items), 4)
            self.assertEqual(items[-2].data, bytes.fromhex("ab123c"))


if __name__ == "__main__":
    unittest.main()
