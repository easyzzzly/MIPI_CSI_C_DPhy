"""
MIPI C-PHY v2.1 reference model (pure Python, no dependencies).

Implements:
  * 16-bit word  <->  7 symbols        (16-to-7 Mapper / 7-to-16 De-Mapper)
  * symbol       <->  wire state       (Symbol Encoder / Decoder)
  * wire state   <->  A/B/C line levels (3-wire driver mapping)

Everything below is derived from the public text of the C-PHY v2.1 specification:
  * Section 6.1.3.1  Table 3   - definition of the six Wire States
  * Section 6.1.3.2  Table 4   - symbol encoding (flip/rotation/polarity)
  * Section 6.1.3.2  Table 6   - symbol decoding
  * Section 6.1.3.3  Figure 19 - 16-bit word to 7-symbol mapping
  * Section 6.1.3.3  Table 7   - flip pattern per w[15:10] region
  * Section 6.12.1.2 Table 30  - worked example used by the self-test at the
                                 bottom of this file (run:  python -m mipi_ref.cphy)

Mapping rule recovered from Figure 19 / Table 7 (verified against Table 30):

  1. r      = w[15:10]                      (6-bit region index, 0..63)
  2. flip   = FLIP_BY_REGION[r]             (7-bit mask, bit k == symbol k flipped)
  3. nflip  = popcount(flip)
     ndata  = 10 if nflip == 2 else (12 if nflip == 1 else 14)
     data   = w[ndata-1:0]                  (the "free" data bits)
  4. The (rotation, polarity) pairs of the *non-flipped* symbols, taken in
     descending symbol order s6..s0, are filled MSB-first from `data`.
     Flipped symbols get rotation = polarity = 0.
  5. symbol[k] = (flip[k] << 2) | (rot[k] << 1) | pol[k]

Wire states:
  A Lane has 3 Lines (A, B, C); every UI drives one of six states, each
  assigned by which Line is High / Middle / Low.
"""

from __future__ import annotations

# ---------------------------------------------------------------------------
# Table 3 - Definition of Wire States  (A, B, C signal levels)
# ---------------------------------------------------------------------------
HIGH, MID, LOW = 2, 1, 0

# state name -> (A level, B level, C level)
WIRE_STATES = {
    "+x": (HIGH, LOW, MID),
    "-x": (LOW, HIGH, MID),
    "+y": (MID, HIGH, LOW),
    "-y": (MID, LOW, HIGH),
    "+z": (LOW, MID, HIGH),
    "-z": (HIGH, MID, LOW),
}
STATE_NAMES = ["+x", "-x", "+y", "-y", "+z", "-z"]
STATE_CODE = {name: i for i, name in enumerate(STATE_NAMES)}

# Rx_AB, Rx_BC, Rx_CA comparator outputs per state (Table 6 header)
RX_ABC = {
    "+x": (1, 0, 0),
    "-x": (0, 1, 1),
    "+y": (0, 1, 0),
    "-y": (1, 0, 1),
    "+z": (0, 0, 1),
    "-z": (1, 1, 0),
}

# ---------------------------------------------------------------------------
# Table 7 - flip mask as a function of the w[15:10] region
#   rows 0x00-0x0f : region 0        (14 data bits, no flip)
#   rows 0x10-0x2b : 7 single-flip regions (12 data bits)
#   rows 0x2c-0x3f : 20 two-flip regions (10 data bits)
# Note: flip pattern 0x60 (symbols 5 and 6 flipped) is intentionally unused.
# ---------------------------------------------------------------------------
FLIP_BY_REGION = (
    [0x00] * 16
    + [0x01, 0x01, 0x01, 0x01,
       0x02, 0x02, 0x02, 0x02,
       0x04, 0x04, 0x04, 0x04,
       0x08, 0x08, 0x08, 0x08,
       0x10, 0x10, 0x10, 0x10,
       0x20, 0x20, 0x20, 0x20,
       0x40, 0x40, 0x40, 0x40]
    + [0x03, 0x05, 0x09, 0x11, 0x21, 0x41,
       0x06, 0x0a, 0x12, 0x22, 0x42,
       0x0c, 0x14, 0x24, 0x44,
       0x18, 0x28, 0x48,
       0x30, 0x50]
)
assert len(FLIP_BY_REGION) == 64

# ---------------------------------------------------------------------------
# Phase / polarity arithmetic
#   phases are indexed 0=x, 1=z, 2=y  ->  index + 1 is a *counter clockwise*
#   rotation (+x -> +z -> +y -> +x), index - 1 is clockwise.
# ---------------------------------------------------------------------------
PHASE_NAMES = ("x", "z", "y")          # CCW order
PHASE_OF_STATE = {"+x": 0, "-x": 0, "+y": 2, "-y": 2, "+z": 1, "-z": 1}


def _phase_pol(name: str):
    return PHASE_OF_STATE[name], (0 if name[0] == "+" else 1)


