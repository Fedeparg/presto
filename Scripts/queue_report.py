"""Resume el informe de Scripts/queue-check.sh: los pasos y lo que ha pasado en cada cambio de canción."""
import json
import sys

r = json.load(open(sys.argv[1]))
if r.get("hung"):
    sys.exit(f"LA APP SE HA QUEDADO COLGADA en el paso «{r['step']}»")
if not r["steps"]:
    sys.exit("MAL: la prueba no ha llegado a empezar. " + " ".join(r["notes"]))
print("Duraciones:", *(f"{d:.1f}" for d in r["durations"]), "· de la biblioteca:", *("sí" if v else "no" for v in r["fromLibrary"]))
events = [(m["at"], "paso ", m["what"]) for m in r["steps"]] + [(m["at"], "motor", m["what"]) for m in r["engine"]]
rows = [dict(zip(r["columns"], s)) for s in r["samples"]]
last = {}
for s in rows:
    # Lo que cambia: qué canción enseña cada uno y si suena.
    for key in ("canciónSistema", "canciónMotor", "canciónBarra", "suenaSistema", "motor", "entradasSistema", "pendientes"):
        if key in last and last[key] != s[key]:
            events.append((s["t"], "  ···", f"{key} {last[key]:g} → {s[key]:g} (sistema {s['posiciónSistema']:.2f}, motor {s['posiciónMotor']:.2f}, barra {s['posiciónBarra']:.2f})"))
        last[key] = s[key]
for at, kind, what in sorted(events):
    print(f"{at:8.2f}  {kind}  {what}")
# Con los tres de acuerdo en la canción y sonando (-1: el sistema aún no sabe la posición), cuánto se separa la barra de lo que suena.
gaps = [(abs(s["posiciónBarra"] - s["posiciónSistema"]), s["t"]) for s in rows if s["motor"] == 2 and s["suenaSistema"] and s["posiciónSistema"] >= 0 and s["canciónBarra"] == s["canciónSistema"] == s["canciónMotor"]]
if gaps:
    values = sorted(g for g, _ in gaps)
    print(f"Barra frente a sistema: mediana {values[len(values) // 2]:.3f} s, máximo {max(gaps)[0]:.3f} s en {max(gaps)[1]:.2f}; {len(gaps)} muestras")
print("Hilo principal ocupado mucho rato seguido:", *(f"{at:.2f} ({ms:.0f} ms)" for at, ms in r["stalls"]) if r["stalls"] else ["nunca"])
for c in r.get("calls", []):
    slow = " ".join(f"{at - r['startDate']:.2f} ({ms:.0f})" for at, ms in c["slow"][:12])
    print(f"Reproductor {'principal ' if c['isMain'] else 'OTRO HILO '} {c['method']}: {c['count']} veces, máximo {c['maximum']:.1f} ms{'; más de 4 ms: ' + slow if slow else ''}")
for at, app, audio, cpu in r["memory"]:
    print(f"Memoria {at:6.0f} s: app {app:.0f} MB, audio {audio:.0f} MB, procesador {cpu / 1000:.1f} s")
for f in r["failures"]: print("FALLO:", f)
for n in r["notes"]: print("Nota:", n)
# Los casos del paso «saltos». Una lista vacía es que la pasada no ha llegado al final.
cases = r.get("cases")
if cases is not None:
    print()
    for c in cases:
        print("BIEN " if not c["problems"] else "MAL  ", c["name"])
        for p in c["problems"]: print("        ", p)
    wrong = sum(bool(c["problems"]) for c in cases)
    if not cases: sys.exit("MAL: no se ha recorrido entera")
    if wrong: sys.exit(f"{wrong} MAL de {len(cases)}")
    print(f"TODO BIEN: {len(cases)} de {len(cases)}")
