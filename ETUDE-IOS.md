# Étude — Zendure Monitor sur iPhone et iPhone Duo

20 décembre 2026, à partir de la version 3.3.0. Étude seulement : aucune application iOS n’est développée à ce stade.

## Conclusion

**Le portage est faisable, et l’iPhone Duo est le bon appareil pour le concevoir.** Fermé, il répond à « où en est ma batterie ? ». Ouvert, il a la place d’afficher le Sankey et les courbes côte à côte, comme sur le Mac. Posé en tente, il peut servir d’afficheur permanent.

Le code n’est pas le principal obstacle : les calculs se compilent déjà pour iOS sans modification. Les deux vrais sujets sont ailleurs.

1. **Les données.** Un iPhone ne peut pas relever l’installation en continu : iOS suspend l’application peu après qu’elle a quitté l’écran. L’historique doit venir du collecteur, qui ne fournit pas encore la mesure instantanée.
2. **L’interface.** Les écrans ont été dessinés pour une fenêtre d’au moins 780 × 520 points. L’iPhone Duo fermé en offre 382 × 644.

**Recommandation** : une première version en lecture seule, alimentée par le collecteur, installée par TestFlight. L’App Store se décide ensuite, car il impose un autre périmètre (voir « Décisions à prendre »).

## Ce qui a été vérifié

| Sujet | Résultat | Méthode |
| --- | --- | --- |
| `ZendureCore` (2 800 lignes) | Se compile pour iOS 26 sans modification | Compilation avec le SDK iOS 27.1 |
| Application (67 fichiers, 16 200 lignes) | 22 fichiers à adapter ou à écarter, 45 sans dépendance à macOS | Vérification des types, types AppKit remplacés par leurs équivalents |
| iPhone Duo fermé | Fenêtre de 466 × 678 pt, zone utile de 382 × 644 pt | Application de test dans le simulateur |
| API du pli | `ReservedRegion`, `ArrangementView` et `onHingeChange` présents, iOS 27.1 minimum | Lecture du SDK |
| Règles Apple et API Zendure | Voir les sources | Lecture des pages officielles |

Limites : une vérification des types ne prouve pas que l’application fonctionne. Un fichier « sans dépendance à macOS » peut contenir un écran trop large pour un iPhone. Le widget et les tests n’ont pas été essayés. L’écran intérieur et les positions pliées n’ont pas été mesurés.

## L’iPhone Duo

| | Fermé | Ouvert |
| --- | --- | --- |
| Écran | 5,4 pouces, 1398 × 2034 px | 7,6 pouces, 1878 × 2670 px |
| Surface en points | 466 × 678 | 669 × 951 (déduite de l’image du simulateur) |
| Classe de taille | Largeur compacte | Largeur et hauteur régulières |
| Navigation | Contrôles sur le bord droit | Barre latérale possible |

Ce qu’Apple demande :

- **Pas une mise en page par position.** Deux suffisent, compacte et régulière, et l’application doit supporter n’importe quelle taille. Deux applications côte à côte partagent l’écran en deux moitiés.
- **Marges asymétriques.** Écran fermé, 84 points sont réservés à droite et aucun à gauche. Centrer un graphique sur l’écran entier le ferait passer sous les contrôles.
- **Aucune fonction réservée à une position.** Ouvrir le téléphone montre davantage, sans changer l’organisation.
- **Rien d’interactif sur le pli.** Les composants standard s’en écartent seuls. Les graphiques et le Sankey, dessinés à la main, doivent lire `ReservedRegion`.
- **Compiler avec le SDK iOS 27.1.** Sinon, l’application n’occupe pas tout l’écran.

### Disposition proposée

Les valeurs sont fictives.

**Fermé** : une réponse par écran, utilisable d’une main.

```text
┌────────────────────────────┬───────────────┐
│ Batterie 72 %              │ 9:41          │
│ Réserve vers 4 h 10        │               │
│ Soleil 1 240 W             │               │
│ Maison 480 W · Réseau 0 W  │               │
│ Autosuffisance 91 %        │ ● Maintenant  │
│                            │ ○ Mesures     │
│ [ courbe du jour ]         │ ○ Projections │
│                            │ ○ Appareils   │
└────────────────────────────┴───────────────┘
```

**Ouvert, en largeur** : ce que le Mac montre déjà.

```text
┌────────────────┬───────────────────────────┬──────────────────────┐
│ ● Maintenant   │ Flux en direct (Sankey)   │ Courbe du jour       │
│ ○ Mesures      │ Soleil → maison           │ Solaire, maison,     │
│ ○ Projections  │ Soleil → batterie         │ batterie, réseau     │
│ ○ Appareils    │ Autosuffisance 91 %       │ Suite prévue         │
└────────────────┴───────────────────────────┴──────────────────────┘
```

