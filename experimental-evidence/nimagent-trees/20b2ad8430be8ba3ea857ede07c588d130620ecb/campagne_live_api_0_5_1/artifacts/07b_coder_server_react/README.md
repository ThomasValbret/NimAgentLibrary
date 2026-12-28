# Serveur Web Nim

## Description
Ce dépôt contient un petit serveur web écrit en Nim qui permet aux utilisateurs de s'inscrire via un formulaire.

## Fonctionnalités
1. **Page d'accueil HTML simple**
   - Affiche un message de bienvenue et un formulaire d'inscription.
2. **Processus d'inscription**
   - Formulaire pour le nom et l'email de l'utilisateur.
   - Enregistrement des informations en mémoire.
3. **Confirmation après inscription**
   - Affiche un message de remerciement après l'inscription.

## Lancer le serveur
Vous pouvez compiler le code en Nim et lancer le serveur avec la commande suivante:

```bash
nim c -d:nodebug server.nim
./server
```

Le serveur fonctionnera sur [http://localhost:8080](http://localhost:8080) et vous pourrez accéder à la page d'accueil.