# Roadmap — Zendure Monitor

Mise à jour du 25 décembre 2026, après la publication de la version 3.6.0. Le suivi au quotidien se fait dans les [issues](https://github.com/vincentlauriat/ZendureMonitor/issues).

Faire évoluer Zendure Monitor vers un assistant énergétique personnel tout en conservant une application macOS native, complétée par une version iPhone, des calculs locaux et transparents et un accès au cloud facultatif.

## Priorités

Les versions et les durées sont indicatives. Les estimations correspondent au travail d’une personne. La version iPhone suit sa propre numérotation. Elle dépend de la 3.4, qui prépare le code et le collecteur.

| Version | Thème | Valeur utilisateur / 5 | Complexité | Priorité | Durée estimée |
| --- | --- | --- | --- | --- | --- |
| 3.4 | Fiabilité | 5 | Moyenne | P0 | 1 à 2 semaines |
| 3.5 | Consommation et économies | 5 | Moyenne | P1 | 2 à 3 semaines |
| iOS 1.0 | iPhone et iPhone Duo | 5 | Élevée | P1 | À estimer après le prototype |
| 3.6 | Prévisions | 5 | Élevée | P1 | 2 à 4 semaines |
| 3.7 | Santé des batteries | 4 | Moyenne | P1 | 2 à 3 semaines |
| 3.8 | SunRoad | 4 | Élevée | P2 | 2 à 4 semaines |
| 4.0 | Energy Assistant | 5 | Très élevée | P2 | 4 à 8 semaines |
| iOS 2.0 | Alertes, Soleil, Apple Watch | 4 | Très élevée | P2 | À estimer |

Après la consolidation, trois questions guident les évolutions les plus distinctives du projet.

- Combien l’installation me fait-elle économiser et quand sera-t-elle amortie ?
- Quelle capacité mes batteries conservent-elles au fil du temps ?
- Que gagnerais-je en ajoutant un panneau ou une batterie ?

## v3.3 — Autosuffisance et journée complète (publiée le 20 décembre 2026)

La 3.3 a finalement porté sur l’autosuffisance. Le chantier de fiabilité prévu sous ce numéro passe en 3.4.

- [x] Afficher le taux d’autosuffisance dans Maintenant et dans Mesures, par jour et par période.
- [x] Compléter la courbe du jour avec les relevés du collecteur.
- [x] Ne pas afficher de taux quand le Smart CT n’a pas assez répondu.
- [x] Alléger les réglages de connexion.
- [x] Mettre à jour la documentation (guide, README, page du projet).

## v3.4 — Fiabilité et consolidation

Rendre chaque chiffre affiché vérifiable, même lorsqu’un appareil ne répond plus. Préparer le code pour l’iPhone.

Données

- [ ] Synchroniser les mesures Smart CT et SolarFlow. *Commencé : l’autosuffisance n’utilise que des mesures de la même source.* ([#119](https://github.com/vincentlauriat/ZendureMonitor/issues/119))
- [x] Signaler les données manquantes ou partielles dans l’historique : barres atténuées et temps mesuré, sur Mac et iPhone ([#120](https://github.com/vincentlauriat/ZendureMonitor/issues/120))
- [ ] Détecter les mesures incohérentes et les valeurs aberrantes. ([#121](https://github.com/vincentlauriat/ZendureMonitor/issues/121))
- [x] Comprendre pourquoi le Smart CT peut cesser de répondre plusieurs jours : il ne sert qu’un client à la fois, le collecteur le lit désormais par Home Assistant ([#111](https://github.com/vincentlauriat/ZendureMonitor/pull/111)).
- [x] Déduire l’énergie injectée de la consommation calculée par le collecteur, comme sur le Mac ([#91](https://github.com/vincentlauriat/ZendureMonitor/pull/91)).
- [x] Recentrer les jours sous le graphique mensuel ([#109](https://github.com/vincentlauriat/ZendureMonitor/pull/109)).

Code

- [ ] Découper `Monitor.swift` en services spécialisés, sans dépendance à macOS pour le relevé et les calculs. *Commencé : réparti en fichiers par domaine (`Sources/Monitoring/`), AppKit isolé au réveil ; ce n’est pas encore des services indépendants.* ([#122](https://github.com/vincentlauriat/ZendureMonitor/issues/122))
- [ ] Compiler et tester `ZendureCore` pour iOS. *Compilé en CI ([#92](https://github.com/vincentlauriat/ZendureMonitor/pull/92)) ; les tests tournent encore sur Mac seulement.* ([#123](https://github.com/vincentlauriat/ZendureMonitor/issues/123))
- [x] Ajouter au collecteur la mesure instantanée et un jeton d’accès facultatif ([#91](https://github.com/vincentlauriat/ZendureMonitor/pull/91)).
- [ ] Corriger les avertissements de compilation Swift. ([#124](https://github.com/vincentlauriat/ZendureMonitor/issues/124))
- [ ] Étendre les tests de non-régression sur les calculs énergétiques. *Commencé : autosuffisance et fusion des courbes couvertes en 3.3.* ([#125](https://github.com/vincentlauriat/ZendureMonitor/issues/125))
- [ ] Mesurer et optimiser l’utilisation du processeur et de la mémoire. ([#126](https://github.com/vincentlauriat/ZendureMonitor/issues/126))
- [ ] Actualiser la documentation à chaque version.

Accès au cloud

- [x] Badge « Cloud : lecture seule » et raccourci vers les limites ([#76](https://github.com/vincentlauriat/ZendureMonitor/pull/76)).

## v3.5 — Comprendre sa consommation

Mesurer les économies réalisées et suivre l’amortissement de l’installation.

- [ ] Comparer aujourd’hui à hier et à la semaine précédente. ([#129](https://github.com/vincentlauriat/ZendureMonitor/issues/129))
- [ ] Comparer les mois et les années. ([#130](https://github.com/vincentlauriat/ZendureMonitor/issues/130))
- [ ] Visualiser la production solaire sur un calendrier avec une échelle de couleurs. ([#131](https://github.com/vincentlauriat/ZendureMonitor/issues/131))
- [ ] Calculer les économies selon les tarifs heures pleines et heures creuses. *Commencé : tarif et coût dans Projections ([#79](https://github.com/vincentlauriat/ZendureMonitor/pull/79)).* ([#132](https://github.com/vincentlauriat/ZendureMonitor/issues/132))
- [ ] Prendre en charge les tarifs Tempo. ([#133](https://github.com/vincentlauriat/ZendureMonitor/issues/133))
- [ ] Suivre la rentabilité de l’installation. ([#134](https://github.com/vincentlauriat/ZendureMonitor/issues/134))
- [ ] Estimer la date d’amortissement. ([#134](https://github.com/vincentlauriat/ZendureMonitor/issues/134))
- [ ] Exporter un bilan énergétique mensuel en PDF. ([#135](https://github.com/vincentlauriat/ZendureMonitor/issues/135))

## v3.6 — Prévisions intelligentes

La 3.6.0, publiée le 25 décembre 2026, a finalement porté sur les données incomplètes et les changements d’heure. Ce thème garde son contenu et sortira dans une version suivante.

Suivi : [#141](https://github.com/vincentlauriat/ZendureMonitor/issues/141).

Anticiper les besoins du foyer et aider à choisir quand utiliser les appareils énergivores.

- [ ] Apprendre les habitudes de consommation.
- [ ] Distinguer les jours de semaine, les week-ends et les jours fériés.
- [ ] Étendre les prévisions à 72 heures et à 7 jours.
- [ ] Afficher un intervalle de confiance.
- [ ] Comparer les prévisions à la production réelle.
- [ ] Corriger automatiquement les biais de prévision.
- [ ] Estimer l’heure de charge complète.
- [ ] Estimer l’heure d’épuisement de la batterie.
- [ ] Identifier les meilleurs créneaux de consommation.

Exemple de recommandation avec des données fictives

> Demain, la production estimée est de 8,4 kWh. La batterie devrait être pleine vers 13 h 40.
> Lancez le lave-vaisselle entre 12 h et 15 h pour maximiser votre autoconsommation.

## v3.7 — Santé des batteries

Suivi : [#142](https://github.com/vincentlauriat/ZendureMonitor/issues/142).

Suivre le vieillissement et les performances de chaque batterie. Distinguer les estimations de l’application des mesures fournies par le système de gestion de la batterie (BMS).

- [ ] Estimer la capacité utile réelle.
- [ ] Suivre les cycles équivalents complets.
- [ ] Conserver l’historique des températures par batterie.
- [ ] Détecter les déséquilibres entre packs.
- [ ] Estimer le rendement de charge et de décharge.
- [ ] Détecter les pertes de capacité.
- [ ] Créer un tableau de bord de santé par batterie.
- [ ] Alerter en cas d’évolution anormale.

## v3.8 — SunRoad avancé

Suivi : [#143](https://github.com/vincentlauriat/ZendureMonitor/issues/143).

Utiliser la scène 3D, l’historique et le moteur de prévision pour évaluer le dimensionnement de l’installation.

- [ ] Simuler la production sur une année entière.
- [ ] Cartographier les zones d’ombre selon les saisons.
- [ ] Tester différentes orientations de panneaux.
- [ ] Simuler l’ajout de panneaux.
- [ ] Simuler une augmentation de la capacité de stockage.
- [ ] Comparer plusieurs configurations.
- [ ] Estimer les gains en kWh et en euros.

## v4.0 — Energy Assistant

Suivi : [#144](https://github.com/vincentlauriat/ZendureMonitor/issues/144).

Aider à optimiser l’installation au quotidien en laissant à l’utilisateur le choix des actions autorisées.

| Mode | Comportement |
| --- | --- |
| Observation | Analyse et surveillance uniquement |
| Assistant | Recommandations avec validation manuelle |
| Automatique | Actions explicitement autorisées et encadrées |

- [ ] Créer un écran de recommandations personnalisées.
- [ ] Détecter automatiquement les anomalies.
- [ ] Recommander des périodes de charge et de décharge.
- [ ] Optimiser ces périodes selon la météo et les tarifs électriques.
- [ ] Suggérer des réglages des limites de batterie.
- [ ] Simuler les conséquences avant application.
- [ ] Proposer des automatisations facultatives avec des limites de sécurité.
- [ ] Journaliser les décisions et permettre la restauration des réglages.
- [ ] Approfondir l’intégration avec Home Assistant.

## iOS 1.0 — iPhone et iPhone Duo

Consulter l’installation depuis l’iPhone, à la maison comme à l’extérieur, sans pouvoir la modifier. L’[étude de faisabilité](ETUDE-IOS.md) détaille les choix, les limites d’iOS et les étapes.

- [x] Prototype : « Maintenant » sur iPhone Duo fermé et ouvert, alimenté par le collecteur. **Point d’arrêt : continuer seulement s’il est fiable et utile.** *Validé sur un vrai iPhone Duo le 21 décembre 2026 ([#93](https://github.com/vincentlauriat/ZendureMonitor/pull/93)).*
- [x] Quatre sections : Maintenant, Mesures, Projections, Appareils. *Projections : le Mac publie l'installation sur le collecteur (`/settings`), l'iPhone fait le même calcul (ZendureCore) ; sans prévision météo, simulation par ciel clair annoncée, sur les deux apps.*
- [x] Retrouver dans Mesures tous les graphiques du Mac : jour avec prévision, semaine, mois et année.
- [ ] Fonctionner sans collecteur, avec un compte Zendure : codé, à essayer sur un iPhone réel. ([#155](https://github.com/vincentlauriat/ZendureMonitor/issues/155))
- [ ] Mise en page compacte (iPhone, Duo fermé) et large (Duo ouvert), sans élément interactif sur le pli. ([#136](https://github.com/vincentlauriat/ZendureMonitor/issues/136))
- [x] Scène animée dans Maintenant et Projections, pilotée par la courbe : ciel vivant ou flux animés.
- [x] Affichage permanent avec l’iPhone Duo posé en tente (fermé, en paysage).
- [ ] Widgets avec l’heure de la mesure. ([#137](https://github.com/vincentlauriat/ZendureMonitor/issues/137))
- [ ] Mode démo et accessibilité. ([#138](https://github.com/vincentlauriat/ZendureMonitor/issues/138))
- [ ] Diffusion par TestFlight, puis décision sur l’App Store. ([#139](https://github.com/vincentlauriat/ZendureMonitor/issues/139))

## iOS 2.0 — Écosystème Apple

Suivi : [#145](https://github.com/vincentlauriat/ZendureMonitor/issues/145).

- [ ] Envoyer les alertes depuis le collecteur par notifications poussées.
- [ ] Suivre une charge ou un appareil avec une activité en direct.
- [ ] Adapter la section Soleil.
- [ ] Régler les limites de la batterie, avec confirmation.
- [ ] Développer une application Apple Watch.
- [ ] Proposer une synchronisation facultative des réglages via iCloud.
- [ ] Étendre les raccourcis Siri.
