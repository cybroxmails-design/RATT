"""Zero-dependency pure-Python QR Code generator (ISO/IEC 18004, Byte mode, ECC Level L).

Produces a crisp PIL.Image for RATT PC (Windows & macOS) so iPhone (iOS) and Android
devices can scan the QR code to pair and synchronize over local Wi-Fi.
"""
from typing import List
from PIL import Image

# Reed-Solomon GF(256) with primitive polynomial 0x11D
_EXP = [0] * 512
_LOG = [0] * 256
_x = 1
for _i in range(255):
    _EXP[_i] = _x
    _LOG[_x] = _i
    _x <<= 1
    if _x & 0x100:
        _x ^= 0x11D
for _i in range(255, 512):
    _EXP[_i] = _EXP[_i - 255]


def _gf_mul(a: int, b: int) -> int:
    if a == 0 or b == 0:
        return 0
    return _EXP[_LOG[a] + _LOG[b]]


def _rs_generator(degree: int) -> List[int]:
    poly = [1]
    for i in range(degree):
        nxt = [0] * (len(poly) + 1)
        factor = _EXP[i]
        for j, coeff in enumerate(poly):
            nxt[j] ^= coeff
            nxt[j + 1] ^= _gf_mul(coeff, factor)
        poly = nxt
    return poly


def _rs_remainder(data: List[int], ec_len: int) -> List[int]:
    gen = _rs_generator(ec_len)
    rem = list(data) + [0] * ec_len
    for i in range(len(data)):
        coef = rem[i]
        if coef != 0:
            for j in range(1, len(gen)):
                rem[i + j] ^= _gf_mul(gen[j], coef)
    return rem[len(data):]


# Version table for Error Correction Level L (versions 1..10):
# (version, total_codewords, ec_per_block, num_blocks_g1, data_cw_g1, num_blocks_g2, data_cw_g2, align_centers)
_VERSION_SPECS_L = [
    (1, 26, 7, 1, 19, 0, 0, []),
    (2, 44, 10, 1, 34, 0, 0, [6, 18]),
    (3, 70, 15, 1, 55, 0, 0, [6, 22]),
    (4, 100, 20, 1, 80, 0, 0, [6, 26]),
    (5, 134, 26, 1, 108, 0, 0, [6, 30]),
    (6, 172, 18, 2, 68, 0, 0, [6, 34]),
    (7, 196, 20, 2, 78, 0, 0, [6, 22, 38]),
    (8, 242, 24, 2, 97, 0, 0, [6, 24, 42]),
    (9, 292, 30, 2, 116, 0, 0, [6, 26, 46]),
    (10, 346, 18, 2, 68, 2, 69, [6, 28, 50]),
]

# Precomputed 15-bit format info for ECC Level L (01) and masks 0..7
_FORMAT_INFO_L = [
    0x77C4, 0x72F3, 0x7DAA, 0x789D, 0x662F, 0x6318, 0x6C41, 0x6976,
]

# Precomputed 18-bit version info for versions 7..10
_VERSION_INFO = {
    7: 0x07C94,
    8: 0x085BC,
    9: 0x09A99,
    10: 0x0A4D3,
}


