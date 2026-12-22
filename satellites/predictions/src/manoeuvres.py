"""Find manoeuvres in a precise orbit: jumps in the semi-major axis
averaged over each revolution (node to node, with interpolated crossings,
so the large twice-per-revolution J2 oscillation averages out)."""
import numpy as np


def orbit_means(sec, xs, mu):
    r = np.linalg.norm(xs[:, :3], axis=1)
    v = np.linalg.norm(xs[:, 3:], axis=1)
    a = 1.0 / (2.0 / r - v * v / mu)
    z = xs[:, 2]
    k = np.where((z[:-1] < 0) & (z[1:] >= 0) & (np.diff(sec) < 30))[0]
    tc = sec[k] - z[k] * (sec[k + 1] - sec[k]) / (z[k + 1] - z[k])   # crossing times
    ac = np.interp(tc, sec, a)
    out_t, out_a = [], []
    for n in range(len(k) - 1):
        i0, i1 = k[n] + 1, k[n + 1]
        if sec[i1 + 1] - sec[i0 - 1] > 3 * 3600 or i1 - i0 < 10 or np.any(np.diff(sec[i0 - 1:i1 + 2]) > 30):
            continue
        t = np.concatenate([[tc[n]], sec[i0:i1 + 1], [tc[n + 1]]])
        y = np.concatenate([[ac[n]], a[i0:i1 + 1], [ac[n + 1]]])
        out_t.append(0.5 * (tc[n] + tc[n + 1]))
        out_a.append(np.trapezoid(y, t) / (tc[n + 1] - tc[n]))
    return np.array(out_t), np.array(out_a)


def find(sec, xs, mu, threshold=15.0, window=86400.0, stormy=None, storm_threshold=60.0):
    """[(time, step in metres)]: places where the revolution-mean semi-major
    axis steps. Lines are fitted to one day before and one day after each
    revolution; a manoeuvre shows as a gap between them. The per-revolution
    means still wobble by about 10 m (the Earth's uneven gravity), which is
    why a step is looked for over a day rather than between revolutions.
    A strong storm drops a low orbit by 100 m in half a day, which looks
    like a step too; where stormy(t) is true, a step must exceed
    storm_threshold."""
    t, a = orbit_means(sec, xs, mu)
    step = np.full(len(t), np.nan)
    for k in range(len(t)):
        w = (np.abs(t - t[k]) <= window) & (np.abs(t - t[k]) > 1)
        if (w & (t < t[k])).sum() < 8 or (w & (t > t[k])).sum() < 8:
            continue
        x = (t[w] - t[k]) / window
        after = (x > 0).astype(float)
        # a line, a change of slope (drag changing, as in a storm), a
        # curvature, and a step (a manoeuvre); only the step is kept
        A = np.stack([np.ones_like(x), x, x * after, x * x, after], 1)
        coef = np.linalg.lstsq(A, a[w], rcond=None)[0]
        step[k] = coef[4]
    out = []
    for k in range(1, len(t) - 1):
        s = step[k]
        limit = storm_threshold if stormy is not None and stormy(t[k]) else threshold
        if np.isfinite(s) and abs(s) > limit and abs(s) >= np.nanmax(np.abs(step[max(0, k - 8):k + 9])):
            out.append((float(t[k]), float(s)))
    return out, (t, a)
