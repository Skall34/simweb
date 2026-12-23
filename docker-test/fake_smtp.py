"""Faux serveur SMTP pour la batterie (section 21) : jamais de vrai envoi.

Répond selon la partie locale du destinataire, pour imiter les réponses d'OVH :
  ok@...      message accepté
  spam@...    DATA refusé : 550 5.7.1
  quota@...   DATA refusé : 451 4.7.1 (temporaire)
  ovhquota@.. DATA refusé : 550 5.7.0 « Mail quota exceeded » (le quota d'OVH, partagé par l'IP de l'hébergement, 23/12/2026)
  flaky*@...  DATA refusé en 451 au premier essai (par partie locale), accepté au suivant
  rcptko@...  destinataire refusé : 550 5.1.1
AUTH PLAIN accepté quel que soit le mot de passe (jamais renvoyé dans les réponses),
sauf pour l'utilisateur « authko » : 535 5.7.8 (mot de passe SMTP changé chez l'hébergeur).
Second argument facultatif : dossier où écrire chaque message accepté (dernier.eml, et rcpt_<partie locale>.eml par destinataire),
pour vérifier le contenu d'un mail (section 23 : mail de réservation en HTML).
Troisième argument facultatif « muet » : connexion acceptée mais aucune réponse, jamais (serveur SMTP bloqué ;
section 28 : la réponse à SimAddon ou au navigateur ne doit pas attendre les mails). Dossier « - » : aucun.
"""
import base64
import socketserver
import sys
import time

ESSAIS = {}
DOSSIER = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] != "-" else None
MUET = len(sys.argv) > 3 and sys.argv[3] == "muet"


class Session(socketserver.StreamRequestHandler):
    def ecrire(self, ligne):
        self.wfile.write((ligne + "\r\n").encode())

    def reponse_auth(self, b64):
        try:
            utilisateur = base64.b64decode(b64).split(b"\0")[1].decode(errors="replace")
        except Exception:
            utilisateur = ""
        if utilisateur == "authko":
            self.ecrire("535 5.7.8 Authentification refusee (test)")
        else:
            self.ecrire("235 2.7.0 Authentication successful")

    def handle(self):
        if MUET:
            time.sleep(600)
            return
        self.ecrire("220 faux-smtp.test ESMTP")
        rcpt = ""
        attente_auth = False
        while True:
            brut = self.rfile.readline()
            if not brut:
                return
            ligne = brut.decode(errors="replace").rstrip("\r\n")
            cmd = ligne.upper()
            if attente_auth:
                attente_auth = False
                self.reponse_auth(ligne)
            elif cmd.startswith(("EHLO", "HELO")):
                self.ecrire("250-faux-smtp.test")
                self.ecrire("250-AUTH PLAIN")
                self.ecrire("250 8BITMIME")
            elif cmd.startswith("AUTH PLAIN"):
                if len(ligne.split()) > 2:
                    self.reponse_auth(ligne.split()[2])
                else:
                    attente_auth = True
                    self.ecrire("334 ")
            elif cmd.startswith("MAIL FROM"):
                self.ecrire("250 2.1.0 Ok")
            elif cmd.startswith("RCPT TO"):
                rcpt = ligne.split(":", 1)[1].strip(" <>").split("@")[0].lower()
                if rcpt == "rcptko":
                    self.ecrire("550 5.1.1 Destinataire inconnu (test)")
                else:
                    self.ecrire("250 2.1.5 Ok")
            elif cmd == "DATA":
                self.ecrire("354 Fin par <CRLF>.<CRLF>")
                message = []
                while True:
                    l2 = self.rfile.readline()
                    if not l2 or l2 in (b".\r\n", b".\n"):
                        break
                    message.append(l2[1:] if l2.startswith(b"..") else l2)
                ESSAIS[rcpt] = ESSAIS.get(rcpt, 0) + 1
                if rcpt == "spam":
                    self.ecrire("550 5.7.1 Message refuse : spam (test)")
                elif rcpt == "ovhquota":
                    self.ecrire("550 5.7.0 Mail quota exceeded for noreply@example.invalid: You have exceeded the limit of 200 messages per hour and per account. Please, re-try later. (test)")
                elif rcpt == "quota" or (rcpt.startswith("flaky") and ESSAIS[rcpt] == 1):
                    self.ecrire("451 4.7.1 Trop de messages, reessayez plus tard (test)")
                else:
                    if DOSSIER:
                        # dernier.eml : dernier message ; rcpt_<partie locale>.eml : dernier message de ce destinataire
                        # tous_<n°>_<partie locale>.eml : chaque message gardé (section 29 : un mail tardif d'une autre
                        # section, arrivé sur ce serveur, ne doit pas masquer celui qu'on cherche)
                        local = "".join(c for c in rcpt if c.isalnum() or c in "-_.")
                        ESSAIS["#"] = ESSAIS.get("#", 0) + 1
                        for nom in ("dernier.eml", "rcpt_" + local + ".eml", "tous_%04d_%s.eml" % (ESSAIS["#"], local)):
                            with open(DOSSIER + "/" + nom, "wb") as f:
                                f.write(b"".join(message))
                    self.ecrire("250 2.0.0 Ok: queued")
            elif cmd == "RSET":
                self.ecrire("250 2.0.0 Ok")
            elif cmd == "QUIT":
                self.ecrire("221 2.0.0 Bye")
                return
            else:
                self.ecrire("250 Ok")


class Serveur(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 2525
    with Serveur(("0.0.0.0", port), Session) as s:
        s.serve_forever()
