"""Draw the figures of the explanation page into web/img/about/.
Real data come from web/data, data/ and out/about (src/about_data.py);
the drawings that are only schematic say so in their captions."""
import json, re, os
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Circle, Ellipse, Polygon, Arc, Rectangle
from PIL import Image, ImageFilter

W = "/work"
OUT = f"{W}/web/img/about"
os.makedirs(OUT, exist_ok=True)
INK, MUTED, LINE = "#1d1d1f", "#6b6b70", "#dcdad3"
BLUE, ORANGE, GREEN, PURPLE, RED, GREY = "#1f4fa3", "#c0560e", "#1c7f3b", "#9f37b8", "#d12b3f", "#999999"
SEA, LAND = "#d5e3f2", "#a9c3de"
plt.rcParams.update({
    "font.size": 13, "font.family": "sans-serif", "mathtext.fontset": "cm", "text.color": INK,
    "axes.edgecolor": LINE, "axes.labelcolor": INK, "axes.spines.top": False, "axes.spines.right": False,
    "xtick.color": MUTED, "ytick.color": MUTED, "axes.grid": True, "grid.color": "#ebe9e2", "grid.linewidth": 1,
    "axes.axisbelow": True, "svg.fonttype": "path", "lines.linewidth": 2, "legend.frameon": False})
M = 18  # size of the mathematical symbols


def save(fig, name):
    fig.savefig(f"{OUT}/{name}.svg", bbox_inches="tight", pad_inches=0.12, dpi=160)
    plt.close(fig)
    print(name)


def drawing(w, h, xlim, ylim):
    fig, ax = plt.subplots(figsize=(w, h))
    ax.set_xlim(xlim); ax.set_ylim(ylim); ax.set_aspect("equal"); ax.axis("off")
    return fig, ax


def arrow(ax, a, b, color=INK, lw=2.4, ls="-", z=5, head=16):
    ax.annotate("", xy=b, xytext=a, zorder=z,
                arrowprops=dict(arrowstyle="-|>", color=color, lw=lw, ls=ls, shrinkA=0, shrinkB=0, mutation_scale=head))


def sat(ax, p, r=0.07, z=8):
    ax.add_patch(Circle(p, r, color=INK, zorder=z))


def polar(r, deg, c=(0, 0)):
    return np.array([c[0] + r * np.cos(np.radians(deg)), c[1] + r * np.sin(np.radians(deg))])


# ---------------------------------------------------------------- drawings

def falling():
    fig, ax = drawing(7.6, 4.6, (-3.2, 4.6), (-1.5, 3.2))
    ax.add_patch(Circle((0, 0), 1.35, fc=SEA, ec=LAND, lw=1.5))
    ax.add_patch(Circle((0, 0), 2.1, fc="none", ec=BLUE, lw=2, ls=(0, (5, 4))))
    p = polar(2.1, 62); t = polar(1, -28)
    ax.plot(*np.array([p - 0.2 * t, p + 3.1 * t]).T, color=GREY, lw=1.6, ls=":")
    arrow(ax, (0, 0), p, MUTED, 1.8)
    arrow(ax, p, p + 1.45 * t, GREEN)
    arrow(ax, p, p - 0.95 * polar(1, 62), RED)
    sat(ax, p); sat(ax, (0, 0), 0.04)
    ax.text(*(polar(1.0, 62) + [-0.3, 0.05]), r"$\mathbf{r}$", size=M, color=MUTED)
    ax.text(*(p + 1.1 * t + [0.05, 0.16]), r"$\mathbf{v}$", size=M, color=GREEN)
    ax.text(*(p - 0.8 * polar(1, 62) + [0.14, -0.04]), r"$\mathbf{a}$", size=M, color=RED)
    ax.text(2.15, 2.0, "where it would go\nwithout gravity", color=MUTED, size=12, va="center")
    ax.text(2.2, -0.35, "where it goes:\nit keeps falling\naround the Earth", color=BLUE, size=12, va="center")
    ax.text(0, -0.45, "Earth", ha="center", color=MUTED)
    ax.text(p[0] - 0.02, p[1] + 0.24, "satellite", ha="center")
    save(fig, "falling")