def _phase_state(phase: int, pol: int) -> str:
    return ("+" if pol == 0 else "-") + PHASE_NAMES[phase % 3]


# ---------------------------------------------------------------------------
# Mapper
# ---------------------------------------------------------------------------
def word_to_symbols(word: int) -> list[int]:
    """16-bit word -> list of 7 symbol values (s0 first .. s6 last)."""
    word &= 0xFFFF
    region = (word >> 10) & 0x3F
    flip = FLIP_BY_REGION[region]
    nflip = bin(flip).count("1")
    ndata = 10 if nflip == 2 else (12 if nflip == 1 else 14)
    data = word & ((1 << ndata) - 1)

    # sanity: the fixed high bits must match the region index
    assert (word >> ndata) == (region >> (ndata - 10))

    rot_pol = [[0, 0] for _ in range(7)]
    bit = ndata - 1
    for k in range(6, -1, -1):
        if flip & (1 << k):
            continue
        rot_pol[k][0] = (data >> bit) & 1
        bit -= 1
        rot_pol[k][1] = (data >> bit) & 1
        bit -= 1
    assert bit == -1

    syms = []
    for k in range(7):
        syms.append(((flip >> k) & 1) << 2 | rot_pol[k][0] << 1 | rot_pol[k][1])
    return syms


def symbols_to_word(syms) -> int:
    """Inverse of word_to_symbols (7 symbol values -> 16-bit word)."""
    assert len(syms) == 7
    syms = [s & 0x7 for s in syms]
    flip = 0
    for k in range(7):
        flip |= ((syms[k] >> 2) & 1) << k
    # find region: must match a legal flip pattern; single-flip patterns cover
    # four regions each, zero-flip covers 16, two-flip one region each.
    nflip = bin(flip).count("1")
    if nflip not in (0, 1, 2):
        raise ValueError("illegal 7-symbol group (flip=0x%02x)" % flip)
    for region, f in enumerate(FLIP_BY_REGION):
        if f == flip:
            break
    else:                                        # pragma: no cover
        raise ValueError("illegal 7-symbol group (flip=0x%02x)" % flip)

    ndata = 10 if nflip == 2 else (12 if nflip == 1 else 14)
    data = 0
    for k in range(6, -1, -1):
        if flip & (1 << k):
            continue
        data = (data << 1) | ((syms[k] >> 1) & 1)
        data = (data << 1) | (syms[k] & 1)
    # ndata == 10 -> w[15:10] fully fixed by region  (2 flips)
    # ndata == 12 -> w[15:12] fixed, w[11:0] are data (1 flip)
    # ndata == 14 -> w[15:14] fixed, w[13:0] are data (0 flips)
    fixed = region >> (ndata - 10)
    return ((fixed << ndata) | data) & 0xFFFF


def demap_is_legal(syms) -> bool:
    flip = 0
    for k in range(7):
        flip |= ((syms[k] >> 2) & 1) << k
    return bin(flip).count("1") in (0, 1, 2) and flip in FLIP_BY_REGION


# ---------------------------------------------------------------------------
# Symbol encoder / decoder (Table 4 / Table 6)
# ---------------------------------------------------------------------------
def encode_symbol(sym: int, prev_state: str) -> str:
    """Apply one symbol to the previous wire state, return the next state."""
    flip = (sym >> 2) & 1
    rot = (sym >> 1) & 1
    pol = sym & 1
    phase, p = _phase_pol(prev_state)
    if flip:
        return _phase_state(phase, p ^ 1)          # flip => same phase, toggled
    if pol:
        p ^= 1
    phase = (phase + (1 if rot == 0 else -1)) % 3   # 0: CCW, 1: CW
    return _phase_state(phase, p)


def decode_symbol(prev_state: str, cur_state: str) -> int:
    """Table 6: previous/current wire state -> 3-bit symbol value."""
    if prev_state == cur_state:
        raise ValueError("no transition: C-PHY always changes state each UI")
    pp, pold = _phase_pol(prev_state)
    cp, pnew = _phase_pol(cur_state)
    flip = 1 if pp == cp else 0
    pol = pold ^ pnew
    if flip:
        return 0b100 | (pol)          # rotation is a don't care -> 0
    # rotation: CCW if (pp + 1) % 3 == cp
    rot = 0 if (pp + 1) % 3 == cp else 1
    return (rot << 1) | pol


def encode_word(word: int, prev_state: str):
    """word -> (list of 7 states, final state); symbols are sent s0 first."""
    states = []
    st = prev_state
    for sym in word_to_symbols(word):
        st = encode_symbol(sym, st)
        states.append(st)
    return states, st


def decode_states(states, prev_state: str) -> int:
    syms = []
    st = prev_state
    for s in states:
        syms.append(decode_symbol(st, s))
        st = s
    return symbols_to_word(syms)


# ---------------------------------------------------------------------------
# C-PHY unit-interval -> lane line levels
# ---------------------------------------------------------------------------
def state_to_lines(state: str):
    """Return (A, B, C) levels: HIGH/MID/LOW (Table 3)."""
    return WIRE_STATES[state]