**En tente** (fermé, posé sur la tranche) : l’équivalent du mode mur. Le pourcentage de batterie et les watts en très grand, sans réglage à toucher. L’écran reste allumé seulement si l’utilisateur le demande. Seule position qui mérite un écran dédié.

| Section | Fermé | Ouvert | À demi plié | Version |
| --- | --- | --- | --- | --- |
| Maintenant | Batterie, puissances, autosuffisance, courbe du jour | Sankey et courbe côte à côte | Un bloc de chaque côté du pli | 1 |
| Mesures (avec Historique) | Les cartes du Mac l’une sous l’autre, choix de la période | Les mêmes cartes sur deux colonnes, de part et d’autre du pli | Courbe en haut, sélection en bas | 1 |
| Projections | Verdict et niveau prévu | Courbe et scénarios visibles ensemble | Courbe en haut, réglages en bas | 1 |
| Appareils et réglages | Liste puis détail | Liste et détail | Comportement standard | 1 |
| Soleil (3D) | Course du soleil simplifiée | Scène 3D et inspecteur | À étudier | 2 |

Six sections ne tiennent pas bien dans une barre verticale que se partagent aussi l’heure, la caméra et les boutons de l’écran. Quatre suffisent : Historique rejoint Mesures, et Soleil attend la version 2.

## D’où viennent les données

| Accès | À la maison | À l’extérieur | Verdict |
| --- | --- | --- | --- |
| **Collecteur** | Oui | Oui, avec Tailscale actif sur l’iPhone | **Source principale** |
| SolarFlow en HTTP local | Oui, si l’API locale est activée | Non, sauf relais | Secours |
| Cloud Zendure | Oui | Oui | Écarté de la version 1 |

Le collecteur a trois avantages : il relève jour et nuit, il donne les mêmes chiffres que le Mac et il évite d’ajouter un client de plus à interroger la batterie. Le cloud est écarté car, selon l’intégration ioBroker, une application tierce connectée au même compte déconnecte l’application officielle.

**À ajouter au collecteur**

- Une route `/now` avec la dernière mesure et son heure. Aujourd’hui, il ne donne que des tranches de 5 minutes et des totaux.
- La correction de la consommation lors d’une injection vers le réseau : il ne retire pas l’énergie injectée, contrairement au Mac.
- Un jeton d’accès facultatif. Il n’a aucune authentification et ne doit jamais être exposé directement sur Internet.

## Ce qu’iOS empêche

- **Pas de relevé continu.** Le système choisit quand réveiller l’application et lui laisse au plus 30 secondes. Le temps réel n’existe qu’à l’écran.
- **Widgets espacés.** Environ 40 à 70 mises à jour par jour, soit une toutes les 15 à 60 minutes. Le widget doit afficher l’heure de sa mesure.
- **Activités en direct sans réseau.** Elles durent 8 heures au plus et ne peuvent pas interroger le collecteur. Les tenir à jour en arrière-plan demande des notifications poussées par un serveur.
- **Alertes fiables.** Même contrainte : le collecteur devrait envoyer les notifications par le service d’Apple. C’est un composant de plus, avec sa propre clé. Version 2.
- **Autorisation réseau local.** Demandée au premier accès. Elle ne se teste pas dans le simulateur.

## Le code

| Groupe | Contenu | Travail |
| --- | --- | --- |
| Repris tel quel | `ZendureCore` : bilans, prévisions, autosuffisance, formats | Déclarer iOS dans le paquet |
| À adapter | `Monitor`, palettes de couleurs, graphiques, écrans Maintenant, Mesures, Projections et Appareils | Séparer le moteur de macOS, revoir les largeurs, remplacer le survol par le toucher |
| Propre au Mac | Barre de menus, Sparkle, lancement à l’ouverture de session, gestion des fenêtres, export CSV | Rester dans la cible macOS ; partage iOS pour l’export |
| Lourd | Scène 3D du Soleil (près de 1 000 lignes) | Version 2 |

Points d’attention :

- **`Monitor.swift` (1 400 lignes)** mêle relevé, cloud, collecteur, alertes et widget. Le découper est le préalable. C’est déjà prévu pour la version Mac, qui en profite donc aussi.
- **Identifiant du groupe partagé** avec le widget : la forme actuelle est propre à macOS, iOS exige le préfixe `group.`.
- **SceneKit** n’est pas marqué obsolète dans le SDK 27.1. Son avenir face à RealityKit reste à vérifier avant d’investir dans la scène 3D.
- **Version minimale** : iOS 26, avec les fonctions du pli activées à partir d’iOS 27.1. Les iPhone classiques utilisent la mise en page compacte.