def steps():
    # A real calculation, with steps far too long so that they can be seen.
    def path(n, total):
        r, v, h = np.array([1.0, 0.0]), np.array([0.0, 1.0]), total / n
        pts = [r]
        for _ in range(n):
            r, v = r + h * v, v - h * r / np.linalg.norm(r) ** 3
            pts.append(r)
        return np.array(pts)
    fig, axs = plt.subplots(1, 2, figsize=(7.8, 3.9))
    for ax, n, name in zip(axs, (8, 60), ("8 long steps", "60 short steps")):
        ax.set_aspect("equal"); ax.axis("off"); ax.set_xlim(-2.0, 1.45); ax.set_ylim(-0.6, 2.1)
        ax.add_patch(Circle((0, 0), 0.62, fc=SEA, ec=LAND, lw=1.5))
        a = np.linspace(0, np.pi, 200)
        ax.plot(np.cos(a), np.sin(a), color=GREY, lw=5, alpha=.45, solid_capstyle="round")
        p = path(n, np.pi)
        ax.plot(*p.T, color=BLUE, lw=2, marker="o", ms=6 if n < 20 else 3)
        ax.set_title(name, size=13, y=0.98)
        if n < 20:
            ax.text(p[1, 0] + .1, 0.1 + p[1, 1] - .3, r"$\mathbf{v}\,\Delta t$", size=M - 2)
    axs[0].text(-1.95, -.42, "grey: the true orbit", color=MUTED, size=12)
    fig.subplots_adjust(wspace=0.02)
    save(fig, "steps")


def sphere_points(lon0=-25, lat0=22):
    """Orthographic view: rows give screen x, screen y and depth."""
    lo, la = np.radians(lon0), np.radians(lat0)
    x = [-np.sin(lo), np.cos(lo), 0]
    z = [np.cos(la) * np.cos(lo), np.cos(la) * np.sin(lo), np.sin(la)]
    return np.array([x, np.cross(z, x), z])


def ll(lat, lon, r=1.0):
    la, lo = np.radians(lat), np.radians(lon)
    return np.array([r * np.cos(la) * np.cos(lo), r * np.cos(la) * np.sin(lo), r * np.sin(la) * np.ones_like(lo)])


def latlon():
    V = sphere_points(22, 18)
    pr = lambda p: (V @ p)[:2]
    fig, ax = drawing(7.4, 5.2, (-1.75, 3.1), (-1.15, 2.1))
    ax.add_patch(Circle((0, 0), 1, fc=SEA, ec=LAND, lw=1.5, alpha=.8))
    t = np.linspace(-180, 180, 400)
    def curve(p, **k):
        q = V @ p
        for mask, style in ((q[2] >= 0, "-"), (q[2] < 0, ":")):
            a = np.where(mask, q[0], np.nan); b = np.where(mask, q[1], np.nan)
            ax.plot(a, b, ls=style, **k)
    curve(ll(0 * t, t), color=MUTED, lw=1.4)
    curve(ll(np.linspace(-90, 90, 400), 0 * t - 5), color=MUTED, lw=1.4)
    lat, lon, r = 44, 55, 2.0
    curve(ll(np.linspace(0, lat, 100), 0 * np.linspace(0, 1, 100) + lon), color=ORANGE, lw=2.6)
    curve(ll(np.zeros(100), np.linspace(-5, lon, 100)), color=GREEN, lw=2.6)
    S = pr(ll(lat, lon, r)); G = pr(ll(lat, lon)); E = pr(ll(0, lon)); O = np.zeros(2)
    ax.plot(*np.array([O, E]).T, color=MUTED, lw=1.2, ls="--"); ax.plot(*np.array([O, pr(ll(0, -5))]).T, color=MUTED, lw=1.2, ls="--")
    arrow(ax, O, S, INK)
    a = np.linspace(0, lat, 50); arc = np.array([pr(ll(k, lon, .42)) for k in a]); ax.plot(*arc.T, color=ORANGE, lw=2)
    a = np.linspace(-5, lon, 50); arc = np.array([pr(ll(0, k, .36)) for k in a]); ax.plot(*arc.T, color=GREEN, lw=2)
    ax.plot(*np.array([pr(ll(90, 0)), pr(ll(90, 0, 1.28))]).T, color=MUTED, lw=1.4)
    sat(ax, S, .05); sat(ax, G, .03); sat(ax, O, .025)
    q = polar(1, 205)
    arrow(ax, O, q, MUTED, 1.6); ax.text(-.52, -.1, "$R$", size=M, color=MUTED)
    mid = (S + G) / 2
    ax.text(mid[0] - .16, mid[1] + .06, "$r$", size=M)
    ph = pr(ll(lat * .45, lon, .54)); ax.text(ph[0] - .02, ph[1] - .04, r"$\varphi$", size=M, color=ORANGE)
    lm = pr(ll(0, 22, .5)); ax.text(lm[0] - .05, lm[1] - .09, r"$\lambda$", size=M, color=GREEN)
    ax.text(S[0] + .1, S[1] + .02, "satellite", va="center")
    ax.annotate("latitude $\\varphi$:\nhow far north", xy=pr(ll(30, lon)), xytext=(1.55, .62), color=ORANGE, size=12.5, va="center",
                arrowprops=dict(arrowstyle="-", color=ORANGE, lw=.9))
    ax.annotate("longitude $\\lambda$:\nhow far east of Greenwich", xy=pr(ll(0, 25)), xytext=(1.3, -.72), color=GREEN, size=12.5, va="center",
                arrowprops=dict(arrowstyle="-", color=GREEN, lw=.9))
    ax.text(-1.72, 1.75, "$r$: distance from the Earth's centre\n$R$: the Earth's radius", size=12.5, va="top")
    ax.text(*(pr(ll(90, 0, 1.33)) + [0, .02]), "north", ha="center", color=MUTED, size=11)
    save(fig, "latlon")


