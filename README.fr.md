<p align="center">
  <img src="docs/images/adekio.svg" width="64" height="64" alt="Adekio">
</p>

<h1 align="center">Adekio</h1>

<p align="center">
  <strong>Inventaire informatique et supervision réseau, sur vos serveurs.</strong><br>
  Un seul programme pour votre CMDB, votre supervision et vos écrans muraux. Gratuit jusqu'à 100 éléments supervisés.
</p>

<p align="center">
  <a href="https://github.com/adekio-hq/adekio/releases/latest"><img alt="Dernière version" src="https://img.shields.io/github/v/release/adekio-hq/adekio?style=flat-square&label=version&color=2E6BB8"></a>
  <img alt="Plateformes" src="https://img.shields.io/badge/Windows%20%C2%B7%20Linux%20%C2%B7%20Docker-15171C?style=flat-square">
  <img alt="Bases de données" src="https://img.shields.io/badge/PostgreSQL%20%C2%B7%20SQL%20Server%20%C2%B7%20MariaDB-15171C?style=flat-square">
  <img alt="Langues" src="https://img.shields.io/badge/FR%20%C2%B7%20EN%20%C2%B7%20ES-15171C?style=flat-square">
</p>

<p align="center">
  <a href="https://adekio.fr">Site</a> &nbsp;·&nbsp;
  <a href="https://github.com/adekio-hq/adekio/releases/latest">Télécharger</a> &nbsp;·&nbsp;
  <a href="https://adekio.fr/docs/">Guide d'installation</a> &nbsp;·&nbsp;
  <a href="https://adekio.fr/tarifs">Tarifs</a> &nbsp;·&nbsp;
  <a href="README.md">English</a>
</p>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/globe-fr-dark.png">
  <img alt="Adekio : tous les sites de l'organisation sur un globe en direct" src="docs/images/globe-fr-light.png">
</picture>

<br>

## Pourquoi Adekio

- **Une seule source de vérité.** L'inventaire et la supervision partagent les mêmes éléments : une alerte sait
  toujours de quel site, de quel contrat, de quel responsable et de quelles dépendances elle relève.
- **Conçu pour rester chez vous.** Un seul programme, installé sur vos serveurs, avec votre base de données. Pas de
  cloud, pas d'agent obligatoire, vos données restent sur vos serveurs. Les licences sont vérifiées hors ligne.
- **Léger à grande échelle.** Mesuré sur un portable 4 cœurs : 25 000 éléments et 50 000 capteurs interrogés chaque
  minute, avec un cœur et 1,3 Go de mémoire.

## Fonctionnalités

