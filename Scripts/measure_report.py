#!/usr/bin/env python3
"""Convierte los resultados de Scripts/measure.sh en una fila de docs/MEDICIONES.md
y guarda el detalle completo en docs/mediciones/."""
import datetime
import json
import os
import pathlib
import statistics
import subprocess
import sys

work, label = pathlib.Path(sys.argv[1]), sys.argv[2]
root = pathlib.Path(__file__).resolve().parent.parent
runs = {name: json.loads((work / f"{name}.json").read_text()) for name in ["sin-cache", "con-cache-1", "con-cache-2"]}
cold, warm = runs["sin-cache"], runs["con-cache-2"]

commit = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=root, capture_output=True, text=True).stdout.strip()
# Los cambios en docs/ (este mismo registro) no cuentan como código sin guardar.
dirty = subprocess.run(["git", "status", "--porcelain", "--", ".", ":!docs"], cwd=root, capture_output=True, text=True).stdout.strip()
if dirty:
    commit += "+cambios"
now = datetime.datetime.now()


def ms(value):
    return "–" if value is None else f"{value:.0f} ms" if value >= 10 else f"{value:.1f} ms"


def steps(run, action, origin=None):
    return [s["paintMs"] for s in run["steps"] if s["action"] == action and (origin is None or s["origin"] == origin)]


def summary(values):
    return "–" if not values else f"{ms(statistics.median(values))} (máx. {ms(max(values))})"


revisits = steps(warm, "sección ya visitada")
first_cached = steps(warm, "primera visita", "cache")
album = steps(warm, "abrir álbum") + steps(warm, "abrir álbum otra vez")
memory = warm.get("memoryAfterNavigation") or {}
row = [
    now.strftime("%d-%m %H:%M"),
    f"`{commit}`",
    label,
    ms(cold["launch"].get("firstContentMs")),
    ms(warm["launch"].get("windowMs")),
    ms(warm["launch"].get("firstContentMs")),
    summary(first_cached),
    summary(revisits),
    summary(album),
    f"{memory.get('appMB', 0):.0f} MB",
    f"{memory.get('totalMB', 0):.0f} MB",
]
if warm.get("screenLocked"):
    row[2] += " 🔒"

print("| " + " | ".join(row) + " |")


def sync_text(run):
    sync = run.get("sync")
    if not sync:
        return "sin terminar"
    kind = "lectura inicial" if sync["isInitial"] else "comprobación"
    counts = ", ".join(f"{sync[key]} {name}" for key, name in [
        ("albums", "álbumes"), ("songs", "canciones"), ("artists", "artistas"), ("playlists", "playlists"), ("playlistTracks", "pistas de playlist")])
    return f"{kind} ({sync['outcome']}): {sync['ms'] / 1000:.1f} s, {sync['requests']} peticiones; {counts}"


def library_reads(run):
    """Mediana de las lecturas de SQLite de cada pantalla: la primera parte y la lista entera."""
    groups = {}
    for read in run.get("libraryReads", []):
        groups.setdefault(read["detail"], []).append(read["ms"])
    return {detail: round(statistics.median(values), 2) for detail, values in sorted(groups.items())}


print("Sincronización:")
for name, run in runs.items():
    print(f"  {name}: {sync_text(run)}")
print("Lecturas de la biblioteca local (con-cache-2, ms):")
for detail, value in library_reads(warm).items():
    print(f"  {detail}: {value}")
if os.environ.get("PRESTO_MEASURE_DRY") == "1":
    # Solo mirar: no se apunta nada en docs/.
    print(json.dumps({name: {"launch": run["launch"], "sync": run.get("sync"), "libraryReads": library_reads(run), "memoryAfterLaunch": run.get("memoryAfterLaunch"), "memoryAfterNavigation": run.get("memoryAfterNavigation"), "memoryAfterPurge": run.get("memoryAfterPurge"), "steps": run["steps"], "cacheReads": run["cacheReads"]} for name, run in runs.items()}, indent=1, ensure_ascii=False))
    sys.exit(0)

log = root / "docs" / "MEDICIONES.md"
text = log.read_text().rstrip("\n") + "\n| " + " | ".join(row) + " |\n"
log.write_text(text)

detail = root / "docs" / "mediciones"
detail.mkdir(exist_ok=True)
name = f"{now.strftime('%Y-%m-%d-%H%M')}-{commit.split('+')[0]}.json"
(detail / name).write_text(json.dumps({"label": label, "commit": commit, "date": now.isoformat(timespec="seconds"), "runs": runs}, indent=1, ensure_ascii=False, sort_keys=True) + "\n")

print(f"Detalle: docs/mediciones/{name}")
notes = [note for run in runs.values() for note in run.get("notes", [])]
if notes:
    print("Avisos:", *notes, sep="\n  ")
if warm.get("screenLocked"):
    print("Aviso: la pantalla estaba bloqueada; los tiempos de pintado pueden diferir de los reales.")