def encode_qr_matrix(text: str) -> List[List[bool]]:
    """Encode UTF-8 text into a boolean QR matrix (True = dark module)."""
    payload = text.encode("utf-8")
    spec = None
    for s in _VERSION_SPECS_L:
        ver, _, _, g1_b, g1_d, g2_b, g2_d, _ = s
        cap_bytes = g1_b * g1_d + g2_b * g2_d
        char_count_bits = 8 if ver <= 9 else 16
        needed_bits = 4 + char_count_bits + len(payload) * 8
        if needed_bits <= cap_bytes * 8:
            spec = s
            break
    if spec is None:
        raise ValueError("QR payload too long (max ~270 bytes)")

    ver, total_cw, ec_len, g1_b, g1_d, g2_b, g2_d, align_centers = spec
    data_cap = g1_b * g1_d + g2_b * g2_d

    # Build bit stream: Byte mode (0100) + length + payload + terminator + padding
    bits: List[int] = []

    def push_bits(val: int, count: int) -> None:
        for shift in range(count - 1, -1, -1):
            bits.append((val >> shift) & 1)

    push_bits(0b0100, 4)
    push_bits(len(payload), 8 if ver <= 9 else 16)
    for b in payload:
        push_bits(b, 8)

    rem_bits = data_cap * 8 - len(bits)
    push_bits(0, min(4, rem_bits))
    while len(bits) % 8 != 0:
        bits.append(0)

    data_cw: List[int] = []
    for i in range(0, len(bits), 8):
        byte_val = 0
        for j in range(8):
            byte_val = (byte_val << 1) | bits[i + j]
        data_cw.append(byte_val)

    pad_bytes = (0xEC, 0x11)
    pi = 0
    while len(data_cw) < data_cap:
        data_cw.append(pad_bytes[pi & 1])
        pi += 1

    # Split into blocks and compute Reed-Solomon EC codewords
    blocks_data: List[List[int]] = []
    blocks_ec: List[List[int]] = []
    idx = 0
    for _ in range(g1_b):
        blk = data_cw[idx:idx + g1_d]
        idx += g1_d
        blocks_data.append(blk)
        blocks_ec.append(_rs_remainder(blk, ec_len))
    for _ in range(g2_b):
        blk = data_cw[idx:idx + g2_d]
        idx += g2_d
        blocks_data.append(blk)
        blocks_ec.append(_rs_remainder(blk, ec_len))

    # Interleave data codewords then EC codewords
    final_cw: List[int] = []
    max_d = max(len(b) for b in blocks_data)
    for i in range(max_d):
        for b in blocks_data:
            if i < len(b):
                final_cw.append(b[i])
    for i in range(ec_len):
        for e in blocks_ec:
            final_cw.append(e[i])

    # Build matrix
    size = 17 + 4 * ver
    modules: List[List[bool]] = [[False] * size for _ in range(size)]
    is_func: List[List[bool]] = [[False] * size for _ in range(size)]

    def set_func(r: int, c: int, dark: bool) -> None:
        if 0 <= r < size and 0 <= c < size:
            modules[r][c] = dark
            is_func[r][c] = True

    def draw_finder(r0: int, c0: int) -> None:
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                r, c = r0 + dr, c0 + dc
                if 0 <= r < size and 0 <= c < size:
                    in_outer = 0 <= dr <= 6 and 0 <= dc <= 6
                    on_border = dr in (0, 6) or dc in (0, 6)
                    in_center = 2 <= dr <= 4 and 2 <= dc <= 4
                    set_func(r, c, in_outer and (on_border or in_center))

    draw_finder(0, 0)
    draw_finder(0, size - 7)
    draw_finder(size - 7, 0)

    # Timing patterns
    for i in range(8, size - 8):
        dark = (i % 2 == 0)
        set_func(6, i, dark)
        set_func(i, 6, dark)

    # Alignment patterns (skip only the 3 finder pattern corners, NOT timing patterns)
    for ar in align_centers:
        for ac in align_centers:
            if (ar <= 8 and ac <= 8) or (ar <= 8 and ac >= size - 9) or (ar >= size - 9 and ac <= 8):
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    dark = max(abs(dr), abs(dc)) != 1
                    set_func(ar + dr, ac + dc, dark)

    # Reserve format info areas & dark module
    for i in range(9):
        if i != 6:
            is_func[8][i] = True
            is_func[i][8] = True
    for i in range(8):
        is_func[8][size - 1 - i] = True
        is_func[size - 1 - i][8] = True
    set_func(size - 8, 8, True)

    # Version info (versions 7+)
    if ver in _VERSION_INFO:
        vbits = _VERSION_INFO[ver]
        for i in range(18):
            dark = bool((vbits >> i) & 1)
            r = i // 3
            c = size - 11 + (i % 3)
            set_func(r, c, dark)
            set_func(c, r, dark)

    # Place data bits in zigzag
    bit_stream: List[int] = []
    for cw in final_cw:
        for shift in range(7, -1, -1):
            bit_stream.append((cw >> shift) & 1)

    bi = 0
    upward = True
    col = size - 1
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if upward else range(size)
        for row in rows:
            for dc in (0, -1):
                c = col + dc
                if not is_func[row][c]:
                    bit = bit_stream[bi] if bi < len(bit_stream) else 0
                    bi += 1
                    modules[row][c] = bool(bit)
        upward = not upward
        col -= 2

    # Evaluate all 8 ISO/IEC 18004 masks and pick the one with lowest visual penalty
    mask_fns = [
        lambda r, c: (r + c) % 2 == 0,
        lambda r, c: r % 2 == 0,
        lambda r, c: c % 3 == 0,
        lambda r, c: (r + c) % 3 == 0,
        lambda r, c: ((r // 2) + (c // 3)) % 2 == 0,
        lambda r, c: ((r * c) % 2) + ((r * c) % 3) == 0,
        lambda r, c: (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
        lambda r, c: (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
    ]

    def _apply_mask_and_fmt(mid: int) -> List[List[bool]]:
        fn = mask_fns[mid]
        m = [row[:] for row in modules]
        for r in range(size):
            for c in range(size):
                if not is_func[r][c] and fn(r, c):
                    m[r][c] = not m[r][c]
        fmt = _FORMAT_INFO_L[mid]
        for i in range(6):
            bit = bool((fmt >> (14 - i)) & 1)
            m[8][i] = bit
            m[size - 1 - i][8] = bit
        m[8][7] = bool((fmt >> 8) & 1)
        m[size - 7][8] = bool((fmt >> 8) & 1)
        m[8][8] = bool((fmt >> 7) & 1)
        m[8][size - 8] = bool((fmt >> 7) & 1)
        m[7][8] = bool((fmt >> 6) & 1)
        m[8][size - 7] = bool((fmt >> 6) & 1)
        for i in range(6):
            bit = bool((fmt >> (5 - i)) & 1)
            m[5 - i][8] = bit
            m[8][size - 6 + i] = bit
        return m

    def _penalty(m: List[List[bool]]) -> int:
        score = 0
        for r in range(size):
            run_c = 1
            for c in range(1, size):
                if m[r][c] == m[r][c - 1]:
                    run_c += 1
                else:
                    if run_c >= 5:
                        score += 3 + (run_c - 5)
                    run_c = 1
            if run_c >= 5:
                score += 3 + (run_c - 5)
        for c in range(size):
            run_r = 1
            for r in range(1, size):
                if m[r][c] == m[r - 1][c]:
                    run_r += 1
                else:
                    if run_r >= 5:
                        score += 3 + (run_r - 5)
                    run_r = 1
            if run_r >= 5:
                score += 3 + (run_r - 5)
        for r in range(size - 1):
            for c in range(size - 1):
                v = m[r][c]
                if v == m[r][c + 1] == m[r + 1][c] == m[r + 1][c + 1]:
                    score += 3
        dark_cnt = sum(1 for r in range(size) for c in range(size) if m[r][c])
        pct = (dark_cnt * 100) // (size * size)
        score += (abs(pct - 50) // 5) * 10
        return score

    best_mat = None
    best_score = 10**9
    for mid in range(8):
        cand = _apply_mask_and_fmt(mid)
        sc = _penalty(cand)
        if sc < best_score:
            best_score = sc
            best_mat = cand

    return best_mat


def render_qr_pil_image(text: str, box_size: int = 6, border: int = 4) -> Image.Image:
    """Render `text` as a high-contrast black-on-white PIL Image."""
    matrix = encode_qr_matrix(text)
    n = len(matrix)
    img_size = (n + 2 * border) * box_size
    img = Image.new("RGB", (img_size, img_size), "white")
    px = img.load()
    for r in range(n):
        for c in range(n):
            if matrix[r][c]:
                y0 = (r + border) * box_size
                x0 = (c + border) * box_size
                for dy in range(box_size):
                    for dx in range(box_size):
                        px[x0 + dx, y0 + dy] = (0, 0, 0)
    return img
