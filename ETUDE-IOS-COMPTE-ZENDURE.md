# iPhone sans collecteur — conception

Validée par Vincent le 25 décembre 2026.

## Pourquoi

L'app iPhone ne fonctionne aujourd'hui qu'avec le collecteur 24/7 installé sur un Raspberry Pi. Elle doit aussi servir aux personnes qui n'ont que leur batterie Zendure, sans matériel ni installation à ajouter. Le collecteur reste possible et ne change pas.

**Réussi si :** une personne sans Raspberry Pi installe l'app, se connecte à son compte Zendure et voit en moins de deux minutes sa production en direct et son historique, chez elle comme ailleurs.

**Raté si :** ses identifiants sont exposés, l'app officielle est déconnectée, ou l'app présente comme mesurée une valeur qu'elle n'a pas.

## Ce que l'essai a montré

Essai en lecture seule du 25 décembre 2026, sur un compte réel avec deux SolarFlow 2400 Pro et un Smart CT. Toutes les routes sont celles de l'app officielle (API privée, non documentée par Zendure).

| Route (`POST`) | Contenu |
| --- | --- |
| `auth/app/token` | Connexion : jeton et serveur de la région |
| `productModule/device/queryDeviceListByConsumerId` | Appareils du compte |
| `device/solarFlow/detail` | État en direct : puissances, niveau, réserve, plafond, limites, packs, heure de mise à jour |
| `tdengine/device/solarFlow/energy`, `type: 0` | Un jour : totaux (Wh) et 1 440 puissances par minute (W) |
| même route, `type: 1`, plage de dates | Un total par jour sur la plage |
| `tdengine/device/solarFlow/electric`, `type: 0` | Niveau de batterie minute par minute (%) |

Séries de `energy`, vérifiées par leur somme : `1`, `5`, `14` entrées solaires ; `2` décharge (`batteryInput`) ; `3` sortie vers la maison (`home`) ; `4` charge (`batteryOutput`) ; `9` charge depuis le réseau (`gridInputTotal`). Les autres étaient vides.

- **Justesse :** sur le 24 décembre, moyennée par 5 minutes, chaque puissance s'écarte du collecteur d'environ 1 %, et le niveau de batterie est identique.
- **Smart CT :** aucune donnée sur ces routes.
- **Fraîcheur de `detail` :** 46 lectures en 6 minutes, app officielle fermée : retard moyen de 3 s, 8 s au plus.
- **Jeton refusé :** HTTP 200 avec `code: 401` dans la réponse.
- **Total d'un seul jour :** `type: 1` avec deux dates égales rend les mêmes totaux que `type: 0`, en 2 Ko.
- **App officielle :** jamais déconnectée depuis que l'app Mac utilise ce compte.
- **Poids :** environ 0,7 Mo par appareil et par jour pour les minutes, 17 Ko pour un mois de totaux.

**Forme des réponses.** Enveloppe `{code, success, msg, data}`.

- `energy` : `data.solar`, `home`, `batteryInput`, `batteryOutput`, `gridInputTotal`… (Wh), et `data.data["1"…"18"]`, listes de `{dateTime: "2026-12-24 00:00", data: 150.0, source, sortNo, reason}`. Une série inutilisée a un seul élément sans date. Avec `type: 1`, `dateTime` est un jour et `data` des Wh.
- `electric` : même liste dans `data.energyVos`, niveau en %. Avec `type: 1`, le niveau moyen de chaque jour.
- `detail` : `solarInputPower`, `outputHomePower`, `packInputPower` (décharge), `outputPackPower` (charge), `gridInputPower`, `electricLevel`, `minSoc` et `socSet` (dixièmes de %), `inputLimit`, `outputLimit`, `packNum`, `packDataList`, `updateTime` (UTC).
- Un jour sans aucune donnée, ou un Smart CT, renvoie une réponse valide sans série. Un jour à venir vaut 0 dans les totaux par jour.

Les réponses réelles révèlent les habitudes du foyer : elles ne sont pas publiées. Les tests utilisent des réponses fabriquées de même forme.

Non vérifié : les autres modèles (800, 1600, Hub, Hyper), les régions hors Europe, la durée du jeton, la réponse à un mot de passe refusé, l'ancienneté des données par minute, les jours de changement d'heure.

## Approches étudiées

| Approche | Avantage | Inconvénient |
| --- | --- | --- |
| A. Batterie en direct sur le Wi-Fi | Privé, API officielle | Rien hors de la maison, presque pas d'historique |
| B. A et clé Zendure (temps réel) | Marche partout | Pas d'historique, une seule connexion par clé |
| **C. Compte Zendure (retenue par Vincent)** | Direct, courbes et historique, partout | API privée, mot de passe confié à l'app |

C devait compléter A et B. L'essai montre que **le compte suffit** : la clé Zendure est retirée, elle n'apporterait que quelques secondes de fraîcheur. La lecture directe sur le Wi-Fi reste utile pour le Smart CT et sans compte ; elle vient en deuxième étape.

## Ce que verra l'utilisateur

```
D'où viennent vos mesures ?
 ● Mon compte Zendure
 ○ Ma batterie, sur le Wi-Fi          (étape 2)
 ○ Un collecteur 24/7
 ○ Démonstration
```

L'écran apparaît au premier lancement et dans Réglages. Une seule source à la fois. Un utilisateur du collecteur garde sa configuration sans rien faire.

**Connexion au compte.** E-mail et mot de passe, avec ce texte : « Vos identifiants restent dans le trousseau de cet iPhone et ne servent qu'à lire vos données chez Zendure. Cette app n'est pas affiliée à Zendure. » Réglages propose « Se déconnecter », qui efface identifiants, jeton et données en cache.

