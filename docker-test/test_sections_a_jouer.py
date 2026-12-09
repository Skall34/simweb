"""Tests du choix des sections du hook pre-push (python docker-test/test_sections_a_jouer.py)."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sections_a_jouer as sj  # noqa: E402

ICI = os.path.dirname(os.path.abspath(__file__))


def script(*sections):
    return "set -u\n" + "".join(f'echo "== {n}. titre =="\n{corps}\n' for n, corps in sections)


class Dependances(unittest.TestCase):
    def test_variable_posee_par_une_section_precedente(self):
        d = sj.dependances(script(("10", 'PID=$(sq "x")'), ("11", 'PID2=$(sq "y")'), ("16", 'sq "$PID $PID2"')))
        self.assertEqual({"10", "11"}, d["16"])

    def test_variable_redefinie_dans_la_section_meme(self):
        d = sj.dependances(script(("5", "CJ=$(mktemp)"), ("6", 'CJ=$(mktemp); curl -b "$CJ"')))
        self.assertEqual(set(), d["6"])

    def test_derniere_section_qui_definit(self):
        d = sj.dependances(script(("3", "R=1"), ("7", "R=2"), ("9", 'echo "$R"')))
        self.assertEqual({"7"}, d["9"])

    def test_sections_0_et_1_jamais_ajoutees(self):
        d = sj.dependances(script(("0", "X=1"), ("1", "Y=2"), ("4", 'echo "$X $Y"')))
        self.assertEqual(set(), d["4"])

    def test_php_entre_apostrophes_ignore(self):
        # $d du PHP n'est pas la variable d du bash d'une autre section
        d = sj.dependances(script(("5", 'd="x"'), ("20", "php -r '$d=json_decode(1); echo $d;'")))
        self.assertEqual(set(), d["20"])

    def test_apostrophe_d_un_commentaire(self):
        d = sj.dependances(script(("9", "L=1"), ("26", "# l'adresse de contact\nfor L in fr en; do echo \"$L\"; done")))
        self.assertEqual(set(), d["26"])

    def test_apostrophes_dans_des_guillemets_et_sql_imbrique(self):
        # '$PID' dans un SQL entre guillemets, dans $( ) : c'est bien une variable bash
        d = sj.dependances(script(("10", "PID=3"), ("12", "check_in \"l'avion\" \"$(sq \"SELECT 1 WHERE id='$PID'\")\"")))
        self.assertEqual({"10"}, d["12"])

    def test_local_a_plusieurs_variables(self):
        d = sj.dependances(script(("5", "a=1; d=2"), ("12", 'volt(){ local f=$1 d=$2 a=$3\n  echo "$d $a"\n}')))
        self.assertEqual(set(), d["12"])

    def test_fonction_sur_plusieurs_lignes(self):
        d = sj.dependances(script(("4", "postvol(){\n  curl x\n}"), ("8", "postvol A B")))
        self.assertEqual({"4"}, d["8"])

    def test_fonction_sur_une_ligne_gardee_mais_ses_variables_suivies(self):
        # run_tests.sh garde la fonction ; elle lit TOK, posé par la section 11
        d = sj.dependances(script(("11", "TOK=abc"), ("13", 'volh(){ curl -d "t=$TOK" "$1"; }'), ("20", "volh u")))
        self.assertEqual({"11"}, d["20"])

    def test_heredoc_litteral_ignore(self):
        d = sj.dependances(script(("5", "x=1"), ("22", "cat > f.php <<'PHPEOF'\n<?php echo $x;\nPHPEOF\necho ok")))
        self.assertEqual(set(), d["22"])

    def test_fermeture_de_proche_en_proche(self):
        self.assertEqual({"19", "18", "11", "10"}, sj.fermeture({"19"}, {"19": {"18", "11"}, "11": {"10"}, "18": {"10"}}))


class VraiScript(unittest.TestCase):
    """Sections qui échouaient seules le 09/12/2026 (variable non définie ou donnée absente)."""

    @classmethod
    def setUpClass(cls):
        with open(os.path.join(ICI, "run_tests.sh"), encoding="utf-8") as f:
            cls.d = sj.dependances(f.read())

    def test_16_a_besoin_de_11_pid2_et_test02(self):
        self.assertIn("11", self.d["16"])

    def test_19_a_besoin_de_18_pw1(self):
        self.assertIn("18", self.d["19"])

    def test_22_a_besoin_de_21_repo(self):
        self.assertIn("21", self.d["22"])

    def test_6_a_besoin_de_5_cj(self):
        self.assertIn("5", self.d["6"])


if __name__ == "__main__":
    unittest.main()
