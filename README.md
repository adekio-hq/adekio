<p align="center">
  <img src="docs/images/adekio.svg" width="64" height="64" alt="Adekio">
</p>

<h1 align="center">Adekio</h1>

<p align="center">
  <strong>IT inventory and network monitoring, on your own servers.</strong><br>
  One program for your CMDB, your monitoring and your wall screens. Free up to 100 monitored items.
</p>

<p align="center">
  <a href="https://github.com/adekio-hq/adekio/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/adekio-hq/adekio?style=flat-square&label=release&color=2E6BB8"></a>
  <img alt="Platforms" src="https://img.shields.io/badge/Windows%20%C2%B7%20Linux%20%C2%B7%20Docker-15171C?style=flat-square">
  <img alt="Databases" src="https://img.shields.io/badge/PostgreSQL%20%C2%B7%20SQL%20Server%20%C2%B7%20MariaDB-15171C?style=flat-square">
  <img alt="Languages" src="https://img.shields.io/badge/FR%20%C2%B7%20EN%20%C2%B7%20ES-15171C?style=flat-square">
</p>

<p align="center">
  <a href="https://adekio.fr">Website</a> &nbsp;·&nbsp;
  <a href="https://github.com/adekio-hq/adekio/releases/latest">Download</a> &nbsp;·&nbsp;
  <a href="https://adekio.fr/en/docs/">Installation guide</a> &nbsp;·&nbsp;
  <a href="https://adekio.fr/tarifs">Pricing</a> &nbsp;·&nbsp;
  <a href="README.fr.md">Français</a>
</p>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/globe-en-dark.png">
  <img alt="Adekio: every site of the organisation on a live globe" src="docs/images/globe-en-light.png">
</picture>

<br>

## Why Adekio

- **One source of truth.** The inventory and the monitoring share the same items: an alert always knows which site,
  contract, owner and dependencies it concerns.
- **Built to stay inside.** A single program, installed on your servers, with your database. No cloud, no agent
  required, your data stays on your servers. Licences are checked offline.
- **Light at scale.** Measured on a 4-core laptop: 25,000 items and 50,000 sensors polled every minute, with one core
  and 1.3 GB of memory.

## Features

| Area | What you get |
|---|---|
| **Inventory (CMDB)** | Items, classes and custom fields, relations and impact graph, full history, sites and entities, IP address management, contracts and documents, CSV import and export. |
| **Discovery** | SNMP network scan with LLDP / CDP links, MAC / ARP placement, IP sweep without SNMP, Active Directory, VMware vCenter, Proxmox VE, Docker, Kubernetes, AWS, Azure, Microsoft Intune, Cisco Meraki, NetApp ONTAP, Dell PowerStore, GLPI Agent and Telegraf. |
| **Monitoring** | Ping, SNMP (every interface, MIB import, tables), HTTP, TLS, TCP, agentless SSH and WinRM, SQL, DNS, LDAP, NTP and REST checks, Redfish and UPS, vSphere, Proxmox VE, Docker, Kubernetes, AWS, Azure, Veeam, Microsoft 365, mail servers (SMTP, IMAP, POP3), heartbeats sent by your own jobs, your own scripts (PRTG and Nagios formats). |
| **Network** | NetFlow, IPFIX and sFlow, syslog and SNMP traps, centralised logs, configuration backup with diffs, site topology and link weather. |
| **Alerts** | Thresholds with hysteresis, cascading alerts from dependencies, maintenance windows, acknowledgements, incidents, e-mail, SMS, push notifications, Teams, Slack and webhooks. |
| **Visualisation** | Dashboards, 3D globe and maps, wall screens with kiosk links, availability reports. |
| **Security** | Entities and subsidiaries, roles with per-domain rights, groups limited to sites, LDAP / Active Directory, OpenID Connect and SAML single sign-on, two-factor authentication (TOTP or passkeys), audit log, API tokens. |
| **Deployment** | Windows service, Linux systemd service or Docker; PostgreSQL, Microsoft SQL Server or MariaDB; remote collectors for isolated networks; interface in French, English and Spanish. |

