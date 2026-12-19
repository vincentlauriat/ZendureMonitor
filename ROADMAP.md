# Roadmap — Zendure Monitor

Proposition du 19 décembre 2026 à partir de la version 3.2.0.

Faire évoluer Zendure Monitor vers un assistant énergétique personnel tout en conservant une application macOS native, des calculs locaux et transparents et un accès au cloud facultatif.

## Priorités

Les versions et les durées sont indicatives. Les estimations correspondent au travail d’une personne. Le chantier Apple peut avancer indépendamment des autres versions.

| Version | Thème | Valeur utilisateur / 5 | Complexité | Priorité | Durée estimée |
| --- | --- | --- | --- | --- | --- |
| 3.3 | Fiabilité | 5 | Faible | P0 | 1 à 2 semaines |
| 3.4 | Consommation et économies | 5 | Moyenne | P1 | 2 à 3 semaines |
| 3.5 | Prévisions | 5 | Élevée | P1 | 2 à 4 semaines |
| 3.6 | Santé des batteries | 4 | Moyenne | P1 | 2 à 3 semaines |
| 3.7 | SunRoad | 4 | Élevée | P2 | 2 à 4 semaines |
| 4.0 | Energy Assistant | 5 | Très élevée | P2 | 4 à 8 semaines |
| 4.5 | Écosystème Apple | 5 | Très élevée | P2 | À estimer |

Après la consolidation, trois questions guident les évolutions les plus distinctives du projet.

- Combien l’installation me fait-elle économiser et quand sera-t-elle amortie ?
- Quelle capacité mes batteries conservent-elles au fil du temps ?
- Que gagnerais-je en ajoutant un panneau ou une batterie ?

## v3.3 — Fiabilité et consolidation

Rendre chaque chiffre affiché vérifiable, même lorsqu’un appareil ne répond plus.

- [ ] Synchroniser les mesures Smart CT et SolarFlow.
- [ ] Signaler les données manquantes ou partielles dans l’historique.
- [ ] Détecter les mesures incohérentes et les valeurs aberrantes.
- [ ] Découper `Monitor.swift` en services spécialisés.
- [ ] Corriger les avertissements de compilation Swift.
- [ ] Ajouter des tests de non-régression sur les calculs énergétiques.
- [ ] Mesurer et optimiser l’utilisation du processeur et de la mémoire.
- [ ] Actualiser la documentation.

## v3.4 — Comprendre sa consommation

Mesurer les économies réalisées et suivre l’amortissement de l’installation.

- [ ] Comparer aujourd’hui à hier et à la semaine précédente.
- [ ] Comparer les mois et les années.
- [ ] Visualiser la production solaire sur un calendrier avec une échelle de couleurs.
- [ ] Calculer les économies selon les tarifs heures pleines et heures creuses.
- [ ] Prendre en charge les tarifs Tempo.
- [ ] Suivre la rentabilité de l’installation.
- [ ] Estimer la date d’amortissement.
- [ ] Exporter un bilan énergétique mensuel en PDF.

## v3.5 — Prévisions intelligentes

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

## v3.6 — Santé des batteries

Suivre le vieillissement et les performances de chaque batterie. Distinguer les estimations de l’application des mesures fournies par le système de gestion de la batterie (BMS).

- [ ] Estimer la capacité utile réelle.
- [ ] Suivre les cycles équivalents complets.
- [ ] Conserver l’historique des températures par batterie.
- [ ] Détecter les déséquilibres entre packs.
- [ ] Estimer le rendement de charge et de décharge.
- [ ] Détecter les pertes de capacité.
- [ ] Créer un tableau de bord de santé par batterie.
- [ ] Alerter en cas d’évolution anormale.

## v3.7 — SunRoad avancé

Utiliser la scène 3D, l’historique et le moteur de prévision pour évaluer le dimensionnement de l’installation.

- [ ] Simuler la production sur une année entière.
- [ ] Cartographier les zones d’ombre selon les saisons.
- [ ] Tester différentes orientations de panneaux.
- [ ] Simuler l’ajout de panneaux.
- [ ] Simuler une augmentation de la capacité de stockage.
- [ ] Comparer plusieurs configurations.
- [ ] Estimer les gains en kWh et en euros.

## v4.0 — Energy Assistant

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

## v4.5 — Écosystème Apple

Adapter les cibles de `ZendureCore` pour partager la logique métier entre plateformes.

- [ ] Développer une application compagnon pour iPhone.
- [ ] Créer des widgets iOS.
- [ ] Développer une application Apple Watch.
- [ ] Diffuser les notifications sur les appareils Apple.
- [ ] Proposer une synchronisation facultative via iCloud.
- [ ] Permettre la consultation à distance via le collecteur Raspberry Pi.
- [ ] Étendre les raccourcis Siri.
