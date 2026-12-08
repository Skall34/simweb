"""Lit un mail capté par fake_smtp.py (dernier.eml) pour la batterie (section 23).

Usage : python lire_mail.py <fichier.eml> sujet|type|html|texte|pj
  sujet  objet décodé (=?UTF-8?...?= -> texte)
  type   type MIME du message (multipart/alternative attendu pour un mail HTML + texte)
  html   partie text/html décodée (base64, quoted-printable)
  texte  partie text/plain décodée
  pj     pièces jointes, une par ligne : nom, type, 4 premiers octets (section 29 : certificat PDF)
Rien n'est affiché si la partie demandée est absente.
"""
import email
import email.policy
import sys

fichier, quoi = sys.argv[1], sys.argv[2]
with open(fichier, "rb") as f:
    msg = email.message_from_binary_file(f, policy=email.policy.default)

sys.stdout.reconfigure(encoding="utf-8")
if quoi == "sujet":
    print(str(msg["Subject"] or ""))
elif quoi == "type":
    print(msg.get_content_type())
elif quoi == "pj":
    # pièces jointes : « nom type début » par ligne (début : 4 premiers octets, %PDF pour un PDF)
    for partie in msg.iter_attachments():
        contenu = partie.get_payload(decode=True) or b""
        print(partie.get_filename(), partie.get_content_type(), contenu[:4].decode("latin-1"))
else:
    voulu = "text/html" if quoi == "html" else "text/plain"
    for partie in msg.walk():
        if partie.get_content_type() == voulu and not partie.is_multipart():
            print(partie.get_content())
            break
