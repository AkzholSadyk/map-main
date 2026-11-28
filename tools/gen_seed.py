"""Генерирует kbtu_map/assets/seed/campus.json из floors_spec.py.

Запуск:  python3 tools/gen_seed.py
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from floors_spec import FLOORS  # noqa: E402
import floors_fix  # noqa: E402,F401  уточнения по эвакуационным планам

# Скриншоты 590x1280 -> холст приложения. Сдвигаем и увеличиваем в 2 раза.
OX, OY, K = 20, 420, 2.0
WIDTH, HEIGHT = (600 - OX) * K, (1010 - OY) * K
# Главный корпус ~150 м в ширину ≈ 520 px скриншота -> ~0.29 м/px -> 0.145 м на единицу холста.
METERS_PER_UNIT = 0.145


def tx(p):
    return (round((p[0] - OX) * K, 1), round((p[1] - OY) * K, 1))


def rect_pts(x1, y1, x2, y2):
    return [tx((x1, y1)), tx((x2, y1)), tx((x2, y2)), tx((x1, y2))]


def circle_pts(cx, cy, r, n=40):
    return [tx((cx + r * math.cos(2 * math.pi * i / n), cy + r * math.sin(2 * math.pi * i / n))) for i in range(n)]


def flat(pts):
    return [v for p in pts for v in p]


def proj(p, a, b):
    ax, ay = a
    bx, by = b
    dx, dy = bx - ax, by - ay
    L = dx * dx + dy * dy
    t = 0 if L == 0 else max(0.0, min(1.0, ((p[0] - ax) * dx + (p[1] - ay) * dy) / L))
    q = (ax + t * dx, ay + t * dy)
    return q, math.dist(p, q)


def build_floor(spec):
    lvl = spec["level"]
    nodes = []  # dict(id,x,y,kind,verticalId,name)
    edges = set()

    def find_node(p, tol=1.5, corridor_only=False):
        for n in nodes:
            if corridor_only and n["kind"] != "corridor":
                continue
            if math.dist((n["x"], n["y"]), p) <= tol:
                return n
        return None

    def add_node(p, kind="corridor", vid=None, name="", merge=True):
        if merge:
            n = find_node(p)
            if n is not None:
                return n
        n = dict(id=f"n{lvl}_{len(nodes)}", x=round(p[0], 1), y=round(p[1], 1), kind=kind, verticalId=vid, name=name)
        nodes.append(n)
        return n

    def link(a, b):
        if a["id"] != b["id"]:
            edges.add(tuple(sorted((a["id"], b["id"]))))

    # 1) коридоры
    for line in spec["corridors"]:
        pts = [tx(p) for p in line]
        prev = None
        for p in pts:
            n = add_node(p)
            if prev is not None:
                link(prev, n)
            prev = n

    by_id = lambda: {n["id"]: n for n in nodes}  # noqa: E731

    def split_at(p):
        """Найти ближайший отрезок коридора, вставить туда узел и вернуть его."""
        idx = by_id()
        best = None
        for e in edges:
            a, b = idx[e[0]], idx[e[1]]
            if a["kind"] != "corridor" or b["kind"] != "corridor":
                continue
            q, d = proj(p, (a["x"], a["y"]), (b["x"], b["y"]))
            if best is None or d < best[0]:
                best = (d, q, e)
        if best is None:
            return None
        _, q, e = best
        existing = find_node(q, tol=3, corridor_only=True)
        if existing is not None:
            return existing
        n = add_node(q, merge=False)
        edges.discard(e)
        link(idx[e[0]], n)
        link(n, idx[e[1]])
        return n

    # 2) пересечения коридоров: вершина одной ломаной лежит на отрезке другой
    changed = True
    while changed:
        changed = False
        idx = by_id()
        for n in list(nodes):
            for e in list(edges):
                if n["id"] in e:
                    continue
                a, b = idx[e[0]], idx[e[1]]
                q, d = proj((n["x"], n["y"]), (a["x"], a["y"]), (b["x"], b["y"]))
                if d < 1.5:
                    edges.discard(e)
                    link(a, n)
                    link(n, b)
                    changed = True
                    break
            if changed:
                break

    # 3) лестницы / лифты / входы
    for kind, vid, x, y in spec["vertical"]:
        p = tx((x, y))
        n = add_node(p, kind=kind, vid=vid, name=("Лестница " if kind == "stairs" else "Лифт ") + vid, merge=False)
        c = split_at(p)
        if c is not None:
            link(n, c)
    for x, y, name in spec.get("entrances", []):
        p = tx((x, y))
        n = add_node(p, kind="entrance", name=name, merge=False)
        c = split_at(p)
        if c is not None:
            link(n, c)

    # 4) фигуры
    shapes = []

    def add_shape(kind, pts, **kw):
        s = dict(id=f"s{lvl}_{len(shapes)}", kind=kind, points=flat(pts), number="", name="",
                 category="other", doorNodeId=None, description="")
        s.update(kw)
        shapes.append(s)
        return s

    for kind, geo in spec["buildings"]:
        pts = rect_pts(*geo) if kind == "rect" else circle_pts(*geo)
        add_shape("building", pts)

    def room_door(pts):
        cx = sum(p[0] for p in pts) / len(pts)
        cy = sum(p[1] for p in pts) / len(pts)
        n = split_at((cx, cy))
        return n["id"] if n else None

    for r in spec["rooms"]:
        pts = rect_pts(*r["rect"])
        add_shape("room", pts, number=r["number"], name=r["name"], category=r["category"],
                  doorNodeId=room_door(pts))
    for r in spec.get("extra_rooms", []):
        pts = circle_pts(*r["circle"])
        add_shape("room", pts, number=r["number"], name=r["name"], category=r["category"],
                  doorNodeId=room_door(pts))

    return dict(
        level=lvl, title=spec["title"], width=WIDTH, height=HEIGHT, metersPerUnit=METERS_PER_UNIT,
        shapes=shapes, nodes=nodes, edges=[dict(a=a, b=b) for a, b in sorted(edges)],
    )


def main():
    out = dict(version=1, floors=[build_floor(f) for f in FLOORS], staff=[])
    path = os.path.join(os.path.dirname(__file__), "..", "kbtu_map", "assets", "seed", "campus.json")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    for fl in out["floors"]:
        rooms = sum(1 for s in fl["shapes"] if s["kind"] == "room")
        print(f"этаж {fl['level']}: комнат {rooms}, узлов {len(fl['nodes'])}, рёбер {len(fl['edges'])}")
    print("->", os.path.abspath(path), os.path.getsize(path), "байт")


if __name__ == "__main__":
    main()