| Domaine | Ce que vous obtenez |
|---|---|
| **Inventaire (CMDB)** | Éléments, classes et champs personnalisés, relations et graphe d'impact, historique complet, sites et entités, gestion des adresses IP, contrats et documents, import et export CSV. |
| **Découverte** | Balayage SNMP du réseau avec liens LLDP / CDP, placement par tables MAC / ARP, balayage IP sans SNMP, Active Directory, VMware vCenter, Proxmox VE, Docker, Kubernetes, AWS, Azure, Microsoft Intune, Cisco Meraki, NetApp ONTAP, Dell PowerStore, GLPI Agent et Telegraf. |
| **Supervision** | Ping, SNMP (toutes les interfaces, import de MIB, tables), HTTP, TLS, TCP, SSH et WinRM sans agent, contrôles SQL, DNS, LDAP, NTP et REST, Redfish et onduleurs, vSphere, Proxmox VE, Docker, Kubernetes, AWS, Azure, Veeam, Microsoft 365, messagerie (SMTP, IMAP, POP3), heartbeat reçu de vos tâches, vos propres scripts (formats PRTG et Nagios). |
| **Réseau** | NetFlow, IPFIX et sFlow, syslog et traps SNMP, logs centralisés, sauvegarde des configurations avec différences, topologie des sites et météo des liens. |
| **Alertes** | Seuils avec hystérésis, alertes en cascade selon les dépendances, fenêtres de maintenance, acquittements, incidents, e-mail, SMS, notifications push, Teams, Slack et webhooks. |
| **Visualisation** | Tableaux de bord, globe 3D et cartes, écrans muraux avec liens kiosque, rapports de disponibilité. |
| **Sécurité** | Entités et filiales, rôles avec droits par domaine, groupes limités à des sites, LDAP / Active Directory, authentification unique OpenID Connect et SAML, double authentification (TOTP ou clés d'accès), journal d'audit, jetons d'API. |
| **Déploiement** | Service Windows, service Linux systemd ou Docker ; PostgreSQL, Microsoft SQL Server ou MariaDB ; collecteurs distants pour les réseaux isolés ; interface en français, anglais et espagnol. |

<table>
  <tr>
    <td width="50%"><img alt="Supervision d'un élément : capteurs, valeurs en direct et graphiques" src="docs/images/monitoring-fr.png"></td>
    <td width="50%"><img alt="Écran mural d'une salle de supervision" src="docs/images/wall-screen-fr.png"></td>
  </tr>
  <tr>
    <td width="50%"><img alt="Inventaire avec cycle de vie, sites et fabricants" src="docs/images/inventory-fr.png"></td>
    <td width="50%"><img alt="Carte des sites avec leur état" src="docs/images/map-fr.png"></td>
  </tr>
</table>

## Installer

En une commande :

**Linux**

```sh
curl -fsSL https://adekio.fr/install.sh | sudo bash
```

**Windows Server** (PowerShell)

```powershell
irm https://adekio.fr/install.ps1 | iex
```

**Docker**

```sh
curl -fsSL https://adekio.fr/docker.sh | sh
```

Ou téléchargez le fichier de votre système dans la [dernière version](https://github.com/adekio-hq/adekio/releases/latest),
puis suivez le [guide d'installation](https://adekio.fr/docs/) pour la base de données et la prise en main.

**Windows Server** (2019, 2022, 2025) : lancez **`Adekio-Setup-<version>.exe`**. L'assistant installe le serveur et,
si besoin, un collecteur ; relancé sur une machine déjà installée, il propose *Mettre à jour*, *Modifier* ou
*Désinstaller*.

**Linux** (x86-64 ou ARM64, systemd) : installation guidée dans le terminal.

```sh
tar xzf adekio_<version>_linux_amd64.tar.gz
sudo ./install.sh
```

Sans questions (déploiement automatisé) : `sudo ./install.sh --database-url 'postgres://…'` sous Linux,
`.\install.ps1 -DatabaseUrl 'postgres://…'` depuis l'archive zip sous Windows.

**Docker** (avec PostgreSQL, fichiers dans [`install/docker`](install/docker))

```sh
cd install/docker && cp .env.example .env     # renseigner POSTGRES_PASSWORD
docker compose up -d
docker compose exec adekio /usr/local/bin/adekio user reset-password admin
```

Ouvrez ensuite `http://<serveur>:8080` et connectez-vous avec `admin`. Le programme d'installation affiche le mot de
passe provisoire ; vous choisissez le vôtre à la première connexion.

## Prérequis

| | Minimum |
|---|---|
| **Serveur** | Windows Server 2019 ou plus récent, Linux avec systemd (Ubuntu, Debian 12, RHEL / Rocky 9) ou Docker |
| **Base de données** | PostgreSQL 17 (conseillé), Microsoft SQL Server 2022 (Express suffit pour commencer) ou MariaDB 11.8 |
| **Taille** | 2 vCPU et 4 Go de mémoire jusqu'à 2 000 éléments supervisés ; 4 vCPU et 16 Go jusqu'à 25 000 |
| **Navigateur** | Edge, Chrome ou Firefox récent |

Les mesures de supervision sont gardées dans un stockage dédié à côté du programme, jamais dans la base. Adekio
fonctionne sans accès à Internet : les cartes et le globe utilisent alors les données embarquées.

## Éditions

| | Gratuite | Pro | Entreprise |
|---|---|---|---|
| **Prix** | Gratuite | Abonnement annuel, par palier d'éléments supervisés | Abonnement annuel, par palier d'éléments supervisés |
| **Éléments supervisés** | Jusqu'à 100 | Selon le palier (jamais bloquant) | Selon le palier (jamais bloquant) |
| **Inventaire** | Illimité | Illimité | Illimité |
| **Découverte, tous les capteurs, alertes, astreinte, écrans, SSO** | ✓ | ✓ | ✓ |
| **Rapports :** envois planifiés, PDF, Top N, 95e centile, prévisions, objectifs de service | ✓ | ✓ | ✓ |
| **Filiales :** administration déléguée, quotas, collecteurs redondants | | | ✓ |
| **Jira Service Management, page de statut publique** | | | ✓ |
| **Support** | Communauté | E-mail, 1 jour ouvré | Prioritaire, versions de maintenance |

Pro et Entreprise sont dans le même programme : installez la clé de licence depuis l'interface et elles s'activent,
sans réinstallation. Voir les [tarifs](https://adekio.fr/tarifs) ou [demander un devis](https://adekio.fr/contact).

## Vérifier un téléchargement

Chaque version est accompagnée de sommes SHA-256 signées avec la clé de publication d'Adekio
([`install/adekio-release.asc`](install/adekio-release.asc)).

```sh
sha256sum --ignore-missing -c checksums.txt
gpg --import adekio-release.asc
gpg --verify checksums.txt.asc checksums.txt
```

Empreinte de la clé : `E596 82D6 1B30 F0CD 36DE 5161 462F 80AF DC30 04EE`

## Support

- Questions, démonstrations et devis : [adekio.fr/contact](https://adekio.fr/contact)
- Anomalies et suggestions : [issues](https://github.com/adekio-hq/adekio/issues)
- Failles de sécurité : voir [SECURITY.md](SECURITY.md)

## Licence

Adekio est gratuit jusqu'à 100 éléments supervisés selon la [licence Adekio](LICENSE.md). Ce n'est pas un logiciel
libre : le programme est distribué sous forme exécutable uniquement. Davantage d'éléments et les fonctions Entreprise
demandent un abonnement.

<br>

<p align="center"><sub>Conçu en France · <a href="https://adekio.fr">adekio.fr</a></sub></p>
