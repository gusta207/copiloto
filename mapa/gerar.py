"""Ruas e água do Piauí (e arredores) para o relógio usar sem celular nem internet.
Dados: © colaboradores do OpenStreetMap, licença ODbL.

mapa.bin: 'CPM1', passo da grade em 1e-5 grau, lat e lon do canto, linhas, colunas, onde começam os nomes (ints de 4 bytes);
depois linhas*colunas+1 posições; depois cada quadro e, por fim, os nomes, comprimidos com zlib.
Quadro: quantos trechos; por trecho: marca (3 bits tipo, 2 bits mão, 1 bit rotatória), nome, pontos, 1º ponto (diferença para o 1º do trecho anterior; o primeiro, para o canto do quadro) e diferenças.
Trechos começam e terminam em cruzamento, então servem também para calcular rota. Coordenadas em 1e-5 grau."""
import sys, struct, zlib, math, collections
import osmium, shapely, shapely.wkb
from shapely.geometry import box, LineString
from shapely.ops import unary_union

PASSO = 5000
RUA, AVENIDA, RODOVIA, AGUA, CAMINHO = 1, 2, 3, 4, 5
TIPOS = {**dict.fromkeys("motorway trunk motorway_link trunk_link".split(), RODOVIA), **dict.fromkeys("primary secondary tertiary primary_link secondary_link tertiary_link".split(), AVENIDA),
         **dict.fromkeys("residential unclassified living_street service road".split(), RUA), "track": CAMINHO}
fab = osmium.geom.WKBFactory()

class Leitor(osmium.SimpleHandler):
    def __init__(s): super().__init__(); s.vias = []; s.aguas = []; s.estado = None
    def way(s, w):
        t = TIPOS.get(w.tags.get("highway"))
        if not t or w.tags.get("access") in ("private", "no") or w.tags.get("area") == "yes": return
        if w.tags.get("highway") == "service" and (w.tags.get("service") in ("parking_aisle", "driveway", "drive-through") or not w.tags.get("name")): return
        try: p = [(n.ref, round(n.location.lat * 1e5), round(n.location.lon * 1e5)) for n in w.nodes]
        except osmium.InvalidLocationError: return
        if len(p) < 2: return
        r = w.tags.get("junction") in ("roundabout", "circular"); m = w.tags.get("oneway")
        mao = 1 if m in ("yes", "1", "true") or r or w.tags.get("highway") == "motorway" else 2 if m == "-1" else 0
        s.vias.append((t, mao, r, w.tags.get("name") or w.tags.get("ref") or "", p))
    def area(s, a):
        try:
            if a.tags.get("boundary") == "administrative" and a.tags.get("admin_level") == "4":
                if a.tags.get("name") == "Piauí": s.estado = shapely.wkb.loads(fab.create_multipolygon(a), hex=True)
            elif a.tags.get("natural") == "water" or a.tags.get("waterway") == "riverbank":
                g = shapely.wkb.loads(fab.create_multipolygon(a), hex=True)
                if g.area > 2.5e-6: s.aguas.append(g) # uns 30 mil metros quadrados
        except RuntimeError: pass

def reto(p, tol):
    """Tira pontos que não mudam o desenho, sem mexer nas pontas."""
    if len(p) < 3: return p
    k = math.cos(math.radians(p[0][0] / 1e5))
    c = list(LineString([(b * k, a) for a, b in p]).simplify(tol, preserve_topology=False).coords)
    r = [(round(a), round(b / k)) for b, a in c]; r[0], r[-1] = p[0], p[-1]
    return r

def vi(b, n):
    while n > 127: b.append(n & 127 | 128); n >>= 7
    b.append(n)
def zz(b, n): vi(b, n * 2 if n >= 0 else -n * 2 - 1)