# ---------------------------------------------------------- gravity field

def legendre(nmax, s):
    """Normalised associated Legendre functions, P[n][m] at s = sin(lat)."""
    c = np.sqrt(1 - s * s)
    P = {(0, 0): np.ones_like(s)}
    for m in range(1, nmax + 1):
        P[m, m] = (np.sqrt(3) if m == 1 else np.sqrt((2 * m + 1) / (2 * m))) * c * P[m - 1, m - 1]
    for m in range(0, nmax + 1):
        for n in range(m + 1, nmax + 1):
            a = np.sqrt((4 * n * n - 1) / (n * n - m * m))
            b = np.sqrt(((n - 1) ** 2 - m * m) / (4 * (n - 1) ** 2 - 1)) if n - 1 > m else 0
            P[n, m] = a * (s * P[n - 1, m] - (b * P[n - 2, m] if n - 2 >= m else 0))
    return P


def patterns():
    V = sphere_points(20, 25)
    g = np.linspace(-1, 1, 240)
    X, Y = np.meshgrid(g, g); R2 = X * X + Y * Y
    Z = np.sqrt(np.clip(1 - R2, 0, None))
    P3 = np.einsum("ji,jkl->ikl", V, np.array([X, Y, Z]))
    lat, lon = np.arcsin(np.clip(P3[2], -1, 1)), np.arctan2(P3[1], P3[0])
    P = legendre(10, np.sin(lat))
    fig, axs = plt.subplots(1, 4, figsize=(8, 2.6))
    for ax, (n, m, t) in zip(axs, [(2, 0, "flattening"), (2, 2, "oval equator"), (3, 0, "pear shape"), (10, 5, "finer pattern")]):
        f = P[n, m] * np.cos(m * lon)
        f = np.where(R2 <= 1, f / np.nanmax(np.abs(np.where(R2 <= 1, f, 0))), np.nan)
        ax.imshow(f, extent=(-1, 1, -1, 1), origin="lower", cmap="RdBu_r", vmin=-1.15, vmax=1.15, interpolation="bilinear")
        ax.add_patch(Circle((0, 0), 1, fc="none", ec=MUTED, lw=1.2))
        ax.set_title(f"$n={n},\\ m={m}$", size=14); ax.text(0, -1.2, t, ha="center", va="top", size=12, color=MUTED)
        ax.set_xlim(-1.08, 1.08); ax.set_ylim(-1.4, 1.05); ax.axis("off")
    fig.subplots_adjust(wspace=.08)
    save(fig, "patterns")


