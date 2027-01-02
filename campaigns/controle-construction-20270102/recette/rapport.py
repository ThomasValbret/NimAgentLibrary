from pathlib import Path
import csv,zipfile,io
root=Path(__file__).resolve().parents[1]
def block(s,lang='nim'):return chr(96)*3+lang+'\n'+s.rstrip()+'\n'+chr(96)*3
parts=['''# Limites du rôle coder · contrôle technique hors ligne

Ce dossier isole des simulations locales de construction et de journalisation. Aucun de ces passages ne contribue au bilan des campagnes réelles. Aucun appel réseau externe. Le SDK reste à la révision [7d8af1aa](https://github.com/ThomasValbret/NimAgentLibrary/tree/7d8af1aa3ead10208aec5b5240f386e64a3aacd9). Nim 2.4.2.

La voie usuelle pour remplacer une seule valeur du profil est de construire la configuration avec roleConfig(role = coder, modules = …), de fixer cfg.maxSteps puis de passer config = cfg à newAgent. Le harnais [profil](agents/profil.nim) conserve ainsi les autres plafonds du rôle. Pour choisir toute la politique, les fichiers [etendu](agents/etendu.nim) et [veille](agents/veille.nim) combinent les instructions de rolePreset(coder).profile et une AgentConfig explicite. Avec les valeurs zéro, les trois compteurs sont sans plafond. La voie déclarative [direct](agents/direct.nim) utilise lifecycle. La [composition du SDK](https://github.com/ThomasValbret/NimAgentLibrary/blob/7d8af1aa3ead10208aec5b5240f386e64a3aacd9/src/nimagent/composition.nim#L259) conserve le minimum de la demande et du maximum du profil coder de 24 étapes.

Une suite fixe de 27 réponses d'outil puis un texte terminal est servie par le [simulateur](simulateur.py). Elle permet de vérifier où la boucle s'arrête. Les fichiers contiennent toute la configuration active. La sélection des outils de l’agent appartient au SDK. Aucun passage ne teste la qualité du travail d'un modèle. Le simulateur demande aussi d'exécuter la suite du projet incomplet, dont les erreurs sont attendues. La commande composée est bloquée dans les deux configurations directes avec la sécurité du SDK active. L'appel simple par arguments est accepté dans le passage direct long. Les cas explicitement en security = false sont limités au bac isolé. Le contrôle Luna n'autorise aucun shell.

[Résultats](resultats.csv) · [Sources](agents) · [Préparation et Omnitest](preuves/omnitest.zip) · [Première série et ses brouillons](preuves/serie-initiale.zip). La première préparation a rencontré un groupe de contrôle Linux sans délégation des limites. Le [lanceur](isolation.py) initialise désormais les contrôleurs. La deuxième série utilise des arguments nommés, des déclarations distinctes et la sortie tracing en mode direct. Les deux séries donnent les mêmes arrêts. Le journal opérationnel et les artefacts sont exportés avec le stockage du SDK. La capture des corps passe par le magasin SDK. Les sorties de console sont séparées de la dernière ligne JSON par le lanceur. La validation est rejouable hors ligne avec python3 -B recette/verifier.py après extraction. Le binaire facultatif relire recompilé par build.sh vérifie les lectures avec le SDK.

| Agent | Tentatives | État | Motif | Journal | Pièces |
|---|---:|---|---|---|---|''']
for v in csv.DictReader((root/'resultats.csv').open()):
 k=v['agent']
 parts.append(f"| {k} | {v['appels']} | {v['fin']} | {v['motif']} | {v['validité']} | [ZIP](preuves/{k}.zip) |")
parts+=['\n## Consigne exacte des simulations\n','Le pilote donne les paramètres de connexion locale, les chemins autorisés, la commande de vérification et le champ goal sur une ligne JSON. Un seul appel à runSync avec ce dernier champ. Aucune relance. La simulation ne tente pas de résoudre la consigne.',block((root/'mission.txt').read_text(),'text'),'Les essais de canaux passent « Affiche le mot quai. » via --prompt ou via un pseudo-terminal, puis /quit dans le TUI. Les [preuves CLI](qa/interface_cli.json) et [TUI](qa/interface_tui.json) ne sont pas incluses dans les compteurs métier.']
for a in sorted((root/'agents').glob('*.nim')):
 parts += ['\n### '+a.name+'\n',block(a.read_text())]
parts+=['\n## Sources des premiers contrôles uniquement\n']
with zipfile.ZipFile(root/'preuves/serie-initiale.zip') as z:
 for f in z.namelist():
  if f.startswith('agents/') and f.endswith('.nim') and (root/f).read_bytes()!=z.read(f):parts+=['\n### '+f+'\n',block(z.read(f).decode())]
 with zipfile.ZipFile(io.BytesIO(z.read('preuves/preparation.zip'))) as other:
  parts+=['\n### Brouillon de préparation\n',block(other.read('brouillon/veille.nim').decode())]
(root/'README.md').write_text('\n'.join(parts)+'\n')
