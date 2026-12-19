---
title: Alertes et économies
---

[🇬🇧 English version](../en/alerts.md)

# Alertes et économies

## Alerte batterie faible

Dans **Réglages → Notifications**, l'**alerte batterie faible** (activée par défaut) envoie une notification macOS quand le niveau de charge passe sous un seuil réglable de **5 à 50 %** par pas de 5 (15 % par défaut). L'alerte ne se répète pas en boucle : elle se réarme quand la batterie remonte au moins 5 points au-dessus du seuil.

![Onglet Notifications des réglages](../images/settings-notifications.png)

*Le volet Notifications : alerte batterie faible, notifications optionnelles et alertes de panne.*

## Notifications optionnelles

Trois notifications supplémentaires, désactivées par défaut (opt-in) :

- **Batterie pleine** — quand le niveau atteint le plafond de charge configuré sur l'appareil (la borne haute de la plage SOC) ;
- **Tirage réseau alors que le solaire produit** — quand le SolarFlow tire plus de 50 W du réseau alors que le solaire produit plus de 100 W, signe d'un réglage inattendu ; au plus une notification par heure ;
- **Record de production battu** — dès que la production du jour dépasse le meilleur jour connu de l'historique (il faut au moins quelques jours d'historique pour que la comparaison ait un sens).

À la première activation d'une alerte, macOS demande l'autorisation d'envoyer des notifications. Si elles sont refusées, le panneau l'indique par un bandeau avec un bouton **Autoriser…** qui ouvre les Réglages Système.

## Économies : € et CO₂

Dans **Réglages → Général**, section **Économies** :

- **Prix du kWh (€)** — 0,20 € par défaut ;
- **Facteur CO₂ (g/kWh)** — 55 g par défaut (ordre de grandeur du mix électrique français ; adaptez-le à votre pays).

Ces deux paramètres alimentent l'**Économie du jour** (section Maintenant) et l'estimation cumulée sur 14 jours « **≈ X € · Y kg CO₂ évités** » (section Maintenant).

### Heures creuses

Section **Heures creuses**, juste en dessous : désactivée par défaut, le prix du kWh reste unique et aucun chiffre ne change. En activant **Tarif heures pleines / heures creuses** :

- le champ *Prix du kWh* devient **Prix heures pleines (€/kWh)** ;
- **Prix heures creuses (€/kWh)** — vaut, à la première activation, le prix du kWh du moment : saisissez celui de votre contrat ;
- **Plage 1** (22:00 → 06:00 par défaut) et, avec **Ajouter une deuxième plage**, une **Plage 2** (proposée en soirée, 20:00 → 22:00, ou à une heure qui ne chevauche pas la première : remplacez-la par les horaires de votre contrat). Les heures se choisissent au quart d'heure. Une plage peut passer minuit ; l'heure de début est comprise, l'heure de fin non. Les plages se lisent à l'heure murale, y compris les jours de changement d'heure.

Les [Projections](projections.md) comptent alors l'énergie prise au réseau au prix de son heure, et proposent la charge de la batterie depuis le réseau en heures creuses. L'Économie du jour, le cumul sur 14 jours et le widget restent calculés au **prix des heures pleines** : ce sont des totaux sans horaire, et le solaire remplace surtout de l'électricité de journée.

---

[← Contrôle de la batterie](controle.md) | [Index](../README.md) | [Accès distant →](acces-distant.md)
