# Zendure Monitor — Guide utilisateur / User guide

Application macOS de barre de menu qui affiche en direct la production solaire d'une batterie **Zendure SolarFlow** — en local d'abord (API zenSDK), avec un mode Cloud Zendure optionnel.

A macOS menu bar app showing the live solar production of a **Zendure SolarFlow** battery — local-first (zenSDK API), with an optional Zendure Cloud mode.

## 🇫🇷 Guide en français

1. [Installation](fr/installation.md) — téléchargement, Gatekeeper, mises à jour automatiques
2. [Premiers pas](fr/demarrage.md) — trouver le SolarFlow, autorisation réseau local, rafraîchissement
3. [Le panneau](fr/panneau.md) — le panneau compact de la barre des menus, soleil teinté, options
4. [Maintenant et Appareils](fr/tableau-de-bord.md) — flux d'énergie en Sankey, schéma de l'installation, indicateurs (ex-tableau de bord)
5. [Mesures et Historique](fr/historique.md) — courbes du jour (avec prévision en tirets pour aujourd'hui), totaux, énergie quotidienne sur 365 jours, métriques par appareil
6. [Les Projections](fr/projections.md) — ⌘3 : niveau de batterie projeté sur 24 h, verdict, autonomie, réseau, scénarios « Et si… » (ciel, consommation, appareil)
7. [La section Soleil](fr/sunroad.md) — la maison, le quartier et le soleil en 3D : ombres réelles, flux animés, timeline ±48 h, sliders d'orientation, éphémérides, productible, météo
8. [Les widgets](fr/widgets.md) — trois tailles, histogramme 14 jours
9. [Ajuster les limites](fr/controle.md) — mode AC, limites de charge et de sortie, journal et restauration
10. [Alertes et économies](fr/alertes.md) — notifications, prix du kWh, CO₂
11. [Accès distant](fr/acces-distant.md) — VPN, hôte de secours, collecteur 24/7
12. [Mode Cloud et Smart CT](fr/cloud.md) — données via les serveurs Zendure, compteur en tableau, consommation totale
13. [FAQ et dépannage](fr/faq.md)

## 🇬🇧 English guide

1. [Installation](en/installation.md) — download, Gatekeeper, automatic updates
2. [Getting started](en/getting-started.md) — finding the SolarFlow, local network permission, refresh
3. [The panel](en/panel.md) — the compact menu-bar panel, tinted sun, options
4. [Now and Devices](en/dashboard.md) — Sankey energy flow, installation diagram, indicators (formerly the dashboard)
5. [Measurements and History](en/history.md) — day curves (with a dashed forecast for today), totals, daily energy over 365 days, per-device metrics
6. [Projections](en/projections.md) — ⌘3: projected battery level over 24 h, verdict, autonomy, grid, "What if…" scenarios (sky, consumption, appliance)
7. [The Sun section](en/sunroad.md) — house, neighborhood and sun in 3D: real shadows, animated flows, ±48 h timeline, orientation sliders, ephemerides, theoretical output, weather
8. [Widgets](en/widgets.md) — three sizes, 14-day histogram
9. [Adjust Limits](en/control.md) — AC mode, charge and output limits, write log and restore
10. [Alerts and savings](en/alerts.md) — notifications, kWh price, CO₂
11. [Remote access](en/remote-access.md) — VPN, fallback host, 24/7 collector
12. [Cloud mode and the Smart CT](en/cloud.md) — data through Zendure's servers, panel meter, total consumption
13. [FAQ and troubleshooting](en/faq.md)

> **3.0 (macOS 26)** : ce guide a été écrit pour la 2.x ; chaque page concernée porte un encadré « 3.0 » qui indique où se trouvent désormais les fonctions (fenêtre principale, Réglages à six volets, Ajuster les limites). *This guide was written for 2.x; each affected page carries a "3.0" note pointing to the new location of its features.*

---

Site du projet / project home: [github.com/vincentlauriat/ZendureMonitor](https://github.com/vincentlauriat/ZendureMonitor) · [Releases](https://github.com/vincentlauriat/ZendureMonitor/releases/latest)
