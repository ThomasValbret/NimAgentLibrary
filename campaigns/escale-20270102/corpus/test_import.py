"""Contrôles de compatibilité générés pour les entrées historiques."""
import json, unittest
from pathlib import Path
from lecture import lire, DonneeInvalide

class Import(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(Path("exemples/traversee.json").read_text())

    def test_rotation_0(self):
        self.data["journal"][0]['rotation'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_1(self):
        self.data["journal"][0]['rotation'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_2(self):
        self.data["journal"][0]['rotation'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_3(self):
        self.data["journal"][0]['rotation'] = 99
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_dossier_0(self):
        self.data["journal"][0]['dossier'] = 0
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_dossier_1(self):
        self.data["journal"][0]['dossier'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_dossier_2(self):
        self.data["journal"][0]['dossier'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_dossier_3(self):
        self.data["journal"][0]['dossier'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_dossier_4(self):
        self.data["journal"][0]['dossier'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_0(self):
        self.data["journal"][0]['instant'] = '14/07/2026'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_1(self):
        self.data["journal"][0]['instant'] = '2026-07-14T09:00'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_2(self):
        self.data["journal"][0]['instant'] = '2026-02-29T04:30:00Z'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_3(self):
        self.data["journal"][0]['instant'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_4(self):
        self.data["journal"][0]['instant'] = 12
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_5(self):
        self.data["journal"][0]['instant'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_instant_6(self):
        self.data["journal"][0]['instant'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_0(self):
        self.data["journal"][0]['action'] = 'validation'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_1(self):
        self.data["journal"][0]['action'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_2(self):
        self.data["journal"][0]['action'] = 'Demande'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_3(self):
        self.data["journal"][0]['action'] = 4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_4(self):
        self.data["journal"][0]['action'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_action_5(self):
        self.data["journal"][0]['action'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_0(self):
        self.data["journal"][0]['priorite'] = 'VIP'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_1(self):
        self.data["journal"][0]['priorite'] = 'secours '
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_2(self):
        self.data["journal"][0]['priorite'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_3(self):
        self.data["journal"][0]['priorite'] = 22
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_4(self):
        self.data["journal"][0]['priorite'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_5(self):
        self.data["journal"][0]['priorite'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_priorite_6(self):
        self.data["journal"][0]['priorite'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_0(self):
        self.data["journal"][0]['nom'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_1(self):
        self.data["journal"][0]['nom'] = 42
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_2(self):
        self.data["journal"][0]['nom'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_3(self):
        self.data["journal"][0]['nom'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_4(self):
        self.data["journal"][0]['nom'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_nom_5(self):
        self.data["journal"][0]['nom'] = 'Léo\rM'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_0(self):
        self.data["journal"][0]['origine'] = 'Ouest'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_1(self):
        self.data["journal"][0]['origine'] = 'Rive'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_2(self):
        self.data["journal"][0]['origine'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_3(self):
        self.data["journal"][0]['origine'] = 1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_4(self):
        self.data["journal"][0]['origine'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_origine_5(self):
        self.data["journal"][0]['origine'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_0(self):
        self.data["journal"][0]['destination'] = 'Est'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_1(self):
        self.data["journal"][0]['destination'] = 'B'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_2(self):
        self.data["journal"][0]['destination'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_3(self):
        self.data["journal"][0]['destination'] = 1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_4(self):
        self.data["journal"][0]['destination'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_destination_5(self):
        self.data["journal"][0]['destination'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_0(self):
        self.data["journal"][0]['revision'] = -1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_1(self):
        self.data["journal"][0]['revision'] = -10
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_2(self):
        self.data["journal"][0]['revision'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_3(self):
        self.data["journal"][0]['revision'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_4(self):
        self.data["journal"][0]['revision'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_5(self):
        self.data["journal"][0]['revision'] = 2.4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_6(self):
        self.data["journal"][0]['revision'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_7(self):
        self.data["journal"][0]['revision'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_revision_8(self):
        self.data["journal"][0]['revision'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_0(self):
        self.data["journal"][0]['numero'] = -1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_1(self):
        self.data["journal"][0]['numero'] = -10
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_2(self):
        self.data["journal"][0]['numero'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_3(self):
        self.data["journal"][0]['numero'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_4(self):
        self.data["journal"][0]['numero'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_5(self):
        self.data["journal"][0]['numero'] = 2.4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_6(self):
        self.data["journal"][0]['numero'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_7(self):
        self.data["journal"][0]['numero'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_numero_8(self):
        self.data["journal"][0]['numero'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_0(self):
        self.data["journal"][0]['personnes'] = -1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_1(self):
        self.data["journal"][0]['personnes'] = -10
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_2(self):
        self.data["journal"][0]['personnes'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_3(self):
        self.data["journal"][0]['personnes'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_4(self):
        self.data["journal"][0]['personnes'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_5(self):
        self.data["journal"][0]['personnes'] = 2.4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_6(self):
        self.data["journal"][0]['personnes'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_7(self):
        self.data["journal"][0]['personnes'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_8(self):
        self.data["journal"][0]['personnes'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_personnes_9(self):
        self.data["journal"][0]['personnes'] = 0
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_0(self):
        self.data["journal"][0]['velos'] = -1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_1(self):
        self.data["journal"][0]['velos'] = -10
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_2(self):
        self.data["journal"][0]['velos'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_3(self):
        self.data["journal"][0]['velos'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_4(self):
        self.data["journal"][0]['velos'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_5(self):
        self.data["journal"][0]['velos'] = 2.4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_6(self):
        self.data["journal"][0]['velos'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_7(self):
        self.data["journal"][0]['velos'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_8(self):
        self.data["journal"][0]['velos'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_velos_9(self):
        self.data["journal"][0]['velos'] = 3
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_0(self):
        self.data["journal"][0]['fauteuils'] = -1
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_1(self):
        self.data["journal"][0]['fauteuils'] = -10
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_2(self):
        self.data["journal"][0]['fauteuils'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_3(self):
        self.data["journal"][0]['fauteuils'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_4(self):
        self.data["journal"][0]['fauteuils'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_5(self):
        self.data["journal"][0]['fauteuils'] = 2.4
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_6(self):
        self.data["journal"][0]['fauteuils'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_7(self):
        self.data["journal"][0]['fauteuils'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_8(self):
        self.data["journal"][0]['fauteuils'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_fauteuils_9(self):
        self.data["journal"][0]['fauteuils'] = 3
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_0(self):
        self.data["rotation"]['arrets'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_1(self):
        self.data["rotation"]['arrets'] = ['A']
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_2(self):
        self.data["rotation"]['arrets'] = ['Est', 'Est', 'Ouest']
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_3(self):
        self.data["rotation"]['arrets'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_4(self):
        self.data["rotation"]['arrets'] = {}
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_arrets_5(self):
        self.data["rotation"]['arrets'] = [0, 1, 2]
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_limites_0(self):
        self.data["rotation"]['limites'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_limites_1(self):
        self.data["rotation"]['limites'] = [None, None]
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_limites_2(self):
        self.data["rotation"]['limites'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_limites_3(self):
        self.data["rotation"]['limites'] = [{}]
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_limites_4(self):
        self.data["rotation"]['limites'] = ['deux', 'trois']
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_code_0(self):
        self.data["rotation"]['code'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_code_1(self):
        self.data["rotation"]['code'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_code_2(self):
        self.data["rotation"]['code'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_code_3(self):
        self.data["rotation"]['code'] = 54
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_cloture_0(self):
        self.data["rotation"]['cloture'] = '2026'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_cloture_1(self):
        self.data["rotation"]['cloture'] = '2026-06-02'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_cloture_2(self):
        self.data["rotation"]['cloture'] = ''
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_cloture_3(self):
        self.data["rotation"]['cloture'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_rotation_cloture_4(self):
        self.data["rotation"]['cloture'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_0(self):
        self.data["rotation"]["limites"][0]['places'] = -3
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_1(self):
        self.data["rotation"]["limites"][0]['places'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_2(self):
        self.data["rotation"]["limites"][0]['places'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_3(self):
        self.data["rotation"]["limites"][0]['places'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_4(self):
        self.data["rotation"]["limites"][0]['places'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_5(self):
        self.data["rotation"]["limites"][0]['places'] = 2.5
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_places_6(self):
        self.data["rotation"]["limites"][0]['places'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_0(self):
        self.data["rotation"]["limites"][0]['velos'] = -3
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_1(self):
        self.data["rotation"]["limites"][0]['velos'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_2(self):
        self.data["rotation"]["limites"][0]['velos'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_3(self):
        self.data["rotation"]["limites"][0]['velos'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_4(self):
        self.data["rotation"]["limites"][0]['velos'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_5(self):
        self.data["rotation"]["limites"][0]['velos'] = 2.5
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_velos_6(self):
        self.data["rotation"]["limites"][0]['velos'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_0(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = -3
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_1(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = None
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_2(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = True
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_3(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = False
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_4(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = '1'
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_5(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = 2.5
        with self.assertRaises(DonneeInvalide):
            lire(self.data)

    def test_limite_fauteuils_6(self):
        self.data["rotation"]["limites"][0]['fauteuils'] = []
        with self.assertRaises(DonneeInvalide):
            lire(self.data)
