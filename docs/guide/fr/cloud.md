# Mode Cloud et compteur Smart CT

*Nouveau en 1.10.*

## Le mode Cloud Zendure

Par défaut, l'app lit le SolarFlow **en local** (API zenSDK sur votre réseau) — c'est le mode recommandé : plus rapide, sans dépendre d'Internet. Le mode Cloud est une seconde voie, utile quand l'API locale est inaccessible (appareil décroché du Wi-Fi, Mac hors de la maison sans VPN).

### Activer le mode Cloud

1. Dans l'app mobile Zendure, avec le **compte principal** : *Profil → « Authorization Cloud Key »* (selon la version : *Réglages → Développeur*). Copiez la clé.
2. Dans Zendure Monitor : *Réglages → Connexion*, basculez « Source des données » sur **Cloud Zendure**.
3. Collez la clé, « Tester la clé » (la liste de vos appareils s'affiche), puis « Enregistrer et connecter ».
4. Le statut passe par « Connexion au compte Zendure… » → « Connexion au flux temps réel… » → **« Connecté — données en temps réel »**.

Les données arrivent alors en **MQTT temps réel** depuis les serveurs Zendure, où que vous soyez — pas besoin de VPN. Historique, cumuls du jour, alertes de panne et widgets fonctionnent exactement comme en local. Le bas du panneau indique toujours la voie utilisée (locale — hôte principal / de secours, ou Cloud).

### La bascule automatique (nouveau en 1.11)

Plus besoin de changer de source à la main : dans *Réglages → Connexion → Source des données*, activez **« Basculer automatiquement »**. Ensuite :

- **En local**, après **2 relevés consécutifs en échec** (l'hôte de secours compris) et si une Cloud Key est enregistrée, l'app passe seule en mode Cloud — typiquement quand votre Mac quitte la maison.
- **En mode Cloud**, elle sonde l'hôte local toutes les 60 secondes et **revient en local** dès que le SolarFlow répond à nouveau.
- Quand le mode Cloud résulte d'une bascule, le pied du panneau l'indique : « Connexion : Cloud Zendure — **bascule auto** ».

L'option est désactivée par défaut. Deux échecs (une dizaine de secondes) suffisent à basculer, une micro-coupure Wi-Fi ne suffit donc généralement pas à déclencher un aller-retour.

### Ce qu'il faut savoir

- **La clé reste sur votre Mac** : elle est conservée dans le trousseau macOS et sert uniquement à obtenir les identifiants MQTT auprès de Zendure. Le jeton brut ne quitte jamais la machine.
- **Lecture seule** : Ajuster les limites est désactivé en mode Cloud. Depuis la 3.5, une pastille **« Cloud : lecture seule »** le rappelle sur *Maintenant* et *Appareils* ; un clic dessus détaille ce que le Cloud ne permet pas. Pour piloter la batterie (mode AC, limites), repassez en mode API locale.
- Un compte **partagé** ne fonctionne pas (liste d'appareils vide) : utilisez la clé du compte principal.
- Si le flux s'interrompt, l'app se reconnecte toute seule (nouvelle session complète en ~15 s).

## Le compteur Smart CT

Si un **Zendure SmartMeter3CT** est posé dans votre tableau électrique, l'app peut afficher ce que le SolarFlow ne sait pas : le **soutirage réel de la maison sur le réseau public** et sa **consommation totale**.

1. *Réglages → Installation → « Compteur Smart CT »* : cliquez **« Détecter sur le réseau »** (le compteur s'annonce en Bonjour, comme le SolarFlow), puis « Utiliser » et « Tester ».
2. Dans les sections **Maintenant** et **Appareils**, le flux **Réseau → Maison** devient un vrai flux mesuré (animé, avec sa puissance), et le nœud Maison affiche la consommation totale (réseau + injection du SolarFlow). La note sous le schéma détaille les trois phases.

Le Smart CT est interrogé **en local uniquement** — le cloud Zendure ne relaie pas ses mesures. Hors de la maison (sans VPN), l'arc repasse honnêtement en « non mesuré » plutôt que d'afficher une valeur figée.

### Lire le Smart CT via Home Assistant (option)

Le compteur ne répond qu'à **un seul client à la fois** : si Home Assistant l'interroge déjà, l'app et HA se disputent la connexion et l'un des deux reste « injoignable ». Dans ce cas, choisissez **Source → « Via Home Assistant »** dans *Réglages → Installation → « Compteur Smart CT »* :

1. **URL de Home Assistant** (ex. `http://192.168.1.10:8123`) ;
2. **Entité du Smart CT** — le capteur HA qui relaie `total_power` en W, positif quand la maison tire du réseau (par défaut `sensor.smart_ct_reseau`) ;
3. **Jeton d'accès longue durée**, créé dans HA (*Profil → Sécurité → Jetons d'accès longue durée*) puis « Enregistrer » : il est rangé dans le trousseau du Mac, jamais dans les préférences ;
4. « Tester ».

Le compteur n'est alors plus sollicité par l'app ; les mesures par phase ne sont pas disponibles dans ce mode.

---

← [Accès distant](acces-distant.md) · [FAQ et dépannage](faq.md) →
