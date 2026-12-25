# La fenêtre Historique

> **3.0 :** la fenêtre Historique devient deux sections de la fenêtre principale : **Mesures** (⌘2 : Jour, Semaine, Mois, Année) et **Historique** (⌘4 : votre compte Zendure, jusqu'à 365 jours). Les courbes et totaux du jour sont conservés sur votre Mac pendant deux ans. La connexion au compte Zendure est aussi disponible dans **Réglages → Avancé**. « Ouvrez-la avec l'horloge violette » signifie désormais choisir la section dans la barre latérale. Les captures de cette page datent de la 2.6 et seront renouvelées.

*Nouveau en 1.12.*

Jusqu'ici, l'app ne connaissait que ce qu'elle avait vu elle-même (ou via le collecteur 24/7). La fenêtre **Historique** va chercher l'énergie quotidienne **sur les serveurs Zendure** — jusqu'à **365 jours** en arrière, même pour les périodes où votre Mac était éteint.

Ouvrez-la avec l'**horloge violette** dans l'en-tête du panneau.

## L'onglet Mesures — courbes du jour et totaux par période

*Depuis la 2.4.* La fenêtre s'ouvre sur l'onglet **Mesures** (l'historique quotidien des serveurs Zendure, décrit plus bas, est dans l'onglet **Historique**). Un sélecteur **Jour | Semaine | Mois | Année** choisit l'échelle.

### Jour

Les flèches ‹ › passent au jour mesuré précédent ou suivant ; un clic sur la date (icône calendrier) ouvre un **calendrier** pour aller directement à un jour. Une carte par courbe, en moyenne par tranche de 5 min — mesurée jusqu'à maintenant. **Aujourd'hui**, chaque carte se prolonge par une **prévision en tirets** après un repère « Maintenant » : le solaire sur toute la journée (avec « Encore attendu aujourd'hui » et « Prévu demain »), les autres jusqu'à minuit à partir de la consommation type et des réglages actuels de la batterie. Les jours passés n'affichent que du mesuré :

- **Production solaire** — la production mesurée du jour et son total ;
- **Batterie** — charge au-dessus de zéro, décharge en dessous, avec les totaux *Chargé* et *Déchargé* du jour ;
- **Niveau de batterie** — de 0 à 100 %, avec le minimum et le maximum du jour ;
- **Consommation** — la consommation totale de la maison, avec l'écart par rapport à la veille ;
- **Réseau** — ce que la maison tire du réseau (Smart CT requis ; la charge secteur du SolarFlow n'est pas comptée) ;
- **Autosuffisance** — la part de la consommation couverte sans le réseau, sur la journée et tranche par tranche (Smart CT requis). Seuls les moments où le Smart CT répond comptent ; s'il couvre moins de la moitié du temps mesuré, le taux du jour affiche « — ».

Ces courbes sont **enregistrées par l'app elle-même** : elles se remplissent tant qu'elle tourne (15 derniers jours conservés sur le Mac). Avec un [collecteur 24/7](acces-distant.md) (un Raspberry Pi, par exemple), les trous sont comblés par ses mesures et ses jours — jusqu'à 400 — s'ajoutent au calendrier. Quand personne ne mesurait, la courbe s'interrompt — une coupure, jamais un faux zéro.

### Semaine, Mois, Année

*Depuis la 2.5.* Une barre par jour (par mois sur l'année), avec le total de la période en gros : **Batterie** (chargé au-dessus, déchargé en dessous), **Consommation**, **Réseau** (Smart CT) et **Production solaire**. Les flèches ‹ › changent de période ; les semaines vont du lundi au dimanche.

- Un jour sans mesure n'a **pas de barre** : il n'est jamais compté comme un zéro.
- La ligne « *N* jours mesurés sur *M* · dont *P* partiels » dit ce que valent les totaux : un jour **partiel** a été mesuré sur moins de 90 % du temps (Mac en veille, collecteur arrêté…). Aujourd'hui est jugé sur le temps déjà écoulé.
- Un jour ou un mois partiel a une **barre atténuée** : sa valeur est incomplète. Pour le réseau et l'autosuffisance, c'est le temps de réponse du Smart CT qui compte. En vue Jour, une ligne sous la date indique le temps mesuré.
- Les jours sans Smart CT joignable n'ont pas de barre Réseau.
- La carte **Autosuffisance** donne le taux de chaque jour (ou mois) et celui de la période, pondéré par l'énergie. Un jour trop peu couvert par le Smart CT n'a pas de barre. Les jours mesurés par le seul collecteur demandent un collecteur à jour.

Les totaux combinent ceux de l'app et ceux du collecteur : pour chaque jour, la plus grande valeur de chaque source.

## Projections

Les projections des 24 prochaines heures (autonomie, batterie pleine, réseau, scénarios « Et si… ») ont leur propre page : [Les Projections](projections.md).

## Connexion au compte Zendure

L'historique passe par l'API privée de l'app mobile Zendure — la seule voie connue vers ces données. Elle exige l'**e-mail et le mot de passe du compte principal Zendure** (ceux de l'app sur votre téléphone) : le Cloud Key du [mode Cloud](cloud.md) ne suffit pas.

- Les identifiants sont stockés **uniquement dans le trousseau macOS**, sur un chemin totalement séparé du Cloud Key.
- Le bouton **Déconnecter le compte** les efface du trousseau à tout moment.
- Aucun mode Cloud n'est requis : l'historique fonctionne aussi bien en **mode local** qu'en mode Cloud.

## Ce que la fenêtre affiche

Une carte par appareil du compte (SolarFlow Hub, Hyper…), chacune avec :

- un **graphique en barres** de l'énergie quotidienne (kWh) sur **7 / 30 / 90 / 365 jours** (sélecteur en haut de la fenêtre) ;
- un **sélecteur de métrique propre à l'appareil** : chaque produit renvoie sa propre liste de champs (solaire, maison, charge/décharge batterie, réseau, sortie AC/DC…) — la liste ne propose que ce que *votre* appareil renvoie réellement, et le choix est mémorisé par appareil ;
- **Total période, moyenne par jour, meilleur jour** sous le graphique ;
- les **totaux vie entière** de l'appareil.

## Cache local et rythme des requêtes

Les jours passés sont immuables : une fois récupérés, ils sont **mis en cache sur le Mac** et ne sont jamais re-téléchargés — seul le jour courant est rafraîchi. Le premier chargement de 365 jours prend environ une minute (les requêtes sont volontairement espacées pour ménager les serveurs Zendure) ; ensuite, l'actualisation est quasi instantanée.

## La carte Débogage

En bas de la fenêtre, la carte **Débogage** liste les derniers échanges HTTP avec l'API (mot de passe masqué) : statut, requête et réponse brute, dépliables et copiables. C'est le premier endroit à regarder si la connexion échoue.

## Bon à savoir

Cette API n'est **pas contractuelle** : les noms des champs et les unités (supposées en Wh) viennent d'observations communautaires (module FHEM Zendure, solarflow-statuspage). Zendure peut la faire évoluer sans préavis — la carte Débogage est là pour comprendre ce qui a changé le cas échéant.

---

[← Le tableau de bord](tableau-de-bord.md) | [Index](../README.md) | [Les Projections →](projections.md)