<table>
  <tr>
    <td width="50%"><img alt="Monitoring of an item: sensors, live values and charts" src="docs/images/monitoring-en.png"></td>
    <td width="50%"><img alt="Wall screen for a network operations centre" src="docs/images/wall-screen-en.png"></td>
  </tr>
  <tr>
    <td width="50%"><img alt="Inventory with lifecycle, sites and manufacturers" src="docs/images/inventory-en.png"></td>
    <td width="50%"><img alt="Map of the sites with their status" src="docs/images/map-en.png"></td>
  </tr>
</table>

## Install

In one command:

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

Or download the file for your system from the [latest release](https://github.com/adekio-hq/adekio/releases/latest),
then follow the [installation guide](https://adekio.fr/en/docs/) for the database and the first steps.

**Windows Server** (2019, 2022, 2025): run **`Adekio-Setup-<version>.exe`**. The wizard installs the server and, if
needed, a collector; run again on an installed machine, it offers *Update*, *Modify* or *Uninstall*.

**Linux** (x86-64 or ARM64, systemd): guided installation in the terminal.

```sh
tar xzf adekio_<version>_linux_amd64.tar.gz
sudo ./install.sh
```

Without questions (automated deployment): `sudo ./install.sh --database-url 'postgres://…'` on Linux,
`.\install.ps1 -DatabaseUrl 'postgres://…'` from the zip archive on Windows.

**Docker** (with PostgreSQL, files in [`install/docker`](install/docker))

```sh
cd install/docker && cp .env.example .env     # set POSTGRES_PASSWORD
docker compose up -d
docker compose exec adekio /usr/local/bin/adekio user reset-password admin
```

Then open `http://<server>:8080` and sign in as `admin`. The installer shows the temporary password; you choose your
own at the first sign-in.

## Requirements

| | Minimum |
|---|---|
| **Server** | Windows Server 2019 or later, or Linux with systemd (Ubuntu, Debian 12, RHEL / Rocky 9), or Docker |
| **Database** | PostgreSQL 17 (recommended), Microsoft SQL Server 2022 (Express is enough to start) or MariaDB 11.8 |
| **Size** | 2 vCPU and 4 GB of RAM up to 2,000 monitored items; 4 vCPU and 16 GB up to 25,000 |
| **Browser** | A recent Edge, Chrome or Firefox |

Monitoring data is kept in a dedicated store next to the program, never in the database. Adekio runs without
Internet access: maps and the globe then use the data embedded in the program.

## Editions

| | Free | Pro | Enterprise |
|---|---|---|---|
| **Price** | Free | Annual subscription, by tier of monitored items | Annual subscription, by tier of monitored items |
| **Monitored items** | Up to 100 | By tier (never enforced) | By tier (never enforced) |
| **Inventory** | Unlimited | Unlimited | Unlimited |
| **Discovery, every sensor, alerts, on-call, screens, SSO** | ✓ | ✓ | ✓ |
| **Reports:** scheduled e-mails, PDF, Top N, 95th percentile, forecasts, service objectives | ✓ | ✓ | ✓ |
| **Subsidiaries:** delegated administration, quotas, redundant collectors | | | ✓ |
| **Jira Service Management, public status page** | | | ✓ |
| **Support** | Community | E-mail, 1 business day | Priority, maintenance releases |

Pro and Enterprise ship in the same program: install the licence key from the interface and they turn on, without
reinstalling. See [pricing](https://adekio.fr/tarifs) or [ask for a quote](https://adekio.fr/contact).

## Verify a download

Every release comes with SHA-256 checksums signed with the Adekio release key
([`install/adekio-release.asc`](install/adekio-release.asc)).

```sh
sha256sum --ignore-missing -c checksums.txt
gpg --import adekio-release.asc
gpg --verify checksums.txt.asc checksums.txt
```

Key fingerprint: `E596 82D6 1B30 F0CD 36DE 5161 462F 80AF DC30 04EE`

## Support

- Questions, demonstrations and quotes: [adekio.fr/contact](https://adekio.fr/contact)
- Bugs and suggestions: [issues](https://github.com/adekio-hq/adekio/issues)
- Security issues: see [SECURITY.md](SECURITY.md)

## Licence

Adekio is free to use up to 100 monitored items under the [Adekio licence](LICENSE.md). It is not open source: the
program is distributed in binary form only. More items and the Enterprise functions require a subscription.

<br>

<p align="center"><sub>Made in France · <a href="https://adekio.fr">adekio.fr</a></sub></p>
