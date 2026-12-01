#!/usr/bin/env python3
"""Rapport HTML de la batterie simweb.

Usage : python rapport_tests.py run_last.log [debut_epoch] [sortie.html]
Lit la sortie de run_tests.sh (lignes « == N. Titre == », « OK  ... », « KO  ... | détail »)
et écrit un rapport autonome (aucune ressource externe).
"""
import html
import os
import re
import sys
import time
from datetime import datetime

log = sys.argv[1] if len(sys.argv) > 1 else "run_last.log"
t0 = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else None
out = sys.argv[3] if len(sys.argv) > 3 else os.path.join(os.path.dirname(os.path.abspath(log)), "rapport_tests.html")

with open(log, encoding="utf-8", errors="replace") as f:
    lines = f.read().splitlines()

sections = []          # [{titre, num, cas: [(statut, id, libelle, detail)]}]
infos = []             # lignes informatives (aéroports de test, etc.)
cur = None
re_sec = re.compile(r"^== (.+?) ==$")
re_cas = re.compile(r"^\s+(OK|KO)\s+(.*)$")
for ln in lines:
    m = re_sec.match(ln.strip())
    if m:
        titre = m.group(1)
        if titre.startswith("Résultat"):
            continue
        num = titre.split(".", 1)[0] if re.match(r"^\d+\.", titre) else ""
        cur = {"titre": titre.split(".", 1)[1].strip() if num else titre, "num": num, "cas": []}
        sections.append(cur)
        continue
    m = re_cas.match(ln)
    if m and cur is not None:
        statut, texte = m.group(1), m.group(2)
        detail = ""
        if statut == "KO" and " | " in texte:
            texte, detail = texte.split(" | ", 1)
        ident, _, libelle = texte.partition(" ")
        if not re.match(r"^[A-Z]{1,3}\d+[a-z]?$", ident):
            ident, libelle = "", texte
        cur["cas"].append((statut, ident, libelle, detail))
    elif ln.strip().startswith("aéroports de test"):
        infos.append(ln.strip())

sections = [s for s in sections if s["cas"]]
nb_ok = sum(1 for s in sections for c in s["cas"] if c[0] == "OK")
nb_ko = sum(1 for s in sections for c in s["cas"] if c[0] == "KO")
total = nb_ok + nb_ko
taux = (100.0 * nb_ok / total) if total else 0.0
fin = os.path.getmtime(log)
duree = ""
if t0:
    d = int(fin - t0)
    duree = f"{d // 60} min {d % 60:02d} s"
date_txt = datetime.fromtimestamp(fin).strftime("%d/%m/%Y %H:%M")
verdict = "Réussi" if nb_ko == 0 and total else ("Échec" if total else "Aucun test")
e = html.escape


def ligne_cas(c):
    statut, ident, libelle, detail = c
    cls = "ok" if statut == "OK" else "ko"
    det = f'<div class="detail">{e(detail)}</div>' if detail else ""
    return (f'<tr class="{cls}"><td class="st"><span class="pill {cls}">{statut}</span></td>'
            f'<td class="id">{e(ident)}</td><td>{e(libelle)}{det}</td></tr>')


blocs = []
for s in sections:
    ok = sum(1 for c in s["cas"] if c[0] == "OK")
    ko = len(s["cas"]) - ok
    etat = "ko" if ko else "ok"
    barre = 100.0 * ok / len(s["cas"])
    rows = "\n".join(ligne_cas(c) for c in s["cas"])
    blocs.append(f"""
<details class="sec {etat}"{' open' if ko else ''}>
  <summary>
    <span class="num">{e(s['num'])}</span>
    <span class="titre">{e(s['titre'])}</span>
    <span class="compte">{ok}/{len(s['cas'])}</span>
    <span class="mini"><span style="width:{barre:.1f}%"></span></span>
  </summary>
  <table><tbody>
{rows}
  </tbody></table>
</details>""")