def coast():
    im = Image.open(f"{W}/web/earth.jpg").convert("RGB").resize((720, 360)).filter(ImageFilter.GaussianBlur(1))
    a = np.asarray(im).astype(float)
    land = (a[..., 0] + 0.6 * a[..., 1] - 1.1 * a[..., 2]) > 6
    ice = a.min(-1) > 150
    return np.flipud((land | ice).astype(float))


def geoid():
    C = {}
    for l in open(f"{W}/check/GRACEFO-1-2024-05-10-measured/coef.txt"):
        n, m, c, s = l.split(); C[int(n), int(m)] = (float(c), float(s))
    # the flattening itself, as the standard ellipsoid has it (GRS80)
    C[2, 0] = (C[2, 0][0] + 4.84166854896e-4, 0); C[4, 0] = (C[4, 0][0] - 7.90304054e-7, 0)
    lat = np.radians(np.linspace(-89.5, 89.5, 180)); lon = np.radians(np.linspace(-179.5, 179.5, 360))
    P = legendre(40, np.sin(lat))
    mask = coast()
    fig, axs = plt.subplots(3, 1, figsize=(6.6, 9.6), constrained_layout=True)
    for ax, top in zip(axs, (3, 10, 40)):
        N = np.zeros((180, 360))
        for (n, m), (c, s) in C.items():
            if 2 <= n <= top:
                N += np.outer(P[n, m], c * np.cos(m * lon) + s * np.sin(m * lon))
        N *= 6378136.46
        im = ax.imshow(N, extent=(-180, 180, -90, 90), origin="lower", cmap="RdBu_r", vmin=-100, vmax=100, interpolation="bilinear")
        ax.contour(np.linspace(-179.75, 179.75, 720), np.linspace(-89.75, 89.75, 360), mask, [.5], colors=INK, linewidths=.6, alpha=.75)
        ax.set_title({3: "adding up patterns to $n=3$", 10: "to $n=10$", 40: "to $n=40$, as in our calculations"}[top], size=13, loc="left")
        ax.set_xticks([]); ax.set_yticks([]); ax.grid(False)
        print("geoid", top, N.min().round(), N.max().round())
    cb = fig.colorbar(im, ax=axs, shrink=.35, aspect=18); cb.outline.set_visible(False); cb.set_label("height of sea level (m)")
    save(fig, "geoid")


def tide():
    fig, ax = drawing(8, 3.8, (-1.6, 6.9), (-1.5, 2.3))
    ax.add_patch(Circle((0, 0), .95, fc=SEA, ec=LAND, lw=1.5))
    O, S, Mo = np.array([0, 0.]), polar(1.75, 72), np.array([6.1, 0.])
    ax.add_patch(Circle(Mo, .33, fc="#e5e2da", ec=GREY))
    arrow(ax, O, Mo - [.33, 0], MUTED, 1.8); arrow(ax, O, S, INK, 1.8); arrow(ax, S, Mo + .33 * (S - Mo) / np.linalg.norm(S - Mo), MUTED, 1.8, "--")
    for p in (O, S):
        u = (Mo - p) / np.linalg.norm(Mo - p); arrow(ax, p, p + u * (1.15 if p is S else .95), PURPLE, 4.2, z=7, head=20)
    sat(ax, S); sat(ax, O, .04)
    ax.text(3.2, -.32, r"$\mathbf{s}$", size=M, color=MUTED); ax.text(.02, .95, r"$\mathbf{r}$", size=M)
    ax.text(3.6, .98, r"$\mathbf{s}-\mathbf{r}$", size=M, color=MUTED)
    ax.text(-.1, 2.0, "satellite", ha="left"); ax.text(0, -.55, "Earth", ha="center", color=MUTED); ax.text(6.1, -.65, "Moon", ha="center", color=MUTED)
    ax.text(.75, -1.25, "purple: the Moon's pull on the satellite and on the Earth", color=PURPLE, size=12)
    save(fig, "tide")


