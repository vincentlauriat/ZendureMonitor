# La section Soleil (3D)

> **Nouveau en 3.2 :** la section est refaite autour de la **journée rejouable**. Capture réalisée avec des données de démonstration et un quartier fictif.

![La section Soleil : le quartier OpenStreetMap en 3D, la maison et la course du soleil](../images/sunroad.png)

La section **Soleil** (⌘5) met **ta maison, ton quartier et le soleil dans une scène 3D**, inspirée de l'extension Home Assistant [Helios](https://github.com/ReikanYsora/helios). Le soleil y est une véritable source de lumière : les ombres portées sont réelles. La position et les champs de panneaux se configurent dans *Réglages → Installation*.

## Rejouer la journée

La **frise** du bas montre quatre jours de production (jaune) et de consommation (bleu), de 48 h en arrière à 48 h en avant. Les nuits sont assombries, le trait pointillé marque maintenant.

- **Avant maintenant**, la scène rejoue tes **mesures** : billes, watts, batterie, nuages. Une période sans relevé est annoncée « pas de mesure », jamais comblée.
- **Après maintenant**, elle joue la **projection** (courbes en pointillé, mention « prévu »).
- **Glisse** sur la frise, ou utilise les flèches ← et → pour avancer par quart d'heure. Le bouton ▶ rejoue la journée. **Maintenant** (⌥⌘0) revient au direct.

La puce en haut à gauche résume l'instant affiché. Un clic sur une heure dans *Mesures* ou *Projections* ouvre Soleil à ce moment ; l'inspecteur propose le chemin inverse.

## La scène

- **Le quartier** : bâtiments (rayon 120 m) et routes (170 m) d'OpenStreetMap, gardés en cache. Ta maison est détectée automatiquement et porte la couleur « Maison » de l'app.
- **Le soleil** : sa course du jour, avec un repère par heure. La vue regarde vers le sud, donc le soleil va de gauche à droite, comme sur la frise.
- **Les flux** : des billes suivent les watts de l'instant affiché (panneaux → maison, réseau → maison, maison ↔ batterie).
- **Le ciel** suit l'heure, les nuages et l'apparence claire ou sombre du Mac.

## L'ombre du quartier

Dans l'inspecteur, **Placer les panneaux…** puis clique l'endroit où ils sont posés, sur un toit ou au sol. L'app calcule alors quand les bâtiments voisins leur font de l'ombre, l'énergie perdue par ciel clair, et **en tient compte dans toutes les prévisions** (Maintenant, Mesures, Projections).

Limites : sans hauteur dans OpenStreetMap, un bâtiment compte pour 6 m ; les arbres et le relief ne sont pas pris en compte.

## Le calage sur tes mesures

L'app compare ta production réelle par ciel dégagé au modèle, sur les derniers jours, et applique le rapport à toutes les prévisions. Il s'affiche dans la carte *Panneaux* (« Calage sur vos mesures »). Sans assez de ciel dégagé, le dernier calage connu est conservé ; il est oublié si tu changes la puissance, l'orientation ou l'emplacement des panneaux.

## L'inspecteur

- **Production** : la valeur de l'instant, ce qui est possible par ciel clair, et l'estimation avec les nuages.
- **Ombre du quartier** : créneaux d'ombre et perte du jour affiché.
- **Soleil** : lever, coucher, midi solaire, hauteur, direction ; crépuscules et saison en détail.
- **Météo locale** : nuages, conditions du moment.
- **Panneaux** : curseurs d'azimut et d'inclinaison ; le panneau pivote dans la scène pendant le geste.

## Définir ta maison, choisir les calques

Le menu **maison** de la barre d'outils propose **Définir ma maison** : clique sur le bon bâtiment, il devient le centre exact. Le menu **Calques** affiche ou masque bâtiments, routes, course du soleil, panneaux, boussole et énergie ; **Courbes au sol** y ajoute les courbes de la journée posées autour de la maison. L'œil barré masque la puce.

## Bon à savoir

- Sans réseau, la scène reste utilisable avec une maison stylisée ; le quartier reviendra au prochain chargement.
- Glisser dans la scène pour tourner, molette pour zoomer.

---

[← Les Projections](projections.md) | [Index](../README.md) | [Les widgets →](widgets.md)
