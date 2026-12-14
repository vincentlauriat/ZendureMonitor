# La fenêtre Historique

> **3.0 :** la fenêtre Historique devient deux sections de la fenêtre principale : **Mesures** (⌘2 : Jour, Semaine, Mois, Année) et **Historique** (⌘4 : votre compte Zendure, jusqu'à 365 jours). Les courbes et totaux du jour sont conservés sur votre Mac pendant deux ans. La connexion au compte Zendure est aussi disponible dans **Réglages → Avancé**. « Ouvrez-la avec l'horloge violette » signifie désormais choisir la section dans la barre latérale. Les captures de cette page datent de la 2.6 et seront renouvelées.

*Nouveau en 1.12.*

Jusqu'ici, l'app ne connaissait que ce qu'elle avait vu elle-même (ou via le collecteur 24/7). La fenêtre **Historique** va chercher l'énergie quotidienne **sur les serveurs Zendure** — jusqu'à **365 jours** en arrière, même pour les périodes où votre Mac était éteint.

Ouvrez-la avec l'**horloge violette** dans l'en-tête du panneau.

## L'onglet Mesures — courbes du jour et totaux par période

*Depuis la 2.4.* La fenêtre s'ouvre sur l'onglet **Mesures** (l'historique quotidien des serveurs Zendure, décrit plus bas, est dans l'onglet **Historique**). Un sélecteur **Jour | Semaine | Mois | Année** choisit l'échelle.

### Jour

Les flèches ‹ › passent au jour mesuré précédent ou suivant ; un clic sur la date (icône calendrier) ouvre un **calendrier** pour aller directement à un jour. Une carte par courbe, en moyenne par tranche de 5 min — uniquement ce qui a été mesuré (les prévisions sont dans **Projections**, ci-dessous) :

- **Production solaire** — la production mesurée du jour et son total ;
- **Batterie** — charge au-dessus de zéro, décharge en dessous, avec les totaux *Chargé* et *Déchargé* du jour ;
- **Niveau de batterie** — de 0 à 100 %, avec le minimum et le maximum du jour ;
- **Consommation** — la consommation totale de la maison, avec l'écart par rapport à la veille ;
- **Réseau** — ce que la maison tire du réseau (Smart CT requis ; la charge secteur du SolarFlow n'est pas comptée) ;

Ces courbes sont **enregistrées par l'app elle-même** : elles se remplissent tant qu'elle tourne (15 derniers jours conservés sur le Mac). Avec un [collecteur 24/7](acces-distant.md) (un Raspberry Pi, par exemple), les trous sont comblés par ses mesures et ses jours — jusqu'à 400 — s'ajoutent au calendrier. Quand personne ne mesurait, la courbe s'interrompt — une coupure, jamais un faux zéro.

### Semaine, Mois, Année

*Depuis la 2.5.* Une barre par jour (par mois sur l'année), avec le total de la période en gros : **Batterie** (chargé au-dessus, déchargé en dessous), **Consommation**, **Réseau** (Smart CT) et **Production solaire**. Les flèches ‹ › changent de période ; les semaines vont du lundi au dimanche.

- Un jour sans mesure n'a **pas de barre** : il n'est jamais compté comme un zéro.
- La ligne « *N* jours mesurés sur *M* · dont *P* partiels » dit ce que valent les totaux : un jour **partiel** a été mesuré sur moins de 90 % de la journée (Mac en veille, collecteur arrêté…).
- Les jours sans Smart CT joignable n'ont pas de barre Réseau.

Les totaux combinent ceux de l'app et ceux du collecteur : pour chaque jour, la plus grande valeur de chaque source.

## Projections — les 24 prochaines heures

*Nouveau.* La section **Projections** (⌘3) regarde devant, de maintenant à la même heure demain, en deux temps.

**Production et consommation.** Le solaire prévu (productible ciel clair de vos champs de panneaux, atténué par la nébulosité horaire d'Open-Meteo) face à la **consommation type** — la moyenne, quart d'heure par quart d'heure, des 7 derniers jours mesurés. Les totaux donnent la production prévue, la consommation type et le **surplus** ou le **déficit** des 24 h.

**Stockage.** Ce que ce bilan fait de la batterie, dit en heures :

- **Autonomie** — jusqu'à quand la batterie couvre la maison avant d'atteindre sa réserve, puis le réseau prend le relais ;
- **Batterie pleine** — vers quelle heure elle atteint son plafond de charge, ou « pas prévue » si le soleil ne suffit pas ;
- **Réserve** — l'énergie stockée au-dessus de la réserve, en kWh, et combien d'heures elle dure à la consommation type sans soleil ;
- **Réseau prévu** — les kWh à prendre au réseau et à quelles heures.

Sous les repères, le niveau projeté entre la réserve et le plafond. Le calcul se fait au quart d'heure : le surplus solaire charge la batterie jusqu'au plafond, le déficit est couvert par la batterie dans la limite de sortie jusqu'à la réserve, le reste vient du réseau. Le rapport entre énergie et niveau de charge est **appris sur vos mesures** (affiché en bas de l'écran) plutôt que déduit de la capacité nominale, qui ignore les pertes. C'est une estimation : sur des journées réelles, le niveau prévu s'écarte en général de 2 à 10 points du niveau mesuré. Quand la prévision météo ou la consommation type manque au-delà d'une heure, les repères le disent (« au moins jusqu'à… ») au lieu d'annoncer 24 h. La charge depuis le réseau sous la réserve n'est pas modélisée.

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

[← Le tableau de bord](tableau-de-bord.md) | [Index](../README.md) | [La fenêtre SunRoad →](sunroad.md)