def shadow():
    fig, ax = drawing(8, 3.6, (-4.6, 4.2), (-1.9, 1.9))
    ax.add_patch(Polygon([(0, 1), (4.2, .93), (4.2, -.93), (0, -1)], fc="#c9c7c1", ec="none"))
    for y in np.linspace(-1.7, 1.7, 8):
        arrow(ax, (-4.5, y), (-3.3, y), "#d69a00", 1.6, head=12)
    ax.text(-4.5, 1.88, "sunlight", color="#8a6400", va="bottom")
    ax.add_patch(Circle((0, 0), 1, fc=SEA, ec=LAND, lw=1.5)); ax.add_patch(Circle((0, 0), 1.4, fc="none", ec=BLUE, lw=1.6, ls=(0, (5, 4))))
    p, q = polar(1.4, 125), polar(1.4, 8)
    sat(ax, p); sat(ax, q); arrow(ax, p, p + [.95, 0], ORANGE)
    ax.text(p[0] + .25, p[1] + .13, r"$\mathbf{a}$", size=M, color=ORANGE)
    ax.text(p[0] - .12, p[1] + .1, r"in sunlight, $\nu=1$", ha="right"); ax.text(q[0] + .16, q[1], r"in shadow, $\nu=0$", va="center")
    ax.text(0, -.1, "Earth", ha="center", color=MUTED)
    save(fig, "shadow")


def drag():
    fig, ax = drawing(8, 3.0, (-4.2, 4.2), (-1.45, 1.6))
    rng = np.random.default_rng(3)
    for x, y in zip(rng.uniform(-.2, 4, 70), rng.uniform(-1.3, 1.3, 70)):
        if x > .9 or abs(y) > .8:
            ax.add_patch(Circle((x, y), .035, color=GREY))
    ax.add_patch(Rectangle((-1.1, -.55), 1.5, 1.1, fc="#f0eee7", ec=INK, lw=1.8))
    ax.add_patch(Ellipse((.4, 0), .34, 1.1, fc="#cfdcf3", ec=BLUE, lw=2))
    ax.text(.4, 0, "$A$", size=M, color=BLUE, ha="center", va="center"); ax.text(-.4, 0, "$m$", size=M, ha="center", va="center")
    arrow(ax, (.6, 0), (2.1, 0), GREEN); ax.text(1.95, .16, r"$\mathbf{v}'$", size=M, color=GREEN)
    arrow(ax, (-1.1, 0), (-2.2, 0), RED); ax.text(-2.1, .16, r"$\mathbf{a}$", size=M, color=RED)
    ax.text(2.6, 1.42, r"thin air, density $\rho$", color=MUTED, ha="center"); ax.text(-3.0, -.55, "the air slows\nthe satellite", color=RED, size=12, ha="center", va="top")
    save(fig, "drag")


def ahead():
    fig, ax = drawing(7.2, 4.3, (-3.4, 3.6), (-.2, 3.1))
    ax.add_patch(Circle((0, 0), 1.45, fc=SEA, ec=LAND, lw=1.5)); ax.text(0, .55, "Earth", ha="center", color=MUTED)
    a = np.radians(np.linspace(0, 180, 200))
    ax.plot(2.6 * np.cos(a), 2.6 * np.sin(a), color=INK, lw=2)
    th = np.linspace(150, 48, 200); rr = np.linspace(2.6, 2.2, 200)
    ax.plot(rr * np.cos(np.radians(th)), rr * np.sin(np.radians(th)), color=BLUE, lw=2.2, ls="--")
    sat(ax, polar(2.6, 78), .09); ax.add_patch(Circle(polar(2.2, 48), .09, color=BLUE, zorder=8)); sat(ax, polar(2.6, 150), .06)
    ax.text(*(polar(2.6, 78) + [.1, .17]), "real satellite", ha="center")
    ax.text(*(polar(2.2, 48) + [1.0, .3]), "prediction:\nlower, and ahead", color=BLUE, ha="left", va="center", size=12.5)
    ax.text(*(polar(2.6, 150) + [-.1, .12]), "same start", ha="right", color=MUTED, size=12)
    save(fig, "ahead")


