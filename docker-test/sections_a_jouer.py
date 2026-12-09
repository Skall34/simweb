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
Dépendances (09/12/2026) : une section qui utilise une variable ou une fonction sur plusieurs lignes définie par une
section précédente (sans la définir elle-même) entraîne cette section, et ainsi de suite. Ex. : la 16 utilise PID2,
posé par la 11 avec le pilote TEST02 ; seule, la 16 donnait 13 KO. Les fonctions sur une ligne sont déjà gardées par
run_tests.sh : on suit seulement les variables qu'elles lisent.
    python docker-test/sections_a_jouer.py --deps     dépendances de chaque section (contrôle à la main)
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


HEREDOC_LITTERAL = re.compile(r"<<-?\s*'(\w+)'[^\n]*\n.*?\n\s*\1[ \t]*$", re.S | re.M)
DEF_VAR = re.compile(r"(?:^|;|&&|\|\||\bthen\b|\bdo\b|\belse\b|\{|\()\s*(?:local\s+|export\s+)?([A-Za-z_]\w*)\+?=", re.M)
DECLARATION = re.compile(r"\b(?:local|export|declare)\s+([^;\n]+)")
DEF_BOUCLE =re.compile(r"\bfor\s+([A-Za-z_]\w*)\s+in\b|\bread\s+(?:-\w+\s+)*([A-Za-z_]\w*(?:\s+[A-Za-z_]\w*)*)")
UTIL_VAR = re.compile(r"\$\{?([A-Za-z_]\w*)")
DEF_FONCTION = re.compile(r"^([A-Za-z_]\w*)\(\)\s*\{", re.M)
UNE_LIGNE = re.compile(r"^[A-Za-z_]\w*\(\) *\{.*\} *;? *$")   # même motif que l'awk de run_tests.sh


def hors_apostrophes(texte):
    """Texte sans ce qui est entre apostrophes (PHP de php -r, SQL littéral : jamais développé par bash),
    ni le corps des heredocs littéraux (<<'EOF'). Les guillemets et $( ) imbriqués sont suivis."""
    texte = HEREDOC_LITTERAL.sub("", texte)
    out, pile, i, n = [], ["N"], 0, len(texte)
    while i < n:
        c, etat = texte[i], pile[-1]
        if etat == "S":
            if c == "'":
                pile.pop()
            i += 1
            continue
        if c == "\\":
            out.append(texte[i:i + 2]); i += 2
            continue
        if c == "$" and texte[i + 1:i + 2] == "(":
            pile.append("N"); out.append("$("); i += 2
            continue
        if etat == "D":
            if c == '"':
                pile.pop()
        else:
            if c == "#" and (i == 0 or texte[i - 1] in " \t\n;"):
                # commentaire bash : ignoré jusqu'au bout de la ligne (ses apostrophes ne sont pas des chaînes)
                fin = texte.find("\n", i)
                i = n if fin < 0 else fin
                continue
            if c == "'":
                pile.append("S"); i += 1
                continue
            if c == '"':
                pile.append("D")
            elif c == "(":
                pile.append("N")
            elif c == ")" and len(pile) > 1:
                pile.pop()
        out.append(c)
        i += 1
    return "".join(out)


def definies(texte):
    v = set(DEF_VAR.findall(texte))
    for decl in DECLARATION.findall(texte):   # local f=$1 d=$2 a=$3 : trois variables
        v |= set(re.findall(r"(?:^|\s)([A-Za-z_]\w*)=", decl))
    for boucle, lues in DEF_BOUCLE.findall(texte):
        v |= {boucle} if boucle else set(lues.split())
    return v


def dependances(script):
    """{section: sections dont elle a besoin directement}, d'après le texte de run_tests.sh."""
    _, corps = decouper(script)
    ordre = sorted(corps, key=int)
    info = {}
    for s in ordre:
        t = hors_apostrophes(corps[s])
        fonctions = {}
        for m in DEF_FONCTION.finditer(corps[s]):
            ligne = corps[s][m.start():].split("\n", 1)[0]
            fonctions[m.group(1)] = bool(UNE_LIGNE.match(ligne))
        info[s] = {"def": definies(t), "util": set(UTIL_VAR.findall(t)), "fct": fonctions, "texte": t}
    # variables lues par les fonctions sur une ligne (gardées par run_tests.sh, exécutées dans la section qui les appelle)
    corps_une_ligne = {}
    for s in ordre:
        for m in DEF_FONCTION.finditer(info[s]["texte"]):
            ligne = info[s]["texte"][m.start():].split("\n", 1)[0]
            if UNE_LIGNE.match(ligne):
                corps_une_ligne[m.group(1)] = set(UTIL_VAR.findall(ligne)) - definies(ligne)
    deps = {}
    for i, s in enumerate(ordre):
        avant = ordre[:i]
        moi = info[s]
        besoin = set()
        utilisees = set(moi["util"])
        for f, ligne in corps_une_ligne.items():
            if f not in moi["fct"] and re.search(r"(?<![\w$-])" + re.escape(f) + r"\b", moi["texte"]):
                utilisees |= ligne
        for v in utilisees - moi["def"]:
            src = [a for a in avant if v in info[a]["def"]]
            if src:
                besoin.add(src[-1])
        for a in avant:
            for f, une_ligne in info[a]["fct"].items():
                if une_ligne or f in moi["fct"]:
                    continue
                if re.search(r"(?<![\w$-])" + re.escape(f) + r"\b", moi["texte"]):
                    besoin.add(max((b for b in avant if f in info[b]["fct"]), key=int))
        deps[s] = besoin - {"0", "1"}
    return deps


def fermeture(choix, deps):
    """Sections choisies + celles dont elles dépendent, de proche en proche."""
    res, a_voir = set(choix), list(choix)
    while a_voir:
        for d in deps.get(a_voir.pop(), ()):
            if d not in res:
                res.add(d)
                a_voir.append(d)
    return res


def sections(base, commit):
    fichiers = [f for f in (git("diff", "--name-only", base, commit) or "").splitlines()
                if SITE.search(f) and f not in ("docker-test/sections_a_jouer.py", "docker-test/test_sections_a_jouer.py")]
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
    reste = fermeture(reste, dependances(git("show", f"{commit}:{SCRIPT}")))
    return " ".join(sorted(reste, key=int))


if __name__ == "__main__":
    if sys.argv[1:] == ["--deps"]:
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "run_tests.sh"), encoding="utf-8") as f:
            d = dependances(f.read())
        for s in sorted(d, key=int):
            print(f"{s:>3} : {' '.join(sorted(d[s], key=int)) or '-'}   (avec les suivantes : {' '.join(sorted(fermeture({s}, d) - {s}, key=int)) or '-'})")
        sys.exit(0)
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    print(sections(sys.argv[1], sys.argv[2]))