# ---------------------------------------------------------------------------
# Special symbol sequences (C-PHY v2.1 §6.4.2 / Figure 27 / Table 16)
#
#   Preamble : symbol value 3 repeated (3 == [Flip=0, Rotation=1, Polarity=1])
#   Sync Word: [3,4,4,4,4,4,3] transmitted s0 first, i.e. the 7-symbol group
#              written MSB-first is [3,4,4,4,4,4,x] where s0 is a don't-care.
#              Five consecutive symbol value "4" are the sync marker.
#   Post     : repeated groups of seven symbol value "4".
#   "4" = [Flip=1, Rotation=0, Polarity=0] = flip-only symbol (phase kept,
#         polarity toggled) which the Mapper never produces.
# ---------------------------------------------------------------------------
SYM_ALP_CODE = 4                  # the unused code word / sync marker symbol
PREAMBLE_SYMBOL = 3               # [0,1,1] -> continuous 3-phase clock
SYNC_WORD = [3, 4, 4, 4, 4, 4, 3]     # transmitted s0 .. s6
POST_SYMBOLS = [4] * 7                # one Post group


def encode_symbol_sequence(symbols, prev_state: str):
    """Encode an arbitrary symbol list (may contain 4/3/1 codes) to states."""
    states, st = [], prev_state
    for sym in symbols:
        st = encode_symbol(sym, st)
        states.append(st)
    return states, st


if __name__ == "__main__":                                        # pragma: no cover
    import sys

    # ---- Table 30 test vectors (C-PHY v2.1, section 6.12.1.2) ----
    TABLE30 = [
        (0x0001, [1, 0, 0, 0, 0, 0, 0],
         ["-z", "-y", "-x", "-z", "-y", "-x", "-z"]),
        (0x08C2, [2, 0, 0, 3, 0, 2, 0],
         ["-x", "-z", "-y", "+z", "+y", "+z", "+y"]),
        (0x72AC, [0, 3, 2, 4, 2, 2, 0],
         ["+x", "-y", "-z", "+z", "+x", "+y", "+x"]),
        (0x37A6, [2, 1, 2, 2, 3, 1, 3],
         ["+y", "-x", "-y", "-z", "+x", "-z", "+x"]),
        (0xE450, [0, 0, 4, 1, 1, 4, 0],
         ["+z", "+y", "-y", "+x", "-z", "+z", "+y"]),
        (0xAD3F, [3, 3, 3, 0, 1, 3, 4],
         ["-z", "+x", "-y", "-x", "+z", "-x", "+x"]),
        (0x6496, [2, 1, 4, 1, 2, 0, 1],
         ["+y", "-x", "+x", "-z", "-x", "-z", "+y"]),
    ]
    fail = 0
    prev = "+x"        # Table 30: the whole calibration sequence starts from +x
    back_words = []
    for word, exp_syms, exp_states in TABLE30:
        syms = word_to_symbols(word)
        states, prev = encode_word(word, prev)   # chain: continuous symbol stream
        ok_s = syms == exp_syms
        ok_w = states == exp_states
        back = symbols_to_word(syms)
        back_words.append(back)
        print(f"0x{word:04x} symbols {'OK ' if ok_s else 'BAD'} "
              f"states {'OK ' if ok_w else 'BAD'} demap {'OK ' if back == word else 'BAD'}")
        if not (ok_s and ok_w and back == word):
            fail += 1
            print("   got symbols:", syms, " expected:", exp_syms)
            print("   got states :", states, " expected:", exp_states)

    # exhaustive round-trip of the mapper / de-mapper
    for w in range(0x10000):
        s = word_to_symbols(w)
        if not demap_is_legal(s):
            print("illegal symbol group generated at 0x%04x" % w)
            fail += 1
            break
        if symbols_to_word(s) != w:
            print("mapper round-trip failure at 0x%04x -> 0x%04x"
                  % (w, symbols_to_word(s)))
            fail += 1
            break
    else:
        print("mapper/de-mapper exhaustive round-trip over all 65536 words: OK")

    # exhaustive symbol-encoder round-trip for every legal (prev, symbol) pair
    # note: symbol values 1xx are equivalent (flip==1), canonical decode is 4
    bad = 0
    for prev in STATE_NAMES:
        for sym in range(8):
            cur = encode_symbol(sym, prev)
            dec = decode_symbol(prev, cur)
            if sym >= 4:                      # 1xx: rotation/polarity don't care
                bad += 0 if (dec & 0b100) else 1
            else:
                bad += 0 if dec == sym else 1
    print("symbol encoder/decoder round-trip over all 48 pairs:", "OK" if bad == 0 else "FAILED")
    fail += bad

    # sync word / post sequence sanity
    sts, _ = encode_symbol_sequence(SYNC_WORD, "+x")
    print("sync word states from +x:", sts)

    sys.exit(1 if fail else 0)