l = Leitor(); l.apply_file(sys.argv[1], locations=True, idx="flex_mem")
assert l.estado is not None, "sem o contorno do Piauí"
zona = l.estado.buffer(0.12).simplify(0.01); shapely.prepare(zona)
print("vias", len(l.vias), "águas", len(l.aguas))
vias = [v for v in l.vias if zona.contains(shapely.Point(v[4][0][2] / 1e5, v[4][0][1] / 1e5))]
usos = collections.Counter(n[0] for v in vias for n in v[4]); 
for v in vias: usos[v[4][0][0]] += 1; usos[v[4][-1][0]] += 1
nomes = {"": 0}; trechos = []; total = 0
for t, mao, rot, nome, p in vias:
    i0 = 0; andou = 0
    for i in range(1, len(p)):
        andou += math.hypot(p[i][1] - p[i-1][1], p[i][2] - p[i-1][2])
        if usos[p[i][0]] > 1 or i == len(p) - 1 or andou > 1800:
            q = [(a, b) for _, a, b in p[i0:i+1]]
            q = [x for k, x in enumerate(q) if k == 0 or x != q[k-1]]
            if len(q) > 1: trechos.append((t, mao, rot, nomes.setdefault(nome, len(nomes)), reto(q, 9 if t == CAMINHO else 4)))
            i0 = i; andou = 0
la0 = math.floor(zona.bounds[1] * 1e5 / PASSO) * PASSO; lo0 = math.floor(zona.bounds[0] * 1e5 / PASSO) * PASSO
nl = math.ceil((zona.bounds[3] * 1e5 - la0) / PASSO) + 1; nc = math.ceil((zona.bounds[2] * 1e5 - lo0) / PASSO) + 1
quadros = collections.defaultdict(list)
for x in trechos: quadros[(x[4][0][0] - la0) // PASSO, (x[4][0][1] - lo0) // PASSO].append(x)
agua = [g for g in l.aguas if zona.intersects(g)]
for g in agua:
    x1, y1, x2, y2 = g.bounds
    for i in range(int((y1 * 1e5 - la0) // PASSO), int((y2 * 1e5 - la0) // PASSO) + 1):
        for j in range(int((x1 * 1e5 - lo0) // PASSO), int((x2 * 1e5 - lo0) // PASSO) + 1):
            if not (0 <= i < nl and 0 <= j < nc): continue
            try: c = shapely.make_valid(g.buffer(0)).intersection(box((lo0 + j * PASSO) / 1e5, (la0 + i * PASSO) / 1e5, (lo0 + (j + 1) * PASSO) / 1e5, (la0 + (i + 1) * PASSO) / 1e5)).simplify(0.00012)
            except shapely.errors.GEOSException: continue
            for h in getattr(c, "geoms", [c]):
                if h.geom_type == "Polygon" and h.area > 1e-6: quadros[i, j].append((AGUA, 0, 0, 0, [(round(b * 1e5), round(a * 1e5)) for a, b in h.exterior.coords]))
corpo = bytearray(); pos = []
for i in range(nl):
    for j in range(nc):
        pos.append(len(corpo)); ts = quadros.get((i, j))
        if not ts: continue
        ts.sort(key=lambda x: (x[4][0], x[4][-1])); b = bytearray(); vi(b, len(ts)); ay, ax = la0 + i * PASSO, lo0 + j * PASSO
        for t, mao, rot, nome, p in ts:
            b.append(t | mao << 3 | (32 if rot else 0)); vi(b, nome); vi(b, len(p)); zz(b, p[0][0] - ay); zz(b, p[0][1] - ax); ay, ax = p[0]
            for a, c in zip(p, p[1:]): zz(b, c[0] - a[0]); zz(b, c[1] - a[1])
            total += len(p)
        corpo += zlib.compress(bytes(b), 9)
pos.append(len(corpo))
cab = 28 + 4 * len(pos); nb = zlib.compress("\n".join(nomes).encode(), 9)
with open(sys.argv[2], "wb") as f:
    f.write(b"CPM1" + struct.pack(">6i", PASSO, la0, lo0, nl, nc, cab + len(corpo))); f.write(struct.pack(f">{len(pos)}i", *[cab + x for x in pos])); f.write(corpo); f.write(nb)
c = collections.Counter(x[0] for x in trechos)
print("trechos", len(trechos), dict(c), "pontos", total, "nomes", len(nomes), len(nb), "água", len(agua), "grade", nl, nc, "ruas", len(corpo), "bytes")