| Écran | Avec le compte Zendure |
| --- | --- |
| Maintenant | Solaire, batterie, sortie vers la maison, charge secteur. Heure de la mesure affichée |
| Mesures, jour | Solaire, batterie, niveau, sortie vers la maison |
| Mesures, semaine, mois, année | Totaux des mêmes grandeurs |
| Appareils | SolarFlow du compte, état et réglages en lecture seule |
| Projections | Étape 3 ; avant, l'écran explique ce qui manque |
| Widget | Même contenu que Maintenant |

**Sans Smart CT, on ne sait pas ce que la maison consomme en tout.** Le libellé est alors « Fourni par la batterie et le solaire », jamais « Consommation ». Réseau et autosuffisance sont masqués, avec une phrase qui dit pourquoi, et jamais affichés à zéro ou à 100 %.

## Architecture

- **Une source de mesures commune.** Un protocole donne l'état actuel (`CollectorNow`), les courbes d'un jour (`DayCurves`) et les totaux d'une plage (`DayTotals`), plus ce que la source sait fournir (consommation totale, réseau, installation, santé). Le collecteur, le compte Zendure, la démonstration, puis le Wi-Fi l'implémentent. Les écrans ne connaissent plus l'adresse d'un serveur.
- **Le client du compte va dans `ZendureCore`**, à partir de `ZendureAppAPI` du Mac, et sert aux deux apps. Le Mac garde son comportement.
- **Conversion.** Les minutes deviennent les tranches de 5 minutes de `DayCurves`, appareils additionnés. Une minute n'est mesurée que si le niveau de batterie y est supérieur à 0 ; sinon elle est absente. Pour les totaux par jour, un jour dont le niveau moyen vaut 0 n'est pas mesuré ; les autres comptent comme entiers, Zendure ne disant pas combien de temps ils ont été mesurés. Un mois auquel il manque des jours reste atténué. Une batterie muette, ou en retard de plus de 10 minutes sur les autres, est laissée de côté et l'écran le dit. Les entrées solaires sont additionnées puis comparées au total `solar` : au-delà de 5 % d'écart, l'app affiche le total sans la courbe.
- **Modèles.** Toutes les batteries du compte sont acceptées (décision de Vincent). Un modèle non vérifié porte la mention « pas encore vérifié ». Chaque courbe est comparée au total de la même grandeur ; au-delà de 5 % d'écart, seule la valeur du total est affichée.
- **Libellés de la batterie.** `batteryOutput` est la charge, `batteryInput` la décharge (inversés aujourd'hui sur le Mac, #152).
- **Rythme, app ouverte seulement.** État toutes les 15 s, daté par `updateTime` et non par l'heure de la demande. Le seuil actuel de 60 s pour une mesure ancienne convient. Courbes du jour à l'ouverture puis toutes les 5 minutes. Un jour passé est lu une fois après sa fin et gardé ; un jour lu avant sa fin est relu (#153). Totaux par plage, jamais jour par jour. En cas d'erreur répétée, l'intervalle double jusqu'à 5 minutes.
- **Identifiants.** Trousseau partagé avec le widget, lisible après le premier déverrouillage, sur cet appareil seulement, sans synchronisation. HTTPS uniquement ; le jeton n'est envoyé qu'à un serveur `zendure.tech`. Jamais dans un journal, une erreur ou les réglages.
- **Jeton refusé.** Une seule nouvelle connexion, puis arrêt avec « Reconnectez-vous ». Un mot de passe refusé n'est jamais réessayé seul, pour ne pas bloquer le compte.
- **Région.** Europe seulement à l'étape 1, et l'écran de connexion le dit. Les autres serveurs attendent un testeur.
- **Mac.** Le client partagé corrige aussi le Mac : libellés (#152), jours relus après leur fin (#153), et réponse de connexion masquée dans le journal de débogage, qui affiche aujourd'hui le jeton. C'est une PR séparée, livrée en premier.
- **Zendure change son API.** L'app dit « Zendure ne répond plus comme prévu », garde les données en cache avec leur date, et propose les autres sources.

## Étapes

0. **Préparer :** client partagé et corrections du Mac.
1. **Compte Zendure :** source commune, connexion, Maintenant, Mesures, Appareils, widget. Livrable seule sur TestFlight.
2. **Batterie sur le Wi-Fi :** détection du SolarFlow et du Smart CT, sans compte. Avec un compte, le Smart CT complète Maintenant à la maison. Mesures ne montre que ce que l'app a vu, signalé comme incomplet.
3. **Projections :** saisie de la position et des panneaux sur l'iPhone ; consommation type tirée de la sortie vers la maison, et présentée comme telle.

## Hors périmètre

- Piloter la batterie, recevoir des alertes, mesurer en arrière-plan.
- La clé Zendure et le temps réel MQTT.
- Mélanger le collecteur et le compte dans un même graphique.
- La publication sur l'App Store (#139) : décision séparée. Une app qui demande le mot de passe d'un autre service peut être refusée, et le nom devra sans doute changer. L'étape 1 se teste sur TestFlight ; des testeurs externes demandent déjà une validation d'Apple.

## Terminé quand (étape 1)

- Les réponses types, anonymisées, sont couvertes par des tests : conversion, jour partiel, appareil vide, jeton refusé, mot de passe refusé, réponse inattendue.
- Sur un compte réel, les totaux d'un jour passé s'écartent du collecteur de moins de 2 %.
- Un utilisateur du collecteur ne voit aucun changement ; les tests existants passent.
- Aucun identifiant n'apparaît dans les journaux ni dans les fichiers de l'app.
- Vérifié sur un iPhone réel, à la maison et en 4G, avec l'app officielle toujours connectée.

## Laissé au développeur

Noms et découpage des types, forme du cache, présentation exacte des écrans dans le style actuel, textes d'erreur secondaires.
