"""Produire les annexes depuis les fichiers réellement utilisés, sans requête réseau."""
from hashlib import sha256
from pathlib import Path
import html
import re

ROOT = Path(__file__).resolve().parents[1]
AGENTS = {"repere": "Repère", "executif": "Exécutif"}
INTRO = (
    "Omnitest lance campagne.py. Pour chaque essai, le lanceur lit mission.txt en UTF-8, "
    "retire les blancs aux extrémités et place le texte dans le champ mission d’un objet JSON. "
    "Il écrit une seule ligne sur l’entrée standard du binaire, puis ferme cette entrée. "
    "Le binaire lit cet objet par parseJson(stdin.readLine()) et exécute une fois "
    'agent.runSync(host["mission"].getStr). Le rôle coder vient de roleConfig. '
    "Les six noms de fichiers et le chemin du dossier de connexion figurent dans la consigne. "
    "L’hôte fournit aussi la racine /travail et déclare /travail/Bibliotheque/Fabrication "
    "comme répertoire du module documentaire. Aucun rappel, barème ou résultat des contrôles "
    "n’est envoyé à l’agent pendant le travail."
)
PROJECTION = (
    "Dans chacune des 32 premières requêtes du SDK et dans chacun des 32 corps envoyés aux "
    "fournisseurs, la consigne figure une fois à l’identique dans un message de rôle user, "
    "après [RETAINED USER MESSAGE]. Le SDK y joint son catalogue et prépare le contexte "
    "de décision. La consigne ci-dessous est le texte initial de l’utilisateur du banc. "
    "Le premier appel complet comporte également les instructions et le contexte du SDK."
)
BOUNDARY = (
    "Chaque bloc reproduit un fichier Nim autonome utilisé dans G et H. Seul nimagent est importé. "
    "Les deux fichiers contiennent aussi la lecture de l’entrée standard, la configuration, "
    "un rappel d’autorisation du shell et l’émission des preuves. La politique permissive "
    "du shell et security = false sont réservées à l’enceinte isolée de cette qualification."
)
START = "<!-- sources-campagne:debut -->"
END = "<!-- sources-campagne:fin -->"

def materials():
    paths = sorted((ROOT / "agents").glob("*.nim"))
    assert {p.stem for p in paths} == set(AGENTS)
    goal = (ROOT / "mission.txt").read_text(encoding="utf-8").strip()
    code = {}
    for key in AGENTS:
        raw = (ROOT / "agents" / (key + ".nim")).read_bytes()
        code[key] = raw.decode("utf-8")
        assert re.findall(r"^\s*(?:from|include|import)\b[^\n]*", code[key], re.M) == ["import nimagent"]
        assert code[key].count('agent.runSync(host["mission"].getStr)') == 1
        assert goal not in code[key]
    assert code["executif"].replace(", cognitionModule(amExecutive)", "") == code["repere"]
    return goal, code

def markdown(prefix=""):
    goal, code = materials()
    parts = [START, "## Consigne et code exact des agents", INTRO, PROJECTION,
             f"### Texte transmis depuis [mission.txt]({prefix}mission.txt)",
             "```text\n" + goal + "\n```",
             "Empreinte SHA-256 du texte transmis après retrait du saut de ligne final "
             f"`{sha256(goal.encode()).hexdigest()}`.", BOUNDARY]
    for key, name in AGENTS.items():
        path = f"agents/{key}.nim"
        parts.extend([f"### {name} · [{path}]({prefix}{path})",
                      "```nim\n" + code[key] + "```",
                      f"SHA-256 du fichier `{sha256(code[key].encode()).hexdigest()}`."])
    return "\n\n".join(parts + [END])

def html_section():
    goal, code = materials()
    blocks = ['<section id="reproduction"><h2>Consigne et code des agents</h2>',
              '<p>' + html.escape(INTRO) + '</p>', '<p>' + html.escape(PROJECTION) + '</p>']
    for label, body in [('Consigne initiale · mission.txt', goal)] + [
        (f"{name} · agents/{key}.nim", code[key]) for key, name in AGENTS.items()
    ]:
        blocks.append('<details><summary>' + html.escape(label) + '</summary><pre><code>' +
                      html.escape(body) + '</code></pre></details>')
    blocks.append('<p>' + html.escape(BOUNDARY) + '</p></section>')
    return '\n'.join(blocks)

def update():
    for path, prefix in [(ROOT / "README.md", ""), (ROOT / "diagnostic-g/incident.md", "../")]:
        original = path.read_text(encoding="utf-8")
        article = original.split(START)[0].rstrip()
        path.write_text(article + "\n\n" + markdown(prefix) + "\n", encoding="utf-8")

def check_reports():
    for path, prefix in [(ROOT / "README.md", ""), (ROOT / "diagnostic-g/incident.md", "../")]:
        report = path.read_text(encoding="utf-8")
        assert report.count(START) == 1 and report.endswith(markdown(prefix) + "\n"), path
    assert html_section() in (ROOT / "gazette.html").read_text(encoding="utf-8")

if __name__ == "__main__":
    update()