def rtn():
    fig, ax = drawing(7.6, 3.7, (-3.4, 4.9), (-1.6, 1.95))
    t = np.linspace(58, 122, 100); c = (0, -5)
    ax.plot(*np.array([polar(5, k, c) for k in t]).T, color=GREY, lw=1.8, ls=(0, (5, 4)))
    P = np.array([2.1, .55])
    arrow(ax, (0, 0), (0, 1.5), GREEN); arrow(ax, (0, 0), (3.0, 0), BLUE); arrow(ax, (0, 0), (-1.0, -.95), ORANGE)
    ax.plot([P[0], P[0]], [0, P[1]], color=GREEN, lw=1.4, ls=":"); arrow(ax, (0, 0), P, RED, 2.2)
    sat(ax, (0, 0), .09); ax.add_patch(Circle(P, .09, fc="white", ec=INK, lw=2, zorder=8))
    ax.text(.1, 1.45, "radial (up)", color=GREEN); ax.text(3.1, 0, "along-track\n(forward)", color=BLUE, ha="left", va="center")
    ax.text(-1.05, -1.12, "cross-track (to the side)", color=ORANGE, ha="center", va="top")
    ax.text(P[0] + .16, P[1] + .05, "prediction"); ax.text(-.15, .14, "real satellite", ha="right"); ax.text(1.0, .42, "error", color=RED)
    save(fig, "rtn")


def fit():
    x = np.linspace(0, 10, 13); f = lambda x: 1.2 * np.sin(x * .9 + .3) + .12 * x
    X = np.linspace(0, 10, 300)
    fig, axs = plt.subplots(1, 2, figsize=(8, 2.9), sharey=True)
    for ax, g, name in ((axs[0], lambda x: 1.0 * np.sin(x * .83 + .9) + .02 * x + .3, "first guess"), (axs[1], f, "after adjusting the start")):
        ax.vlines(x, f(x), g(x), color=RED, lw=2); ax.plot(X, g(X), color=BLUE); ax.plot(x, f(x), "o", color=INK, ms=6)
        ax.set_title(name, size=13); ax.set_xticks([]); ax.set_yticks([]); ax.set_xlabel("last 24 hours", color=MUTED); ax.grid(False)
    axs[0].text(0, 2.75, "dots: measured positions", size=12); axs[0].set_ylim(-1.5, 3.2)
    axs[0].text(9.9, -1.35, "red: misfit", color=RED, size=12, ha="right")
    save(fig, "fit")


# ------------------------------------------------------------- real data

def forces():
    names = ["round Earth", "uneven Earth", "Moon", "Sun", "air", "sunlight"]
    val = [8.48, 1.40e-2, 8.2e-7, 3.0e-7, 2.6e-7, 2.9e-8]
    fig, ax = plt.subplots(figsize=(7.6, 3.2))
    y = np.arange(6)[::-1]
    ax.hlines(y, 1e-9, val, color="#c9d6ec", lw=3); ax.plot(val, y, "o", color=BLUE, ms=9)
    for a, b, t in zip(val, y, ["8.5", "0.014", "0.0000008", "0.0000003", "0.0000003", "0.00000003"]):
        ax.text(a * 1.9, b, t, va="center", size=12.5)
    ax.set_xscale("log"); ax.set_xlim(1e-9, 1.5e3); ax.set_yticks(y, names, color=INK); ax.tick_params(length=0); ax.grid(axis="y", visible=False)
    ax.set_xlabel("acceleration (m/s²); each step on this scale is 10 times the one before"); ax.set_xticks([1e-8, 1e-6, 1e-4, 1e-2, 1])
    save(fig, "forces")


def profile():
    p = np.loadtxt(f"{W}/out/about/profile.txt")
    fig, ax = plt.subplots(figsize=(7.4, 4.6))
    for k, c, t, dy in ((1, GREY, "Dec 2019: calm Sun", 0), (2, BLUE, "28 Apr 2024: active Sun", 0), (3, RED, "11 May 2024: the storm", 0)):
        ax.plot(p[:, k], p[:, 0], color=c, label=t)
    ax.axhline(490, color=INK, lw=1, ls=(0, (4, 4))); ax.text(1.1e-9, 500, "GRACE-FO, 490 km", ha="right", va="bottom", size=12)
    ax.set_xscale("log"); ax.set_xlim(8e-16, 3e-9); ax.set_ylim(150, 1000)
    ax.set_xlabel("air density (kg/m³), according to NRLMSISE-00"); ax.set_ylabel("height (km)"); ax.legend(loc="upper right", fontsize=12)
    save(fig, "profile")