Une nouvelle cible dans ce dépôt est préférable à un dépôt séparé : les calculs et leurs tests restent communs.

## Étapes proposées

| Étape | Contenu | Terminée quand |
| --- | --- | --- |
| 0. Préparer | Découper `Monitor.swift`, ajouter iOS à `ZendureCore`, route `/now` et correction du collecteur | Le Mac fonctionne comme avant, tests verts sur les deux plateformes |
| 1. Prouver | « Maintenant » seul, fermé et ouvert, avec le collecteur | Les chiffres sont ceux du Mac, sur un iPhone Duo réel, à la maison et à l’extérieur |
| 2. Version 1 | Mesures, Projections, Appareils, mode tente, widget, mode démo, accessibilité | Utilisée au quotidien par TestFlight |
| 3. Décider | App Store ou usage personnel | Décision prise après usage réel |
| 4. Version 2 | Alertes poussées, activité en direct, Soleil, réglage des limites, Apple Watch | À cadrer |

**S’arrêter après l’étape 1** si la consultation à distance n’est pas fiable ou si l’application n’apporte rien de plus que l’application officielle et un widget.

Le réglage des limites de la batterie est volontairement repoussé : la version 1 ne peut rien modifier sur l’installation.

## Risques

| Risque | Réponse |
| --- | --- |
| Tailscale inactif : aucune donnée à l’extérieur | Afficher la dernière mesure avec son heure, expliquer la cause |
| API locale désactivée par défaut (norme EN 18031) | Le collecteur en dépend aussi : expliquer son activation dans l’accueil |
| Refus de l’App Store : marque « Zendure » dans le nom, matériel absent chez le relecteur | Nom sans la marque, mode démo complet |
| Deux interfaces à maintenir | Calculs communs, écrans limités à quatre |
| Simulateur insuffisant pour le pli | Valider chaque étape sur l’appareil |

La recherche n’a trouvé aucune application iPhone tierce dédiée au SolarFlow, seulement l’application officielle. Elle n’était pas exhaustive.

## Avancement

- Étape 0 : collecteur (`/now`, jeton, consommation corrigée, #91) et `ZendureCore` pour iOS (#92) livrés le 21 décembre 2026 ; `Monitor.swift` réparti par domaine dans `Sources/Monitoring/` le 23 décembre 2026.
- Étape 1 : prototype « Maintenant » développé (dossier `Phone/`), vérifié au simulateur fermé, mi-ouvert et ouvert, et avec le vrai collecteur par Tailscale. Le pli est publié par le système en position mi-ouverte, pas toujours à plat : l’app garde le dernier pli connu. Validé par Vincent sur son iPhone Duo le 21 décembre 2026.
- Étape 2 : sections Mesures (jour, semaine, mois) et Appareils (SolarFlow, Smart CT, santé du collecteur), onglets avec barre latérale adaptative, mode tente (afficheur permanent), cible de tests iPhone. Projections attend une décision : d’où viennent panneaux, position, capacité et limites (le Mac les détient).

## Décisions prises (20 décembre 2026)

1. **Pour qui ?** Usage personnel par TestFlight d’abord. Le produit public reste possible après l’étape 3 ; il exigera de fonctionner sans collecteur, un mode démo complet et un autre nom.
2. **La version 1 reste en lecture seule.**
3. **Quand ?** Après la version Mac 3.4, qui contient l’étape 0.

## Sources

- Apple, [Prepare your app for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111461/), [Design for iPhone Duo](https://developer.apple.com/videos/play/tech-talks/111466/), [Strike a pose with adaptive layouts](https://developer.apple.com/videos/play/tech-talks/111463/), [Leverage multiple displays and scenes](https://developer.apple.com/videos/play/tech-talks/111464/)
- Apple, [fiche technique de l’iPhone Duo](https://support.apple.com/en-us/148588)
- Apple, [mise à jour des widgets](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date), [activités en direct](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities), [tâches en arrière-plan](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app), [réseau local](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy), [règles de l’App Store](https://developer.apple.com/app-store/review/guidelines/)
- Zendure, [zenSDK](https://github.com/Zendure/zenSDK)
- ioBroker, [intégration SolarFlow](https://github.com/nograx/ioBroker.zendure-solarflow) (déconnexion du compte, extrait de recherche non revérifié)