echecs = [(s, c) for s in sections for c in s["cas"] if c[0] == "KO"]
bloc_echecs = ""
if echecs:
    items = "\n".join(
        f'<li><span class="id">{e(c[1])}</span> {e(c[2])}<span class="where">section {e(s["num"])}</span>'
        + (f'<div class="detail">{e(c[3])}</div>' if c[3] else "") + "</li>"
        for s, c in echecs)
    bloc_echecs = f'<section class="echecs"><h2>Échecs ({len(echecs)})</h2><ul>{items}</ul></section>'

infos_html = "".join(f"<span>{e(i)}</span>" for i in infos)

page = f"""<!doctype html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Rapport de tests simweb</title>
<style>
:root {{
  --bg:#f6f7f9; --card:#ffffff; --text:#1d2430; --muted:#6b7380; --line:#e3e6eb;
  --ok:#1f8a4c; --ok-bg:#e6f4ec; --ko:#c62f2f; --ko-bg:#fbe9e9; --accent:#2f5fb3;
}}
@media (prefers-color-scheme: dark) {{
  :root {{ --bg:#14171c; --card:#1d2128; --text:#e6e8eb; --muted:#9aa1ab; --line:#2d323b;
          --ok:#4cc27e; --ok-bg:#183626; --ko:#f07272; --ko-bg:#3d1d1d; --accent:#7fa6ee; }}
}}
* {{ box-sizing:border-box; }}
body {{ margin:0; background:var(--bg); color:var(--text);
  font:15px/1.45 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif; }}
main {{ max-width:960px; margin:0 auto; padding:28px 16px 60px; }}
header h1 {{ margin:0 0 4px; font-size:24px; }}
header .meta {{ color:var(--muted); font-size:13px; display:flex; flex-wrap:wrap; gap:6px 18px; }}
.verdict {{ display:inline-block; margin-top:14px; padding:4px 12px; border-radius:999px; font-weight:600; font-size:14px; }}
.verdict.ok {{ background:var(--ok-bg); color:var(--ok); }}
.verdict.ko {{ background:var(--ko-bg); color:var(--ko); }}
.kpis {{ display:grid; grid-template-columns:repeat(auto-fit,minmax(150px,1fr)); gap:12px; margin:20px 0; }}
.kpi {{ background:var(--card); border:1px solid var(--line); border-radius:10px; padding:14px 16px; }}
.kpi .v {{ font-size:26px; font-weight:700; font-variant-numeric:tabular-nums; }}
.kpi .l {{ color:var(--muted); font-size:13px; }}
.kpi.ok .v {{ color:var(--ok); }} .kpi.ko .v {{ color:var(--ko); }}
.barre {{ height:8px; border-radius:4px; background:var(--ko-bg); overflow:hidden; margin-bottom:24px; }}
.barre span {{ display:block; height:100%; background:var(--ok); }}
.outils {{ display:flex; gap:8px; margin:0 0 12px; flex-wrap:wrap; }}
.outils button {{ font:inherit; font-size:13px; padding:5px 12px; border-radius:6px; border:1px solid var(--line);
  background:var(--card); color:var(--text); cursor:pointer; }}
.outils button[aria-pressed="true"] {{ border-color:var(--accent); color:var(--accent); font-weight:600; }}
.echecs {{ background:var(--ko-bg); border-radius:10px; padding:4px 18px 10px; margin-bottom:20px; }}
.echecs h2 {{ font-size:16px; color:var(--ko); }}
.echecs ul {{ margin:0; padding-left:18px; }} .echecs li {{ margin:6px 0; }}
.where {{ color:var(--muted); font-size:12px; margin-left:8px; }}
.sec {{ background:var(--card); border:1px solid var(--line); border-radius:10px; margin-bottom:10px; overflow:hidden; }}
.sec.ko {{ border-color:var(--ko); }}
summary {{ display:grid; grid-template-columns:34px 1fr auto 90px; align-items:center; gap:10px;
  padding:11px 14px; cursor:pointer; list-style:none; }}
summary::-webkit-details-marker {{ display:none; }}
.num {{ color:var(--muted); font-variant-numeric:tabular-nums; font-weight:600; }}
.titre {{ font-weight:600; }}
.compte {{ font-variant-numeric:tabular-nums; font-size:13px; color:var(--muted); }}
.sec.ok .compte {{ color:var(--ok); }} .sec.ko .compte {{ color:var(--ko); font-weight:700; }}
.mini {{ height:6px; border-radius:3px; background:var(--ko-bg); overflow:hidden; }}
.mini span {{ display:block; height:100%; background:var(--ok); }}
table {{ width:100%; border-collapse:collapse; border-top:1px solid var(--line); }}
td {{ padding:7px 14px; border-bottom:1px solid var(--line); vertical-align:top; font-size:14px; }}
tr:last-child td {{ border-bottom:0; }}
td.st {{ width:56px; }} td.id {{ width:56px; color:var(--muted); font-variant-numeric:tabular-nums; white-space:nowrap; }}
tr.ko td {{ background:var(--ko-bg); }}
.pill {{ font-size:11px; font-weight:700; padding:2px 7px; border-radius:4px; }}
.pill.ok {{ background:var(--ok-bg); color:var(--ok); }} .pill.ko {{ background:var(--ko); color:#fff; }}
.detail {{ font-family:ui-monospace,Consolas,monospace; font-size:12px; color:var(--ko); margin-top:3px; word-break:break-word; }}
body.seul-ko tr.ok, body.seul-ko .sec.ok {{ display:none; }}
footer {{ color:var(--muted); font-size:12px; margin-top:28px; }}
@media (max-width:560px) {{ summary {{ grid-template-columns:28px 1fr auto; }} .mini {{ display:none; }} }}
</style>
</head>
<body>
<main>
<header>
  <h1>Rapport de tests simweb</h1>
  <div class="meta"><span>Exécution : {date_txt}</span>{f'<span>Durée : {duree}</span>' if duree else ''}
    <span>Environnement : Docker local (PHP 8.2, MariaDB 11.8)</span>{infos_html}</div>
  <span class="verdict {'ok' if verdict == 'Réussi' else 'ko'}">{verdict}</span>
</header>
<div class="kpis">
  <div class="kpi"><div class="v">{total}</div><div class="l">cas exécutés</div></div>
  <div class="kpi ok"><div class="v">{nb_ok}</div><div class="l">réussis</div></div>
  <div class="kpi ko"><div class="v">{nb_ko}</div><div class="l">en échec</div></div>
  <div class="kpi"><div class="v">{taux:.1f} %</div><div class="l">taux de réussite · {len(sections)} sections</div></div>
</div>
<div class="barre"><span style="width:{taux:.1f}%"></span></div>
{bloc_echecs}
<div class="outils">
  <button type="button" id="b-tout" aria-pressed="true">Tous les cas</button>
  <button type="button" id="b-ko" aria-pressed="false">Échecs seulement</button>
  <button type="button" id="b-ouvrir">Tout déplier</button>
  <button type="button" id="b-fermer">Tout replier</button>
</div>
{''.join(blocs)}
<footer>Généré par docker-test/rapport_tests.py à partir de {e(os.path.basename(log))}.</footer>
</main>
<script>
(function () {{
  var bt = document.getElementById('b-tout'), bk = document.getElementById('b-ko');
  function filtre(ko) {{
    document.body.classList.toggle('seul-ko', ko);
    bt.setAttribute('aria-pressed', String(!ko)); bk.setAttribute('aria-pressed', String(ko));
  }}
  bt.onclick = function () {{ filtre(false); }};
  bk.onclick = function () {{ filtre(true); }};
  function tous(o) {{ document.querySelectorAll('details.sec').forEach(function (d) {{ d.open = o; }}); }}
  document.getElementById('b-ouvrir').onclick = function () {{ tous(true); }};
  document.getElementById('b-fermer').onclick = function () {{ tous(false); }};
}})();
</script>
</body>
</html>
"""

with open(out, "w", encoding="utf-8") as f:
    f.write(page)
print(f"Rapport : {out} ({nb_ok} OK, {nb_ko} KO)")
