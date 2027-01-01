# NimAgent Desktop

[Manuel en français](../../docs/guides/remote.fr.md#ouvrir-la-console-graphique-sous-linux-ou-windows) · [Démarrage rapide](LISEZ-MOI.txt) · [Exemple d’agent](../../examples/remote/workshop.nim)

Ce paquet Nimble est la console de bureau pour Linux et Windows x64. La bibliothèque `nimagent` reste indépendante des bibliothèques graphiques. Le processus Nim héberge la flotte, les canaux et, si vous le configurez, le relais d’inférence. La fenêtre affiche les ressources intégrées de la console dans WebKitGTK ou WebView2. Aucun serveur Web public, service permanent ou agent n’est installé par le paquet.

## Compiler la console complète

Utilisez **le SDK de cette révision** avec Nim 2.4+, Nimble et un compilateur C. Une ancienne distribution portant le même numéro de version peut ne pas inclure le contrôleur. Suivez les instructions de votre plateforme avant la compilation.

- **Linux** — GTK 3, WebKitGTK 4.1 (2.40+), OpenSSL 3 et les certificats racine. Sur Debian 13, `sudo apt install libgtk-3-0t64 libwebkit2gtk-4.1-0 libssl3t64 ca-certificates`. Les liaisons Nim chargent les bibliothèques du système à l’exécution.
- **Windows x64** — Utilisez MinGW-w64 et le runtime [WebView2 Evergreen](https://developer.microsoft.com/microsoft-edge/webview2/). Extrayez le [SDK WebView2 1.0.2903.40](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.2903.40) et définissez `NIMAGENT_WEBVIEW2` sur le dossier contenant `build/native/include/WebView2.h`. Le fichier NimScript sélectionne le sous-système graphique Windows. Le code C de cette cible gère la fenêtre, les dialogues et les événements COM.

Depuis la racine du dépôt, ces commandes installent le SDK local puis construisent l’application indépendante.

```sh
nimble install -y
cd packages/desktop
nimble build -d:release --opt:size
```

Le résultat est `nimagent_desktop` ou `nimagent_desktop.exe`. Vous pouvez aussi compiler directement depuis la racine avec `nim c -d:release --opt:size --path:src packages/desktop/src/nimagent_desktop.nim`. Sous Windows, placez les quatre fichiers suivants à côté du programme dans un répertoire de confiance.

- `build/native/x64/WebView2Loader.dll` du SDK WebView2
- `libssl-3-x64.dll` et `libcrypto-3-x64.dll` d’OpenSSL 3 x64
- `cacert.pem` issu de la [liste Mozilla pour curl](https://curl.se/docs/caextract.html), après vérification de son empreinte

Le paquet complet inclut les sept adaptateurs dans la console. L’ouverture d’une flotte sans bloc `relay` ne démarre aucun service d’inférence. Un agent configuré pour un fournisseur direct conserve ce choix.

## Construire un compagnon adapté à un agent

Depuis la racine, `nimble agent examples/remote/workshop.nim --desktop` construit l’agent et un compagnon graphique limité à ses capacités. Ajoutez `--separate` pour obtenir deux programmes si vous avez les deux canaux. L’option `--desktop` remplace ici le compagnon Web et terminal. Les modes Web et terminal restent disponibles dans le compagnon standard. Pour un atelier capable de déléguer, ajoutez `--define=switchable` et choisissez `examples/remote/fleet-relay.json`.

## Produire les archives

`package.py` emballe un exécutable déjà compilé. Il ne télécharge rien. Le dossier `build/desktop` reçoit les fichiers. Depuis la racine du dépôt, remplacez les chemins par ceux de votre installation.

```sh
python3 packages/desktop/package.py --nim-license /opt/nim/copying.txt packages/desktop/nimagent_desktop linux --deb
python3 packages/desktop/package.py --nim-license /opt/nim/copying.txt packages/desktop/nimagent_desktop.exe windows --webview /opt/WebView2 --openssl /opt/ucrt64 --ca /opt/cacert.pem --mpl /usr/share/common-licenses/MPL-2.0
```

Pour le ZIP Windows, `--openssl` désigne le préfixe UCRT64 de MSYS2 contenant les DLL dans `bin` et la licence dans `share/licenses/openssl/LICENSE`. Le paquet Debian requiert `dpkg-deb`. Les archives contiennent des exemples de flottes sans identifiants secrets. En vue d’une diffusion publique, signez les binaires et vérifiez les dépendances sur les postes cibles.

## Vérifications

`nim check --os:linux --cpu:amd64 --path:src packages/desktop/src/nimagent_desktop.nim` et la variante `--os:windows` vérifient les sources Nim. Ces commandes ne compilent pas le code C. Vérifiez aussi l’exécutable sur chaque système avec un profil personnel vierge.

1. Lancez sans argument, annulez le sélecteur et vérifiez la fermeture sans processus opérateur restant.
2. Relancez, ouvrez la flotte de l’atelier et entrez les deux jetons distincts dans les champs masqués.
3. Vérifiez la présence de l’atelier. Envoyez une consigne dans **Run** et vérifiez la réponse simulée et la télémétrie.
4. Enregistrez puis restaurez les réglages. Vérifiez l’indépendance des fichiers `desktop-`, `gui-` et `tui-`.
5. Fermez la fenêtre puis relancez-la sur les mêmes ports. La console ne doit jamais activer automatiquement un profil de relais.
