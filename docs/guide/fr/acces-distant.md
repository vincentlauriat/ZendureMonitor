---
title: Accès distant
---

[🇬🇧 English version](../en/remote-access.md)

# Accès distant (hors de la maison)

L'API locale du SolarFlow n'existe que sur votre réseau domestique, et elle n'a **aucune authentification**.

> ⚠️ **N'exposez jamais le port 80 du SolarFlow directement sur Internet** (pas de redirection de port sur la box) : n'importe qui pourrait lire l'état de la batterie et lui envoyer des commandes. Le schéma sûr est un VPN vers la maison.

## Le schéma recommandé : VPN Tailscale ou WireGuard

1. Installez [Tailscale](https://tailscale.com) (ou WireGuard) sur une machine qui reste à la maison — un Mac, un NAS, un Raspberry Pi ou le routeur — et activez le **subnet routing** pour votre réseau local (par exemple `192.168.68.0/24`).
2. Installez Tailscale sur votre Mac. En déplacement, l'IP locale du SolarFlow reste joignable à travers le tunnel.
3. Dans **Réglages → Connexion → Options avancées** (section repliée par défaut), renseignez cette adresse comme **hôte de secours** (par exemple l'IP LAN de la batterie routée par le subnet router, ou une IP Tailscale `100.x.y.z` si vous exposez l'appareil autrement).

![Accès distant et collecteur dans Réglages → Connexion](../images/settings-remote.png)

*Réglages → Connexion → Options avancées : l'hôte de secours (accès distant) et le collecteur 24/7. Repliée, la section résume les options actives (par exemple « Secours · Collecteur · 5 s »).*

## Comment l'hôte de secours est utilisé

- L'application interroge d'abord l'**adresse principale** (locale). Si elle ne répond pas, elle bascule automatiquement sur l'hôte de secours — le panneau l'indique par « Connecté via l'hôte de secours » et le tableau de bord affiche « Connexion : hôte de secours ».
- Une fois basculée, l'application **reste** sur l'hôte de secours et ne reteste l'adresse principale que **toutes les 2 minutes** : les rafraîchissements ne payent pas un délai d'attente à chaque interrogation quand vous êtes loin de chez vous.

## Limite : les noms `.local` ne traversent pas le tunnel

Les noms Bonjour/mDNS (`Zendure-….local`) ne se résolvent que sur le réseau local : **à travers un VPN, utilisez l'adresse IP** de la batterie, pas son nom `.local`. C'est aussi pour cela que l'hôte de secours se renseigne généralement en IP. Une réservation DHCP sur la box garantit que cette IP ne change pas.

## Le collecteur 24/7 (optionnel)

L'énergie du jour et l'historique sont normalement accumulés par l'application : si le Mac est éteint ou en veille, ces heures manquent. Pour un historique complet, un petit **collecteur** (dossier `Scripts/collector` du projet) peut tourner sur une machine toujours allumée :

- un script Python (bibliothèque standard uniquement, Python 3.9+) qui interroge **tous les SolarFlow et le Smart CT** en continu, enregistre l'énergie quotidienne **et les courbes 5 min de la journée** dans une base SQLite, et sert une petite API JSON en lecture seule ;
- **sur un Raspberry Pi** (nouveau en 2.4, recommandé) : `Scripts/collector/deploy-raspberry.sh <pi>` l'installe comme service systemd — copiez `zendure-collector.env.example` pour y mettre vos adresses et le port (par exemple 8897). Le Pi doit être sur le même réseau local que les batteries ; pour le lire à distance, ouvrez son port dans votre VPN (pour Tailscale, dans l'ACL) et utilisez son **nom MagicDNS** (`pi.votre-tailnet.ts.net:8897`) : macOS refuse le HTTP en clair vers une adresse Tailscale `100.x`, mais l'app l'autorise pour `*.ts.net`, dont le trafic est déjà chiffré par le tunnel ;
- **si Home Assistant lit déjà votre Smart CT** (nouveau en 3.5.1) : le compteur ne répond qu'à un lecteur à la fois, laissez donc le collecteur le lire dans Home Assistant. Créez un jeton d'accès longue durée dans votre profil Home Assistant, puis lancez `Scripts/collector/set-ha-token.sh <pi>`, qui le demande sans l'afficher. Par défaut, l'adresse est celle de Home Assistant sur la même machine et l'entité `sensor.smart_ct_reseau` ; `zendure-collector.env.example` montre comment changer les deux ;
- **sur un Mac toujours allumé** : le LaunchAgent `fr.lauriat.zendure-collector.plist` fait le même travail ;
- dans **Réglages → Connexion**, renseignez **Serveur d'historique 24/7** au format `hôte:port` (par exemple `raspberrypi.local:8897`) ;
- l'application affiche alors l'historique du collecteur (badge vert « collecteur 24/7 »), garde le meilleur des deux comptages pour chaque jour, et comble les trous des courbes de la section **Mesures** avec les mesures du collecteur, dont il fournit aussi les totaux Semaine / Mois / Année.

## Et si le VPN tombe ?

Depuis la 1.11, le [mode Cloud](cloud.md#la-bascule-automatique-nouveau-en-111) peut prendre le relais **automatiquement** : avec l'option « Basculer automatiquement » activée et une Cloud Key enregistrée, l'app passe seule en Cloud quand le SolarFlow ne répond plus en local (VPN coupé, passerelle endormie…) et revient en local dès qu'il répond à nouveau. Le VPN reste utile pour le contrôle de la batterie et le Smart CT, tous deux locaux uniquement.

---

[← Alertes et économies](alertes.md) | [Index](../README.md) | [FAQ et dépannage →](faq.md)
