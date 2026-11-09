"""Two routes to `Blur::iir_warmup`'s integer, neither of them the engine's.

`iir_band.py` asks the engine how many warm-up rows it used and compares the
answer to these. A number checked against itself is not checked, so the two
routes here are deliberately different kinds of computation:

  * `warmup` -- the same thing the engine does, iterated: three basis seeds of
    the homogeneous recurrence, combined in quadrature, until the norm falls
    under `eps`. Same method, so it catches a transcription error in the
    coefficients and nothing else.
  * `warmup_by_roots` -- the *eigenvalue* of the companion matrix, from
    `numpy.roots` on the characteristic cubic. Different method entirely: it
    never iterates a row, so it catches a wrong loop (an off-by-one in the row
    count, seeds that are not a basis, a norm taken of the wrong thing).

They agree to within a row or two, and that gap is real rather than sloppy: the
loop measures the *norm of the response* at each row, which is the dominant
root's power times a constant that depends on the seeds, and the root route
drops the constant. The loop's answer is the safe one -- it is the one that is
big enough.
"""
from __future__ import annotations

import numpy as np


def yvv_coeffs(sigma: float) -> tuple[float, float, float, float]:
    """`core/numeric.cpp`'s `yvv_coeffs`, transcribed: (B, B1, B2, B3).

    Young & van Vliet's recursive Gaussian. A transcription and not a second
    derivation, on purpose -- if the engine's coefficients move, this file has
    to move with them, and a copy that is checked against the engine is how a
    silent change gets caught.
    """
    q = 0.98711 * sigma - 0.96330 if sigma >= 2.5 else 3.97156 - 4.14554 * np.sqrt(1.0 - 0.26891 * sigma)
    b0 = 1.57825 + 2.44413 * q + 1.4281 * q * q + 0.422205 * q * q * q
    b1 = 2.44413 * q + 2.85619 * q * q + 1.26661 * q * q * q
    b2 = -(1.4281 * q * q + 1.26661 * q * q * q)
    b3 = 0.422205 * q * q * q
    return 1.0 - (b1 + b2 + b3) / b0, b1 / b0, b2 / b0, b3 / b0


def warmup(sigma: float, eps: float, cap: int) -> int:
    """Rows until the seed mismatch has decayed below `eps` (the engine's loop)."""
    if not sigma >= 3.0:  # below the crossover this is FIR and has no warm-up
        return 0
    _, b1, b2, b3 = yvv_coeffs(sigma)
    w1, w2, w3 = np.eye(3)
    for n in range(1, cap + 1):
        cur = b1 * w1 + b2 * w2 + b3 * w3
        w3, w2, w1 = w2, w1, cur
        if float(np.linalg.norm(cur)) <= eps:
            return n
    return cap


def warmup_by_roots(sigma: float, eps: float) -> int:
    """Rows from the dominant root of `z^3 = b1 z^2 + b2 z + b3`.

    The response to a seed mismatch is a linear combination of the roots raised
    to the row index, so it falls like `rho^n` with `rho` the largest modulus;
    the constant in front is what the loop measures and this route does not.
    """
    if not sigma >= 3.0:  # below the crossover this is FIR and has no warm-up
        return 0
    _, b1, b2, b3 = yvv_coeffs(sigma)
    roots = np.roots([1.0, -b1, -b2, -b3])
    rho = float(np.max(np.abs(roots)))
    if not 0.0 < rho < 1.0:
        return 1
    return int(np.ceil(np.log(eps) / np.log(rho)))
