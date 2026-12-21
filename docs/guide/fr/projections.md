# Les Projections

> **Nouveau en 3.1.** Section **Projections** de la fenêtre principale (⌘3). Les raccourcis suivants se décalent : **Historique ⌘4**, **Soleil ⌘5**, **Appareils ⌘6** (Maintenant ⌘1 et Mesures ⌘2 ne changent pas).

La section **Projections** répond à une question : *la batterie va-t-elle tenir ?* Elle regarde devant — les 24 prochaines heures, 48 h en option — et ne sert qu'à **simuler** : rien n'est jamais envoyé à la batterie.

![La section Projections : le niveau de batterie sur 24 heures](../images/projections.png)

## Le graphique principal

Une seule courbe : le **niveau de batterie projeté**, de maintenant à la même heure demain (après-demain en 48 h). Derrière, des bandes de fond disent **qui alimente la maison** à chaque instant :

- **Soleil** — fond jaune et icône ☀️ ;
- **Batterie** — pas de fond et icône 🔋 ;
- **Réseau** — hachures orange et icône ⚡.

Les repères **Pleine** (la batterie atteint son plafond de charge) et **Réserve** (elle atteint sa réserve : le réseau prend le relais) sont posés sur la courbe quand ils arrivent dans la période.

Au-dessus, une **phrase de verdict**, par exemple : « La batterie tient jusqu'à 21:45. Le réseau fournira 13,66 kWh (2,73 €). » Puis trois tuiles :

- **Autonomie** — jusqu'à quand la batterie couvre la maison ;
- **Réseau** — l'énergie à prendre au réseau (charge de la batterie en heures creuses comprise), en kWh et en euros : au prix du kWh des Réglages, ou, avec des [heures creuses](alertes.md#heures-creuses), au prix de l'heure de chaque quart d'heure. Quand la batterie charge depuis le réseau, la tuile précise la part « pour charger la batterie », et une ligne sous les barres de bilan la rappelle ;
- **Autosuffisance** — la part de la consommation couverte sans le réseau.

Dès que vous changez une hypothèse, le titre devient « Votre scénario », une courbe grise en pointillés (« Sans changement ») montre la situation actuelle, et le réseau et l'autosuffisance indiquent leur écart par rapport à elle — l'autonomie aussi, quand l'une des deux projections atteint la réserve.

## « Et si… » — trois réglages visuels

- **Ciel** — trois icônes : ciel clair, prévision (la météo Open-Meteo, par défaut) ou couvert ;
- **Maison** — un seul curseur, la consommation de la journée en kWh. Il part de votre consommation mesurée ; la forme de vos journées est conservée, seule l'énergie change ;
- **Appareil** — lave-linge, lave-vaisselle, four ou voiture électrique. Il se place tout seul au pic solaire ; cliquez ou faites glisser sur le graphique pour le déplacer.

**Revenir à aujourd'hui** remet toutes les hypothèses à zéro (l'horizon choisi est conservé).

## Réglages avancés

Repliés par défaut : l'**horizon** (24 ou 48 h), le **pourcentage de production** solaire, le **talon** (ce que la maison consomme en continu : veilles, réfrigérateur, VMC), la puissance et la durée de l'appareil, le **niveau de départ** de la batterie, la **réserve**, le **plafond** de charge et la **limite de sortie**.

**Charger depuis le réseau en heures creuses** — avec un niveau visé (80 % par défaut). Pendant les plages creuses, la simulation charge la batterie depuis le réseau jusqu'au niveau visé (borné par la réserve et le plafond, et affiché ainsi), dans la **limite de charge** de l'appareil (`inputLimit`), que la charge solaire du même quart d'heure entame, et ne la décharge pas en dessous : la maison prend alors le réseau. Cette énergie compte comme prise au réseau, au prix des heures creuses, et n'entre pas dans l'autosuffisance. L'option n'apparaît que si des heures creuses sont configurées (Réglages → Général) ; si l'appareil ne transmet pas sa limite de charge, elle est grisée et une phrase dit pourquoi. Simulation seulement : rien n'est envoyé à la batterie.

## Détail des flux et de la batterie

Replié lui aussi : le graphique empilé des flux d'énergie, deux barres de bilan (d'où vient la consommation, où va la production), la tuile *Batterie pleine* (vers quelle heure) et la tuile *Réserve* (l'énergie au-dessus de la réserve et sa durée sans soleil), le solaire réellement utilisé et le surplus.

## Comment c'est calculé

- La **consommation type** est la moyenne, quart d'heure par quart d'heure, des 7 derniers jours (ceux qui ont des mesures) (les courbes du [collecteur 24/7](acces-distant.md) sont incluses).
- Le rapport entre énergie et niveau de charge est **appris sur vos mesures**, séparément en charge et en décharge (les pertes les rendent différents : environ 130 Wh par point en charge contre 100 en décharge sur une batterie de 10,56 kWh), plutôt que déduit de la capacité nominale.
- Chaque quart d'heure : le solaire alimente d'abord la maison, le surplus charge la batterie jusqu'au plafond, le déficit est couvert par la batterie dans la limite de sortie jusqu'à la réserve, le reste vient du réseau.
- Si l'appareil ne transmet pas la **réserve** ou le **plafond**, l'app suppose 10 % et 100 % et l'indique ; vous pouvez les régler dans les réglages avancés.
- Quand la météo ou la consommation type manque au-delà d'une certaine heure, la projection s'arrête là et le dit (« au moins jusqu'à… »).
- La charge depuis le réseau n'est modélisée que par l'option heures creuses ci-dessus (la plage se lit au début de chaque quart d'heure). C'est une estimation : sur des journées réelles, le niveau prévu s'écarte en général de 2 à 10 points du niveau mesuré.

Il faut quelques jours de mesures avant que la projection s'affiche ; la position et les champs de panneaux (Réglages → Installation) sont nécessaires pour la prévision solaire.

---

[← Mesures et Historique](historique.md) | [Index](../README.md) | [La fenêtre SunRoad →](sunroad.md)