def storm():
    s = np.loadtxt(f"{W}/out/about/storm.txt")
    meta = json.load(open(f"{W}/web/data/meta.json"))["spaceweather"]
    fig, axs = plt.subplots(2, 1, figsize=(7.8, 6.0), sharex=True, gridspec_kw=dict(height_ratios=[1, 2], hspace=.16))
    i0 = meta["days"].index("2024-05-08")
    kp = np.array(meta["kp"][i0:i0 + 8], float).ravel()
    axs[0].bar(8 + np.arange(64) / 8 + 1 / 16, kp, width=.105, color=[RED if k >= 6 else ORANGE if k >= 4 else "#b7c9c0" for k in kp])
    axs[0].set_ylim(0, 9.5); axs[0].set_yticks([0, 3, 6, 9]); axs[0].set_title("Kp: how disturbed the Earth's magnetic field was, 0 to 9", loc="left", size=12.5)
    n = 94  # minutes in a turn around the Earth
    for k, c, t, lw in ((2, "#5b86d6", "NRLMSISE-00", 1.7), (3, ORANGE, "DTM2000", 1.7), (4, GREEN, "JB2008", 1.7), (1, PURPLE, "measured by GRACE-FO", 2.8)):
        y = np.convolve(s[:, k], np.ones(n) / n, "valid"); x = 8 + np.convolve(s[:, 0], np.ones(n) / n, "valid")
        base = s[s[:, 0] < 2, k].mean()
        axs[1].plot(x, y / base, color=c, lw=lw, label=t)
        print("storm", t, (y / base).max().round(2))
    axs[1].set_ylim(0, None); axs[1].set_title("Air density at GRACE-FO, compared with 8–9 May (= 1)", loc="left", size=12.5)
    axs[1].set_xlim(8, 16); axs[1].set_xticks(range(8, 17)); axs[1].set_xlabel("May 2024"); axs[1].legend(fontsize=12)
    for a in axs: a.grid(axis="x", visible=False)
    save(fig, "storm")


def load_errors():
    m = json.load(open(f"{W}/web/data/meta.json"))
    S = [s["id"] for s in m["sats"]]; R = [r["id"] for r in m["runs"]]
    E = np.fromfile(f"{W}/web/data/errors.bin", np.float32).reshape(len(S), len(m["cutoffs"]), len(R), len(m["leads"]), 3) / 1e3
    return m, S, R, E, np.arange(len(m["leads"])) / 72


def graph():
    """From one prediction, to many, to their median."""
    m, S, R, E, t = load_errors()
    T = np.linalg.norm(E[S.index("GRACEFO-1"), :, R.index("jb_act")], axis=-1)
    one = m["cutoffs"].index("2024-05-03"); med = np.nanmedian(T, 0)
    print("graph one", T[one, [72, 216, 504]], "median", med[[72, 216, 504]], "valid", np.isfinite(T[:, 216]).sum())
    fig, axs = plt.subplots(3, 1, figsize=(7.4, 9.4), sharex=True, gridspec_kw=dict(hspace=.3))
    axs[0].plot(t, T[one], color=BLUE); axs[0].set_title("1.  One prediction, made on 3 May 2024", loc="left", size=13)
    for ax in axs[1:]:
        ax.plot(t, T.T, color="#9db5dc", lw=.8, alpha=.75); ax.plot(t, T[one], color=BLUE, lw=1.6); ax.plot(t, med, color=INK, lw=3)
    axs[1].set_title("2.  All 56 predictions, and their median (black)", loc="left", size=13); axs[1].set_ylim(0, 40)
    axs[2].set_title("3.  The same, on a logarithmic scale", loc="left", size=13); axs[2].set_yscale("log"); axs[2].set_ylim(1e-3, 200)
    axs[2].set_yticks([.001, .01, .1, 1, 10, 100], ["1 m", "10 m", "100 m", "1 km", "10 km", "100 km"])
    axs[2].minorticks_off()
    for ax in axs[:2]: ax.set_ylabel("error (km)"); ax.set_ylim(0, None if ax is axs[0] else 40)
    axs[2].set_xlabel("days after the prediction was made"); axs[2].set_xlim(0, 7)
    save(fig, "graph")


if __name__ == "__main__":
    for f in (falling, steps, latlon, patterns, geoid, tide, shadow, drag, ahead, rtn, fit, forces, profile, storm, graph):
        f()
