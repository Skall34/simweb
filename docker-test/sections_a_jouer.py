#!/usr/bin/env python3
"""Sections de run_tests.sh à jouer pour un push (hook pre-push, 07/12/2026).

    python docker-test/sections_a_jouer.py <commit de base> <commit poussé>

Affiche « RIEN » (aucun fichier du site), « TOUT » (batterie complète) ou les numéros des sections, ex. « 4 20 28 ».
Règles :
- run_tests.sh : les sections dont le texte a changé ; l'en-tête (avant la section 0) changé : TOUT ;
- un fichier du site : les sections qui citent son nom ; pour includes/*, aussi celles qui citent un fichier qui l'inclut ;
- lang/*.php : les sections qui citent une clé ou un texte modifié (ajouté ou retiré), et celles du contrôle des clés ;
- docker-test/ : les .md, .txt, .gitignore et ce script-ci ne comptent pas ;
- un fichier cité par aucune section : TOUT (rien ne le teste en particulier, la batterie entière fait foi).
Sections 0 et 1 (démarrage, données) : toujours jouées par run_tests.sh.
"""
import os
import re
import subprocess
import sys

SITE = re.compile(r"\.(php|sql|ini)$|^docker-test/(?!.*\.(md|txt)$)(?!.*\.gitignore$)")
TETE = re.compile(r'^echo "== (\d+)\. ', re.M)
SCRIPT = "docker-test/run_tests.sh"


def git(*args):
    r = subprocess.run(["git", *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
    return r.stdout if r.returncode == 0 else None


def decouper(texte):
    """(en-tête, {numéro: texte de la section})"""
    if not texte:
        return "", {}
    pos = [(m.start(), m.group(1)) for m in TETE.finditer(texte)]
    if not pos:
        return texte, {}
    corps = {}
    for i, (debut, num) in enumerate(pos):
        fin = pos[i + 1][0] if i + 1 < len(pos) else len(texte)
        corps[num] = texte[debut:fin]
    return texte[:pos[0][0]], corps


def cite(nom, texte):
    """Nom de fichier cité en entier (pas « es.php » dans « lignes.php »)."""
    return re.search(r"(?<![\w.-])" + re.escape(nom), texte) is not None


def citants(nom, commit):
    """Fichiers PHP du commit qui citent ce nom (un include et les fichiers qui l'incluent)."""
    sortie = git("grep", "-l", "-E", r"(^|[^A-Za-z0-9_.-])" + re.escape(nom), commit, "--", "*.php") or ""
    # lang/*.php ne fait que citer le nom (doc du site) : ce n'est pas un fichier qui l'inclut
    chemins = [l.split(":", 1)[1] for l in sortie.splitlines() if ":" in l]
    return {os.path.basename(c) for c in chemins if not c.startswith("lang/")}


CLE = re.compile(r"""^[+-]\s*'([\w.]+)'\s*=>\s*'((?:[^'\\]|\\.)*)'""")


def textes_lang(base, commit, f):
    """Clés et morceaux de texte (15 caractères au moins) ajoutés ou retirés dans un fichier de langue."""
    out = set()
    for ligne in (git("diff", "-U0", base, commit, "--", f) or "").splitlines():
        m = CLE.match(ligne)
        if not m:
            continue
        out.add(m.group(1))
        valeur = m.group(2).replace("\\'", "'")
        out |= {x.strip() for x in re.split(r"%\w|\{\w+\}|<[^>]*>|\\n", valeur) if len(x.strip()) >= 15}
    return out


def sections(base, commit):
    fichiers = [f for f in (git("diff", "--name-only", base, commit) or "").splitlines()
                if SITE.search(f) and f != "docker-test/sections_a_jouer.py"]
    if not fichiers:
        return "RIEN"
    _, nouv = decouper(git("show", f"{commit}:{SCRIPT}"))
    if not nouv:
        return "TOUT"
    a_jouer = set()
    for f in fichiers:
        if f == SCRIPT:
            tete_a, anc = decouper(git("show", f"{base}:{SCRIPT}"))
            tete_n, _ = decouper(git("show", f"{commit}:{SCRIPT}"))
            if tete_a != tete_n:
                return "TOUT"
            a_jouer |= {n for n, t in nouv.items() if anc.get(n) != t}
            continue
        nom = os.path.basename(f)
        if f.startswith("lang/"):
            textes = textes_lang(base, commit, f)
            _, anc = decouper(git("show", f"{base}:{SCRIPT}"))
            trouve = {n for n, t in nouv.items() if "check_keys" in t
                      or any(x in t or x in anc.get(n, "") for x in textes)}
            a_jouer |= trouve
            continue
        noms = {nom}
        if f.startswith("includes/"):
            noms |= citants(nom, commit) - {nom}
        trouve = {n for n, t in nouv.items() if any(cite(x, t) for x in noms)}
        if not trouve:
            return "TOUT"
        a_jouer |= trouve
    reste = a_jouer - {"0", "1"}
    if not reste:
        return "1" if a_jouer else "RIEN"
    return " ".join(sorted(reste, key=int))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    print(sections(sys.argv[1], sys.argv[2]))
