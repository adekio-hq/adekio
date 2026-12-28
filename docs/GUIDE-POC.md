# Adekio CMDB — guide d'installation et de PoC

Ce guide mène d'une machine virtuelle vide à un PoC complet, comme chez un client : installation (Windows Server,
Linux ou Docker), premier accès, organisation (entités, sites comme « Datacenter Paris »), inventaire, découverte,
supervision, alertes, notifications, réseaux isolés, puis exploitation. Tout se fait dans l'interface : **aucune
écriture en base n'est nécessaire**.

Sommaire :
[1. Préparer](#1-préparer) ·
[2. Installer](#2-installer) (Windows Server, Linux, Docker, HTTPS) ·
[3. Premier accès](#3-premier-accès) ·
[4. Organiser](#4-organiser--entités-sites-comptes) ·
[5. Remplir l'inventaire](#5-remplir-linventaire) ·
[6. Superviser](#6-superviser-et-alerter) ·
[7. Démonstration client](#7-démonstration-client--le-scénario) ·
[8. Exploiter](#8-exploiter--sauvegarde-mise-à-jour-dépannage) ·
[9. Check-list du PoC](#9-check-list-du-poc)

---

## 1. Préparer

### 1.1 Choisir la forme d'installation

| Forme | Pour qui | Base de données conseillée |
|---|---|---|
| **Windows Server** 2019, 2022, 2025 (service Windows) | Clients « Microsoft » (hôpitaux, collectivités) | PostgreSQL 17 (le plus simple) ou SQL Server 2022 (Express suffit pour un PoC) |
| **Linux** (service systemd 242+ : Ubuntu 22.04 / 24.04 LTS, Debian 12 / 13, RHEL / Rocky / Alma 9 / 10) | Équipes infrastructure Linux | PostgreSQL 17 |
| **Docker** (Linux + Docker Engine) | Maquette rapide, laboratoire | PostgreSQL 17 (conteneur fourni) |

Programmes 64 bits : x86-64 pour Windows et Linux, ARM64 pour Linux. Windows 10 / 11 conviennent pour un essai ou
un collecteur, pas pour le serveur de production. Les versions plus anciennes (Windows Server 2016, Ubuntu 20.04,
Debian 11, RHEL 8) et les systèmes 32 bits ne sont pas pris en charge.

Adekio est **un seul programme** (`adekio`, `adekio.exe`) qui contient l'API et l'interface web, plus une base
PostgreSQL, SQL Server ou MariaDB 11.8. Les mesures de supervision ne vont pas dans la base : elles sont stockées dans
le dossier de données du serveur.

### 1.2 Dimensionner la VM (indicatif)

| Éléments supervisés (capteurs à 60 s) | vCPU | RAM | Disque des séries |
|---|---|---|---|
| Jusqu'à 2 000 (4 000) | 2 | 4 Go | 30 Go |
| Jusqu'à 10 000 (20 000) | 4 | 8 Go | 80 Go |
| Jusqu'à 25 000 (50 000) | 4 | 16 Go | 150 Go |

**Mesuré** par le banc d'essai (§ 8.5) sur un portable 4 cœurs / 8 fils (Intel i5-10300H), Windows 11, PostgreSQL 17
sur la même machine : **25 000 éléments et 50 000 capteurs toutes les 60 s** — chaque élément un équipement SNMP du
mélange d'un site avec **toutes ses interfaces** (~30 séries) et un capteur HTTP — sondés à 99,9 % (les échecs sont
les équipements simulés muets), **aucun en retard**, retard au départ de 50 à 100 ms en médiane (200 à 500 ms au 95e
centile), **1,2 cœur** et jusqu'à 1,7 Go de mémoire pour Adekio, 750 000 séries, 12 300 échantillons par seconde,
**1,3 Go par jour** sur disque pour les mesures brutes (1,25 octet par échantillon, 37 Go pour les 30 jours gardés par
défaut), ~4,5 Mo écrits par minute. Mesuré sur 2 h 30, puis sur un banc qui passe la fermeture d'une fenêtre de 2 h :
les 750 000 morceaux fermés s'écrivent en 4 s, le point de contrôle en 3 s, les résumés se calculent en moins d'une
minute, sans retard des sondages. Les résumés 5 min (90 jours) et 1 h (400 jours) s'ajoutent aux mesures brutes : la
colonne « Disque » **estime** leur place sur la durée. Une **base de données** de quelques Go
suffit (inventaire, états, historique, alertes : jamais les mesures). Un capteur SNMP d'Adekio lit **toutes les
interfaces** d'un équipement (pas un capteur par interface).

Au-delà, ou pour des sites distants : des **collecteurs** (§ 6.9) sondent leur réseau et n'envoient que les résultats.
Mesurez la machine cible avec `adekio bench` avant la mise en production. La base peut être sur la même VM pour un PoC. Pour le navigateur, un poste récent (Edge, Chrome, Firefox) :
le globe 3D utilise la carte graphique du **poste** qui affiche la page. Sans accélération graphique (console d'une
VM par exemple), l'interface passe d'elle-même en **mode éco** et affiche la carte 2D.

### 1.3 Ouvrir le réseau

Seuls les deux premiers flux sont obligatoires ; ouvrez les autres selon les fonctions utilisées (ports par défaut,
tous modifiables). Sur un site sondé par un collecteur, les flux « Adekio → … » partent du collecteur, qui n'a besoin que
d'un flux sortant vers le serveur (TCP 8080).

| Flux | Sens | Port |
|---|---|---|
| Navigateurs, API, agents (GLPI Agent, Telegraf), collecteurs, appels des capteurs heartbeat → Adekio | entrant | TCP 8080 (ou celui choisi) |
| Adekio → base de données (si elle est sur une autre machine) | sortant | 5432 (PostgreSQL), 1433 (SQL Server), 3306 (MariaDB) |
| Adekio → annuaire LDAP / Active Directory (facultatif) | sortant | TCP 389 (STARTTLS) ou 636 (LDAPS) ; 3268 / 3269 (catalogue global) |
| Adekio et navigateurs → fournisseur OIDC : Entra ID, Keycloak, Okta (facultatif) | sortant | TCP 443 |
| Adekio → serveur de messagerie | sortant | TCP 25, 587 (STARTTLS) ou 465 (SMTPS) |
| Adekio → webhooks : Teams, Slack, Jira Service Management, services SMS et push (facultatif) | sortant | TCP 443 |
| Adekio → équipements (découverte, supervision SNMP) | sortant | UDP 161 |
| Adekio → équipements (ping) | sortant | ICMP |
| Adekio → serveurs Linux, équipements réseau (SSH : sans agent, scripts, configurations) | sortant | TCP 22 |
| Adekio → serveurs Windows, Hyper-V (WinRM) | sortant | TCP 5985 (5986 en HTTPS) |
| Adekio → contrôleurs de domaine (WinRM en Kerberos, facultatif) | sortant | TCP 88 |
| Adekio → serveurs RADIUS (capteur RADIUS, facultatif) | sortant | UDP 1812 |
| Adekio → serveurs DHCP (capteur DHCP, facultatif), réponse reçue sur le port client | sortant, puis entrant | UDP 67, puis UDP 68 |
| Adekio → vCenter, AWS, Azure, Intune (Microsoft Graph), contrôleurs Redfish | sortant | TCP 443 (8006 pour Proxmox, 9419 pour Veeam) |
| Adekio → moteurs Docker, clusters Kubernetes (facultatif) | sortant | TCP 2376 (2375 en HTTP), 6443 |
| Équipements → Adekio : traps, syslog, NetFlow / IPFIX, sFlow (facultatif) | entrant | UDP 162, 514, 2055, 6343 ; syslog aussi en TCP 514 et TLS 6514 si activés |
| Adekio → `api.github.com`, `github.com` : recherche quotidienne d'une nouvelle version (`update.auto_check: false` l'arrête) et mise à jour depuis la console (facultatif) | sortant | TCP 443 |
| Adekio → recherche d'adresse : `data.geopf.fr` (IGN), `photon.komoot.io` (facultatif) | sortant | TCP 443 (proxy : `HTTPS_PROXY`) |
| Navigateurs → carte 2D détaillée : `tiles.openfreemap.org` (facultatif) | sortant | TCP 443 |
| Navigateurs → images satellite du globe de près : `gibs.earthdata.nasa.gov` (facultatif) | sortant | TCP 443 |

Les capteurs de services (HTTP, TCP, TLS, DNS, NTP, LDAP, SIP, SQL : 5432, 1433, 3306, 1521 pour Oracle) utilisent le
port du service supervisé. Adekio ne
contacte jamais les agents. Seuls les capteurs de messagerie, si vous en créez, ouvrent une connexion vers un serveur de
messagerie (SMTP 25, 465 ou 587, IMAP 143 ou 993, POP3 110 ou 995).

Côté équipements réseau, autorisez l'adresse du serveur Adekio (ou du collecteur) dans leurs listes d'accès SNMP
(ACL, *community*) et SSH.

Les trois derniers flux sont **facultatifs** : sans Internet, la carte du monde, les images du globe et les villes
embarquées restent disponibles. Un administrateur peut couper ces services ou désigner un serveur de tuiles interne
(**Paramètres > Organisation > Cartes**).

### 1.4 Récupérer une version

Les versions sont publiées sur https://github.com/adekio-hq/adekio/releases (téléchargement libre, sans compte).
Pour chaque version :

| Fichier | Contenu |
|---|---|
| `Adekio-Setup-<version>.exe` | assistant d'installation Windows : installe, met à jour, modifie ou désinstalle |
| `adekio_<version>_windows_amd64.zip` | `Adekio-Setup.exe` (assistant), `adekio.exe` (un double clic ouvre l'assistant), `install.ps1` (installation sans questions), `config.example.yaml`, README |
| `adekio_<version>_linux_amd64.tar.gz` (ou `arm64`) | `adekio`, `install.sh`, unités systemd, `config.example.yaml`, README |
| `checksums.txt`, `checksums.txt.asc` | sommes SHA-256 et leur signature |
| `adekio-release.asc` | clé publique de publication |

Depuis la VM : téléchargement par le navigateur, ou avec la GitHub CLI (dernière version) :

```sh
gh release download --repo adekio-hq/adekio
```

**Vérifier les fichiers** (recommandé, c'est ce que fera le RSSI du client) :

```sh
sha256sum --ignore-missing -c checksums.txt
gpg --import adekio-release.asc
gpg --verify checksums.txt.asc checksums.txt     # « Bonne signature de "Adekio Releases" »
```

```powershell
# Windows : comparer avec la ligne correspondante de checksums.txt
Get-FileHash .\adekio_1.9.9_windows_amd64.zip -Algorithm SHA256
```

Empreinte de la clé de publication : `E596 82D6 1B30 F0CD 36DE 5161 462F 80AF DC30 04EE`.

---

## 2. Installer

Choisissez **une** des sections 2.A, 2.B ou 2.C, puis appliquez 2.D (HTTPS) si le PoC dépasse le laboratoire.

### 2.A Windows Server (2019, 2022, 2025)

Toutes les commandes se lancent dans **Windows PowerShell en administrateur**. Dans les exemples, remplacez
`<mot-de-passe>` par un mot de passe de votre choix (lettres, chiffres, `-` et `_` : il entre dans une adresse).

#### Étape 1 — Base de données

**Option 1 : PostgreSQL 17 (recommandé).** Installez PostgreSQL 17 pour Windows (programme d'installation EDB,
<https://www.postgresql.org/download/windows/>), en gardant le port 5432 et en notant le mot de passe de `postgres`.
L'assistant (étape 2) crée la base et son compte avec le compte `postgres` ; pour les préparer à la main (case
*Créer la base et son compte* décochée) :

```powershell
$psql = "C:\Program Files\PostgreSQL\17\bin\psql.exe"
& $psql -U postgres -c "CREATE ROLE adekio LOGIN PASSWORD '<mot-de-passe>';"
& $psql -U postgres -c "CREATE DATABASE adekio OWNER adekio;"
```

URL à retenir : `postgres://adekio:<mot-de-passe>@127.0.0.1:5432/adekio?sslmode=disable`

**Option 2 : SQL Server 2022 (Express convient au PoC).** À l'installation, choisissez l'authentification **mixte**.
SQL Server Express n'écoute pas en TCP par défaut : dans *SQL Server Configuration Manager* > *Configuration du réseau
SQL Server* > *Protocoles pour SQLEXPRESS* > *TCP/IP* : **Activé** ; onglet *Adresses* > *IPAll* : *Ports dynamiques
TCP* vide, *Port TCP* = `1433` ; puis redémarrez le service SQL Server. L'assistant crée la base et son compte avec
l'authentification Windows de l'administrateur qui le lance (ou `sa`) ; à la main :

```powershell
sqlcmd -S localhost\SQLEXPRESS -E -Q "CREATE LOGIN adekio WITH PASSWORD = '<mot-de-passe>'; CREATE DATABASE adekio; ALTER DATABASE adekio SET READ_COMMITTED_SNAPSHOT ON;"
sqlcmd -S localhost\SQLEXPRESS -E -d adekio -Q "CREATE USER adekio FOR LOGIN adekio; ALTER ROLE db_owner ADD MEMBER adekio;"
```

URL à retenir : `sqlserver://adekio:<mot-de-passe>@127.0.0.1:1433?database=adekio`

> Mots de passe : évitez `@ : / ? #` dans le mot de passe de la base, ou encodez-les dans l'URL
> (`@` → `%40`, `:` → `%3A`, `/` → `%2F`).

#### Étape 2 — Adekio

Lancez **`Adekio-Setup-<version>.exe`** (Windows demande l'accord d'un administrateur). L'assistant, en français,
en anglais ou en espagnol selon la langue de Windows, fait accepter la licence, choisir le **serveur** (et, si besoin, un collecteur
sur la même machine), puis demande la base de données — type, serveur, port, base — et, avec **Créer la base et son
compte** (coché pour une nouvelle installation), un compte administrateur de la base (`postgres`, `root` ; vide pour
l'authentification Windows de SQL Server) : il crée la base et un compte du même nom au mot de passe tiré au hasard ; le
compte administrateur n'est gardé nulle part. **Tester la connexion** explique un échec (aucune base ne répond, mot de
passe refusé, compte sans le droit de créer une base) ;
ensuite le port de la console (8080), l'ouverture du pare-feu et les dossiers du programme et des données ; puis la
**messagerie** (serveur SMTP, port, sécurité, compte, expéditeur) et l'**e-mail du compte admin**, avec *Envoyer un
e-mail de test* (sans base) : gardée dans `config.yaml` jusqu'au premier démarrage avec la base, recopiée alors dans
*Paramètres > Notifications* (mot de passe chiffré, effacé du fichier) ; la laisser vide demande confirmation
(`install.sh` guidé pose les mêmes questions). Il installe en
montrant chaque étape, puis affiche l'adresse de la console et le **mot de passe provisoire** du compte `admin`
(bouton *Copier*) ; le journal de l'installation est dans `%TEMP%\Adekio-Setup-<date>.log`.

Relancé sur une machine déjà installée, ou depuis *Paramètres > Applications > Adekio*, l'assistant propose **Mettre à
jour** (grisé, avec la raison, quand il contient la même version ou une plus ancienne), **Modifier** (ajouter ou
retirer le collecteur, changer le port, la base de données, la connexion du collecteur) et **Désinstaller**.

**Sans assistant** (scripts, déploiement automatisé), depuis l'archive zip :

```powershell
# Dossier de travail, par exemple C:\Install\adekio
Expand-Archive .\adekio_1.9.9_windows_amd64.zip -DestinationPath C:\Install\adekio
cd C:\Install\adekio
Unblock-File -Path .\*          # fichiers téléchargés : sinon la stratégie RemoteSigned refuse le script
.\install.ps1 -DatabaseUrl 'postgres://adekio:<mot-de-passe>@127.0.0.1:5432/adekio?sslmode=disable'
```

L'assistant comme le script (l'assistant lance le script) :

- copie `adekio.exe` dans `C:\Program Files\Adekio` ;
- crée `C:\ProgramData\Adekio\config.yaml` (configuration) et les données (mesures, clé `secret.key`, journaux dans
  `logs\adekio.log`), accessibles aux seuls administrateurs et au service ;
- crée le service **Adekio** (compte virtuel `NT SERVICE\Adekio`, démarrage automatique différé, redémarrage en cas
  d'échec) ;
- ouvre le port TCP 8080 dans le pare-feu, **pour les profils réseau Domaine et Privé seulement** ;
- attend que le serveur réponde, puis affiche l'adresse et l'emplacement du mot de passe initial.

Options utiles du script : `-Port 8443`, `-NoFirewall`, `-DataDir D:\Adekio`, `-BinaryPath <chemin>` ; une version plus
ancienne que celle installée est refusée (`-AllowDowngrade` pour forcer, après avoir restauré la sauvegarde de cette
version).

> Si la page n'est pas joignable depuis un autre poste, la VM est souvent sur un réseau « Public » :
> `Get-NetConnectionProfile` pour le voir, `Set-NetConnectionProfile -InterfaceAlias Ethernet -NetworkCategory Private`
> pour un PoC, ou une règle de pare-feu adaptée.

### 2.B Linux (systemd)

Exemple pour Ubuntu 24.04 / Debian 12 ; les commandes RHEL / Rocky 9 équivalentes sont indiquées en commentaire.
Remplacez `<mot-de-passe>` par un mot de passe de votre choix (lettres, chiffres, `-` et `_`), ici comme en 2.C.

#### Étape 1 — PostgreSQL 17

```sh
sudo apt install -y postgresql-common
sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh      # dépôt officiel PostgreSQL (Entrée pour valider)
sudo apt install -y postgresql-17
# RHEL/Rocky 9 : dépôt https://download.postgresql.org/pub/repos/yum/, puis dnf install postgresql17-server
#                et /usr/pgsql-17/bin/postgresql-17-setup initdb && systemctl enable --now postgresql-17
sudo -u postgres psql -c "CREATE ROLE adekio LOGIN PASSWORD '<mot-de-passe>';"
sudo -u postgres psql -c "CREATE DATABASE adekio OWNER adekio;"
```

> Les tests d'Adekio tournent sur PostgreSQL 17 ; la version 15 ou 16 fournie par la distribution devrait convenir
> mais n'est pas testée. MariaDB : version 11.8 (`mariadb://adekio:…@127.0.0.1:3306/adekio`, base en `utf8mb4`).

#### Étape 2 — Adekio

```sh
mkdir -p ~/adekio && tar xzf adekio_1.9.9_linux_amd64.tar.gz -C ~/adekio && cd ~/adekio
sudo ./install.sh
```

Sans option, le script **guide l'installation** dans le terminal (français, anglais ou espagnol selon la langue du système,
`--lang` pour choisir) : licence, composants (serveur, collecteur ou les deux), base de données testée avant de
continuer — avec PostgreSQL sur la même machine, il propose de **créer lui-même le compte et la base** (mot de passe
généré : les deux commandes `CREATE` de l'étape 1 deviennent inutiles) —, port de la console et ouverture du pare-feu
(`ufw` ou `firewalld`), récapitulatif, puis chaque étape avec son résultat. Il termine par l'adresse de la console et le
mot de passe provisoire d'`admin` ; le détail est dans `/var/log/adekio-install.log`. Relancé sur une machine déjà
installée, il propose **Mettre à jour** (indisponible, avec la raison, si l'archive n'est pas plus récente),
**Modifier** (port, base de données, connexion du collecteur, ajout ou retrait d'un composant) et **Désinstaller**.

Sans questions (scripts) : `sudo ./install.sh --database-url 'postgres://adekio:<mot-de-passe>@127.0.0.1:5432/adekio?sslmode=disable'`
(et `--open-firewall` pour ouvrir le port) ; une mise à jour sans questions : `sudo ./install.sh --yes`.

Le script crée l'utilisateur système `adekio`, installe le programme dans `/opt/adekio/bin`, la configuration dans
`/etc/adekio/config.yaml`, les données dans `/var/lib/adekio`, et le service systemd durci **adekio** (seuls droits
accordés : le ping et l'écoute sur un port inférieur à 1024). Il attend que le serveur réponde. Options : `--port 8443`, `--binary <chemin>`, `--allow-downgrade` (une version plus
ancienne que celle installée est refusée sans elle).

Pare-feu, si l'installation guidée ne l'a pas ouvert : `sudo ufw allow 8080/tcp` (RHEL : `sudo firewall-cmd --permanent --add-port=8080/tcp && sudo firewall-cmd --reload`).

État et journaux : `systemctl status adekio`, `journalctl -u adekio -f`.

### 2.C Docker (Linux)

Installez Docker Engine et le plugin Compose. L'image publique est `ghcr.io/adekio-hq/adekio:<version>` (amd64 et
arm64, sans connexion). Créez un dossier avec ces deux fichiers (aussi fournis dans le dossier `install/docker` du dépôt
https://github.com/adekio-hq/adekio) :

`.env`

```ini
ADEKIO_VERSION=1.9.9
POSTGRES_PASSWORD=<mot-de-passe>
```

`compose.yaml`

```yaml
name: adekio
services:
  adekio:
    image: ghcr.io/adekio-hq/adekio:${ADEKIO_VERSION}
    restart: unless-stopped
    ports:
      - "8080:8080"
    environment:
      ADEKIO_DATABASE_URL: postgres://adekio:${POSTGRES_PASSWORD}@postgres:5432/adekio?sslmode=disable
    volumes:
      - adekio-data:/data
    depends_on:
      postgres:
        condition: service_healthy
  postgres:
    image: postgres:17-alpine
    restart: unless-stopped
    environment:
      POSTGRES_DB: adekio
      POSTGRES_USER: adekio
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
    volumes:
      - postgres-data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U adekio -d adekio"]
      interval: 5s
      retries: 20
volumes:
  adekio-data:
  postgres-data:
```

```sh
docker compose up -d
docker compose logs -f adekio          # attendre « listening »
docker compose exec adekio /usr/local/bin/adekio user reset-password admin   # mot de passe provisoire de « admin »
```

(L'image ne contient pas de shell : c'est cette commande qui donne le mot de passe du premier accès.)

### 2.D HTTPS (recommandé hors laboratoire)

HTTPS est nécessaire pour les collecteurs distants sans option de contournement, pour la connexion Entra ID / Keycloak,
et il est attendu par tout RSSI. Il faut un certificat et sa clé au format **PEM**, idéalement émis par l'autorité
interne du client (AD CS…) pour le nom DNS du serveur. Pour un PoC, un certificat auto-signé suffit :

```sh
# Linux, ou Windows avec l'openssl de Git for Windows
openssl req -x509 -newkey rsa:3072 -nodes -days 365 -keyout key.pem -out cert.pem \
  -subj "/CN=adekio.poc.local" -addext "subjectAltName=DNS:adekio.poc.local,IP:10.0.0.10"
```

Copiez les deux fichiers à côté de la configuration, puis ajoutez dans `config.yaml` :

```yaml
server:
  address: ":8080"
  tls:
    cert_file: "cert.pem"     # chemins relatifs au fichier de configuration
    key_file: "key.pem"
```

| Système | Emplacement | Puis |
|---|---|---|
| Windows | `C:\ProgramData\Adekio\` | `Restart-Service Adekio` |
| Linux | `/etc/adekio/` (`sudo chown root:adekio cert.pem key.pem && sudo chmod 640 cert.pem key.pem`) | `sudo systemctl restart adekio` |
| Docker | dossier `./tls` monté en lecture (`- ./tls:/tls:ro` dans `volumes`), fichiers lisibles par l'utilisateur du conteneur (`chmod 644`), et `ADEKIO_SERVER_TLS_CERT_FILE: /tls/cert.pem`, `ADEKIO_SERVER_TLS_KEY_FILE: /tls/key.pem` dans `environment` | `docker compose up -d` |

L'adresse devient `https://adekio.poc.local:8080`. Avec un certificat auto-signé, le navigateur avertit la première
fois ; les agents et collecteurs doivent recevoir ce certificat (voir sections 5.8 et 6.9). Un proxy inverse
(IIS, nginx) peut aussi porter HTTPS devant Adekio : déclarez-le alors dans `server.trusted_proxies` (adresses ou
réseaux séparés par des virgules, `ADEKIO_SERVER_TRUSTED_PROXIES`), sinon tous les clients semblent venir du proxy
(limite des tentatives de connexion commune, journal d'audit, réseaux autorisés des liens publics d'écrans). Adekio lit
alors l'en-tête `X-Forwarded-For` du proxy (de droite à gauche, en sautant les proxys déclarés) ; laissez le réglage vide
sans proxy, l'en-tête serait falsifiable. *Paramètres > Santé* affiche l'adresse que le serveur voit pour vous.

---

## 3. Premier accès

1. **Mot de passe initial.** Ouvrez `http://<serveur>:8080`. Le compte `admin` a un mot de passe aléatoire, dans :
   - Windows : `C:\ProgramData\Adekio\initial-admin-password.txt`
   - Linux : `sudo cat /var/lib/adekio/initial-admin-password.txt`
   - Docker : commande `user reset-password` de la section 2.C

   Connectez-vous avec `admin` : le changement de mot de passe est imposé (12 caractères au moins, deux types de
   caractères), puis le fichier est supprimé.

2. **Charte du client** (Paramètres > **Apparence** > *Charte de l'organisation*) : nom affiché, couleur principale et
   logo (SVG, PNG, WebP ou JPEG, 256 Kio au plus). Elle s'applique aussitôt à tous, y compris sur la page de connexion :
   c'est le meilleur effet d'entrée pour une démonstration.

3. **Licence** (Paramètres > **Licence**). Sans licence, Adekio est en **édition Gratuite** : inventaire illimité,
   **100 éléments supervisés** au plus, toutes les fonctions sauf celles d'Entreprise (le 101e élément est refusé ; au
   retour en Gratuite, les éléments activés après les 100 premiers sont suspendus, configuration gardée). Une licence
   **Pro** lève la limite (palier) et ouvre le support ; une licence **Entreprise** ajoute les filiales (administration
   déléguée, quotas, relève des collecteurs, § 4.4 et § 6.9), Jira Service Management et la page de statut (widget
   *Statut des services*) ; ces fonctions portent la mention **Entreprise** dans l'interface. Le palier d'une licence
   (nombre d'éléments supervisés) n'arrête jamais la supervision : un dépassement est seulement signalé sur la page
   Licence. Licence expirée (après la période de grâce) ou retirée : retour à l'édition Gratuite. Pour superviser plus
   de 100 éléments ou essayer les fonctions Entreprise pendant le PoC :
   - copiez l'**identifiant de l'installation** affiché sur la page ;
   - demandez une licence sur https://adekio.fr/contact (ou à contact@adekio.fr) en indiquant cet identifiant :
     la licence est liée à ce serveur ;
   - collez le jeton reçu (`eyJ…`) dans *Installer une licence*. Vérification hors ligne, sans redémarrage.

4. **Langue et thème** : Paramètres > **Apparence** (français / anglais / espagnol, clair / sombre, page d'accueil
   globe ou carte) ; le thème se bascule aussi depuis l'en-tête. Les préférences suivent le compte d'un poste à l'autre.
   Les pages se mettent à jour seules toutes les 30 s (*Actualisation automatique* : 30 s, 1 min, 5 min ou désactivée ;
   pas pendant une saisie ni dans une fenêtre ouverte) ; le bouton ⟳ de l'en-tête actualise tout de suite et montre les
   secondes avant la prochaine actualisation (le compte repart à chaque changement de page ou d'onglet).
   Les e-mails de notification (Paramètres > Notifications > *Serveur de messagerie* > *Langue des messages*) et les
   rapports planifiés (PDF, CSV, texte) existent aussi en espagnol ; en français et en espagnol, les CSV utilisent le
   point-virgule et la virgule décimale (ouverture directe dans Excel).

---

## 4. Organiser : entités, sites, comptes

Tout se fait dans **Paramètres > Organisation**, sans script ni base de données.

### 4.1 Les entités (à qui appartiennent les éléments, qui les voit)

Onglet **Entités** > *Nouvelle entité*. Elles forment un arbre sous la racine « Organisation » : par exemple
`Groupe Exemple` > `Siège`, `Usine Lyon`, `Clinique Nord`. Chaque élément appartient à une entité, et les droits des
comptes s'appliquent par entité (avec ou sans ses sous-entités). Un infogéreur crée une entité par client.

### 4.2 Les lieux : créer « Datacenter Paris »

Onglet **Lieux** > *Nouveau lieu* :

1. **Niveau** : *Site* (les niveaux vont de la région à la baie : Région, Pays, Ville, Site, Bâtiment, Étage, Salle, Baie).
2. **Nom** : `Datacenter Paris`.
3. **Entité propriétaire** : l'entité qui l'utilise ; cochez *Visible des sous-entités* pour un site partagé.
4. **Pays** et **Adresse**.
5. **Position sur la carte** : tapez l'adresse (par exemple « 10 rue de la Paix Paris ») dans *Rechercher une adresse,
   une ville…* et choisissez-la : l'adresse, le pays et la position se remplissent, la carte se centre sur la rue.
   Vous pouvez aussi cliquer sur la carte ou déplacer le repère. Sans accès Internet, la recherche propose les villes
   embarquées. Sans position, le site n'apparaît ni sur la carte ni sur le globe (un bandeau le signale).
   Dans l'onglet **Lieux**, l'arbre est groupé par continent puis par pays et se déplie à la demande.
6. Enregistrez. Ajoutez ensuite dedans, avec *Ajouter un lieu dans « Datacenter Paris »* : `Salle serveurs`,
   puis `Baie A01`…

Le site apparaît aussitôt sur la carte et le globe dès qu'il contient des éléments. La découverte range d'elle-même
les équipements dans le lieu dont le nom est leur `sysLocation` SNMP, leur centre de données vSphere ou leur région
cloud : nommer les sites comme sur le terrain fait gagner beaucoup de temps.

### 4.3 Comptes, rôles et annuaire

**Paramètres > Utilisateurs** :

- **Comptes** > *Nouveau compte* : identifiant, nom, e-mail, et *Ajouter un droit* = un rôle sur une entité
  (± sous-entités), éventuellement limité à des lieux. Rôles livrés : **Administrateur**, **Technicien**, **Opérateur**,
  **Lecteur**. Un mot de passe provisoire est affiché une fois, à changer à la première connexion.
- **Groupes** > *Nouveau groupe* : des droits (rôle + entité, éventuellement limités à une ou plusieurs régions ou sites)
  donnés à ses membres, ajoutés à la main ou venus d'un groupe d'annuaire (ci-dessous) ; un compte cumule ses droits et
  ceux de ses groupes.
- **Rôles** > *Nouveau rôle* : un nom libre et une **grille** : chaque domaine est réglé sur *Aucun accès* (croix),
  *Lecture* (livre) ou *Écriture* (crayon) ; écrire un domaine permet aussi de le lire.
  - *Inventaire* : éléments, lieux et relations ; entités ; contrats et fournisseurs ; adresses IP ;
  - *Supervision* : supervision des éléments, alertes et incidents (*Acquitter*), maintenance — ces trois lignes se
    lisent avec les éléments : un élément affiché montre toujours son état ; écrans ; événements et logs (*Règles*) ;
    rapports (*Envois planifiés*) ; configurations réseau ;
  - *Administration* : profils, règles, scripts et MIB ; identifiants ; découverte ; collecteurs et agents ;
    notifications et astreinte ;
  - *Plateforme* : utilisateurs, rôles et audit ; paramètres de la plateforme ; licence (droits « globaux » : ils ne
    valent que donnés sur la racine avec ses sous-entités).

  Un domaine sur *Aucun accès* disparaît des menus et le serveur refuse ses pages et son API. Exceptions : les profils
  de supervision restent visibles de qui voit les éléments (ils figurent sur chaque fiche) ; la liste des identifiants et
  celle des collecteurs restent lisibles de qui doit en choisir un (supervision d'un élément, tâche de découverte,
  sauvegarde) ; l'état de la licence (pour le bandeau d'expiration) reste visible de tous, son contenu exige la lecture.

  Exemple : un rôle *Découverte* (consulter + gérer la découverte) lance les découvertes de son entité sans pouvoir
  créer ni modifier d'identifiant. *Dupliquer* part d'un rôle existant.
- **Annuaires** : *Nouvel annuaire* > *Annuaire LDAP / Active Directory* (préréglage AD : serveur `ldaps://dc01…`,
  compte de service : nom distinctif, `compte@domaine` ou `DOMAINE\compte`, base de recherche) ou *Fournisseur OpenID
  Connect* (Entra ID, Keycloak). Les droits viennent des **groupes** (onglet *Groupes*, ci-dessus) liés à l'annuaire ; la fiche de l'annuaire les liste. Bouton **Tester** pour
  voir les groupes lus et les groupes Adekio obtenus. Les comptes AD sont créés à leur première connexion. Gardez le
  compte local `admin` comme secours. Okta : préréglage *Okta* (émetteur `https://<organisation>.okta.com/oauth2/default`,
  portée `groups`). Un groupe lié au groupe d'annuaire `*` prend **tous** les comptes de l'annuaire (profil par
  défaut, même sans groupe). Depuis la version qui apporte les groupes, les anciennes « correspondances » d'un annuaire
  sont devenues des groupes (nommés d'après le groupe AD, ou d'après l'annuaire pour `*`). Un nom simple (CN) ne vaut
  que pour les groupes situés sous la **base des groupes** de l'annuaire quand elle est renseignée (renseignez-la : sinon
  un groupe du même nom dans une autre OU donne les mêmes droits). Un lien vers **tout annuaire** n'accepte qu'un nom
  distinctif LDAP complet (`CN=…,OU=…,DC=…`) ; un lien plus ancien qui ne l'est pas est signalé « ignoré » dans l'onglet
  *Groupes* : choisissez l'annuaire. Un compte d'annuaire sans aucun droit reçoit « identifiant ou mot de passe
  incorrect » (rien n'indique que son mot de passe est bon).
  **Synchronisation** (annuaire LDAP, réglage *Synchronisation des comptes* : toutes les 1, 4, 12 ou 24 heures, ou
  bouton **Synchroniser**) : chaque compte venu de l'annuaire est relu avec le compte de service. Un compte que l'annuaire
  ne connaît plus (supprimé, désactivé : le filtre AD livré écarte les comptes désactivés ; un filtre saisi à la main
  doit garder `(!(userAccountControl:1.2.840.113556.1.4.803:=2))`, sinon un compte désactivé reste actif ; ou sorti de la
  base) est
  **désactivé** dans Adekio, ses sessions et ses jetons d'API prennent fin aussitôt ; il est réactivé s'il revient, sauf
  si un administrateur l'a désactivé lui-même. Nom,
  e-mail et groupes suivent l'annuaire. Rien n'est désactivé si l'annuaire ne répond pas ou si la moitié de ses comptes
  disparaissaient d'un coup (base ou filtre modifié par erreur) : la fiche de l'annuaire affiche alors la raison. Un
  fournisseur OpenID Connect ou SAML ne s'interroge pas : ses comptes sont vérifiés à leur connexion.
- **SAML 2.0** (ADFS, Entra ID, Okta, Keycloak) : *Nouvel annuaire* > *Fournisseur SAML 2.0*, adresse des métadonnées
  du fournisseur (ADFS : `https://<adfs>/FederationMetadata/2007-06/FederationMetadata.xml`, relue chaque jour) ou le
  document collé, adresse de retour `https://<adresse d'Adekio>/api/v1/auth/saml/acs`. Après l'enregistrement, la fiche
  donne l'identifiant d'Adekio et l'adresse de ses métadonnées (`/api/v1/auth/saml/<n°>/metadata`) : dans ADFS,
  *Ajouter une approbation de partie de confiance* > importer ces métadonnées, puis des règles de revendication :
  NameID persistant (ou UPN, nommé dans *Attribut de l'identifiant*) et groupes en *Rôle* (préréglage ADFS). Le
  fournisseur doit signer ses réponses ou ses assertions, sans les chiffrer ni exiger de demandes signées (Keycloak :
  *Client signature required* désactivé). **Tester** lit les métadonnées (adresse de connexion, expiration des
  certificats). Une connexion lancée depuis le portail du fournisseur est refusée ; la déconnexion reste locale.
- **Blocage après des échecs** : après plusieurs mots de passe faux, un compte est bloqué quelques minutes, sans que le
  message le dise (même réponse qu'un mot de passe faux) ; l'adresse de sa dernière connexion réussie n'est pas bloquée,
  pour qu'un tiers ne puisse pas empêcher son titulaire d'entrer. Les jetons d'API se créent depuis une session ouverte
  (pas avec un autre jeton) ; de même, le profil, le mot de passe, la double authentification et les clés d'accès ne se
  changent pas avec un jeton. Une réinitialisation du mot de passe ou de la double authentification par un administrateur
  ferme les sessions du compte, révoque ses jetons et retire ses clés d'accès.
- **Jetons limités et comptes de service** : un jeton peut être limité à la *Lecture seule*, à des droits choisis (grille
  des rôles) et à une entité ; il n'a jamais plus de droits que son compte. Un **compte de service** (*Nouveau compte* >
  *Compte de service*) n'a ni mot de passe ni connexion : ses droits viennent de ses rôles et groupes, ses jetons se
  créent dans sa fiche par un administrateur des comptes ; le désactiver arrête tous ses jetons.
- **Double authentification** : chacun l'active dans *Mon compte* (QR code à scanner avec Microsoft Authenticator,
  Google Authenticator, FreeOTP…, puis un premier code ; 10 codes de secours à garder). Sur l'onglet *Rôles*, l'interrupteur
  **Double authentification obligatoire** l'impose aux comptes locaux du rôle (Administrateur compris) : ils la configurent
  à leur prochaine connexion avant d'accéder à Adekio. Téléphone perdu : *Comptes* > menu du compte > *Retirer la double
  authentification* (retire aussi les clés d'accès). Les comptes d'annuaire utilisent celle de leur fournisseur d'identité.
- **Clés d'accès (passkeys) et clés de sécurité** (comptes locaux) : *Mon compte* > *Clés d'accès* > *Ajouter une clé* (le mot de passe
  du compte est demandé) : une clé d'accès du téléphone ou de l'ordinateur (Windows Hello, Touch ID, gestionnaire de mots de passe) ou une clé
  USB / NFC (YubiKey…). Une clé sert de **second facteur** après le mot de passe (*Utiliser une clé d'accès*), et de
  **connexion sans mot de passe** (*Se connecter avec une clé d'accès*) quand elle vérifie le code PIN, l'empreinte ou le
  visage. Elle satisfait la double authentification obligatoire d'un rôle ; la première clé donne 10 codes de secours.
  Une clé est liée à l'adresse du serveur (son nom d'hôte) : enregistrez-la depuis l'adresse habituelle, en **HTTPS**
  (seul `localhost` s'en passe).

Démonstration du cloisonnement : un technicien limité à « Clinique Nord » ne voit que ses éléments, sites et alertes.

### 4.4 Filiales : administration déléguée et quotas (édition Entreprise)

Sans licence Entreprise, un rôle donné sur une **sous-entité** perd les droits d'administration de la supervision
(*Administrer la supervision*, identifiants, découverte, collecteurs et agents, notifications, en lecture comme en
écriture) : seuls les comptes qui ont ces droits sur la racine administrent la supervision ; les droits d'inventaire,
de supervision des éléments et d'acquittement restent. Les quotas affichés ne s'appliquent pas.

Une filiale qui a son propre service informatique administre sa supervision sans voir celle des autres :

1. **Paramètres > Utilisateurs > Rôles** > *Nouveau rôle* `Administrateur de filiale` : *Consulter*, *Modifier
   l’inventaire*, *Configurer la supervision*, *Administrer la supervision*, *Gérer les identifiants*, *Gérer la
   découverte*, *Gérer les collecteurs et les agents*, *Gérer les notifications et l’astreinte* (et *Acquitter les
   alertes*) ; décochez ce que la filiale ne doit pas faire elle-même.
2. Donnez ce rôle aux comptes (ou au groupe AD) de la filiale **sur son entité, avec ses sous-entités**.
3. Ses administrateurs créent alors, dans leur entité : profils et identifiants (**Paramètres > Supervision**, champ
   *Entité propriétaire*), tâches de découverte, collecteurs, jetons d'agent, canaux et règles de notification,
   identifiants par défaut. Ils utilisent aussi ce que la racine partage (profils livrés, identifiants communs). Un
   identifiant d'une filiale ne peut servir à aucune autre : son secret ne sort pas de son entité. Un identifiant partagé
   par une entité au-dessus ne sert qu'à l'**adresse propre** des éléments (leur IP ou leur FQDN) : pour une autre adresse
   saisie (capteur, « Tester maintenant », lecture SNMP) ou dans une tâche de découverte, il faut lire les identifiants
   de l'entité qui le possède, sinon utiliser un identifiant de la filiale.
4. Restent aux administrateurs de **toute** la plateforme (droit sur la racine avec ses sous-entités) : scripts, MIB,
   règles automatiques, réception des traps / syslog et leurs règles, serveur de messagerie, historique des envois,
   rapports planifiés.

**Quotas** : **Paramètres > Licence** > *Éléments supervisés par entité* montre ce que chaque entité supervise (avec
ses sous-entités). Un administrateur de la licence y fixe un **quota** : au-delà, l'activation de la supervision est
refusée dans cette entité. Un compte de filiale ne voit que ses propres
chiffres.

**Plusieurs sites ou filiales** : un seul serveur Adekio central, une entité par filiale et un **collecteur**
(§ 6.9) par site ou réseau isolé suffisent ; la vue consolidée est celle du serveur
central (carte, globe, alertes, écrans), filtrée pour chaque filiale par ses droits.

---

## 5. Remplir l'inventaire

Six sources, combinables sans doublon : Adekio rapproche les éléments par n° de série, UUID, adresse MAC, FQDN, et
une valeur saisie à la main n'est jamais écrasée par une source automatique.

### 5.1 À la main

**Nouvel élément** (menu de gauche) : entité, classe (Serveur, Commutateur, Routeur, Pare-feu, Borne Wi-Fi,
Imprimante, Onduleur, Dispositif biomédical, Automate industriel, Machine virtuelle, Application, Service métier…),
nom, lieu, fabricant, modèle, n° de série, adresse IP… puis les champs propres à la classe. Sur la fiche : onglets
*Détails*, *Supervision*, *Logiciels*, *Relations* (*Ajouter une relation* : connecté à, s'exécute sur, dépend de,
licence attribuée à, membre de ; vues *Graphe* et *Impact* : ce qui tombe si l'élément tombe) et *Historique* (chaque
modification, par qui). *Étiqueter*, sous le nom : étiquettes libres (projet, contrat, criticité…), créées à la volée.

**Dupliquer** (en haut de la fiche) : nom et adresse IP de la copie, qui reprend la classe, les attributs, les champs
personnalisés, les étiquettes, l'entité, le lieu et la supervision (capteurs, seuils, intervalles ; un capteur qui
sondait l'adresse de l'original sonde celle de la copie). Ni n° de série, ni n° d'inventaire, ni nom DNS, ni
historique, interfaces ou relations. La copie compte comme un élément supervisé de plus (limite de l'édition Gratuite,
quota de l'entité) : refusée, rien n'est créé. Pratique pour ajouter le dixième serveur d'un même modèle.

**Inventaire** : filtres (classe, cycle de vie, état, étiquettes), **Grouper par** (classe, fabricant, emplacement,
entité, état, étiquette : un groupe cliqué filtre la liste), logos des fabricants. Cases à cocher (Maj + clic pour une
plage, « tous les résultats » jusqu'à 1 000) puis **Actions** : changer l'emplacement, l'entité ou le cycle de vie,
ajouter ou retirer des étiquettes, activer ou désactiver la supervision, supprimer.

**Corbeille** (bouton de l'inventaire) : un élément supprimé y passe avec son historique, ses relations et sa
supervision (*Annuler*, dans le message qui suit la suppression, le remet aussitôt). Depuis la corbeille : **Restaurer**
(l'élément revient tel qu'il était, supervision comprise) ou **Supprimer définitivement** (un élément, une sélection, ou
*Vider la corbeille* : historique, relations, interfaces, logiciels, documents, supervision et configurations
sauvegardées sont effacés ; un appareil retrouvé ensuite par une découverte devient un nouvel élément). Un lieu qui ne
contient plus que des éléments de la corbeille se supprime directement (ils perdent leur emplacement) ; une entité ou
une classe, seulement une fois ses éléments de la corbeille supprimés définitivement. Une découverte qui retrouve un
élément de la corbeille le restaure.

**Paramètres > Référentiel** : **champs personnalisés** (n° de marché, responsable métier, fin de support… pour une
classe ou toutes ; ils apparaissent dans les formulaires, la fiche, l'import et l'export), **classes** propres au
métier du client, étiquettes, et **fabricants** : plus de 60 logos sont connus d'office, les autres s'ajoutent avec
leur logo et leurs graphies (« Hewlett Packard Enterprise », « HPE »…).

### 5.2 Import d'un fichier Excel (CSV)

**Inventaire > Importer** : déposez un CSV (ancien outil, export Adekio, ou Excel : *Fichier > Enregistrer sous* >
« CSV UTF-8 », qui garde tous les alphabets ; « Texte Unicode » et « CSV séparateur point-virgule » sont lus aussi).
Les colonnes sont reconnues d'après leur nom (français ou anglais), la correspondance se corrige à la main,
puis une **simulation** montre ce qui sera créé, mis à jour ou refusé (et pourquoi) avant l'import. Exemple :

```csv
Nom;Type;Entité;Lieu;Fabricant;Modèle;N° de série;Adresse IP;Statut
srv-ad-01;Serveur;Siège;Datacenter Paris;Dell;PowerEdge R650;7XJ2K93;10.0.10.11;En service
sw-core-01;Commutateur;Siège;Datacenter Paris;Cisco;C9300-48P;FOC2211X0AB;10.0.0.2;En service
```

Entité et lieu : leur nom, ou leur chemin complet depuis la racine (`Organisation / Groupe Exemple / Siège`) quand
deux portent le même nom. Réimporter le même fichier ne crée rien. **Inventaire > Exporter**
donne le même format : exporter, compléter dans Excel, réimporter. Un texte qui commence par `=`, `+`, `-` ou `@` est
précédé d'une apostrophe dans les exports (Excel ne l'exécute pas comme une formule) ; l'import la retire.

### 5.3 Découverte SNMP du réseau

1. **Paramètres > Supervision** > onglet **Identifiants** > *Nouvel identifiant* : *SNMP v2c* (communauté) ou
   *SNMP v3* (utilisateur, authentification, chiffrement). Les secrets sont chiffrés en base.
2. **Paramètres > Découverte** > *Tester une adresse* : une adresse IP et l'identifiant → ce qu'Adekio lit (classe,
   modèle, n° de série, voisins LLDP/CDP). Idéal pour valider les ACL SNMP avant de balayer.
3. *Nouvelle tâche* > **SNMP (plages d'adresses)** : plages (`10.0.0.0/24`, `10.0.1.10-10.0.1.40`), identifiants
   (essayés dans l'ordre), entité et lieu par défaut, fréquence (à la demande, ou toutes les heures, 6 h, 12 h, 24 h,
   7 jours), et **Superviser les équipements trouvés** (dans la limite de l'édition Gratuite et du quota de leur entité, en édition Entreprise).
4. **Lancer**, suivre la progression, puis *Voir le résultat* : créés, mis à jour, doublons évités, liaisons
   (les voisins LLDP/CDP deviennent des relations « connecté à », visibles dans le graphe des relations de la fiche).

> **Pas d'équipement réseau pour le PoC ?** Le simulateur SNMP intégré crée 100 équipements (4 sites, routeurs,
> commutateurs, serveurs, imprimantes, onduleurs, avec leurs voisins), sur la VM même :
> ```sh
> /opt/adekio/bin/adekio demo simulate --first-ip 127.0.1.0 --devices 100   # premier plan ; Ctrl+C pour arrêter
> ```
> Windows : `& "C:\Program Files\Adekio\adekio.exe" demo simulate --first-ip 127.0.1.0 --devices 100`.
> Tâche de découverte : plages `127.0.1.0/24`, `127.0.2.0/24`, `127.0.3.0/24`, `127.0.4.0/24`, **port 1161**,
> identifiant SNMP v2c de communauté `public`.

### 5.4 Postes et serveurs du domaine (Active Directory)

Les postes de travail n'ont en général ni SNMP ni agent, mais l'annuaire Active Directory les connaît tous. Une tâche
**Active Directory** lit les comptes d'ordinateurs du domaine, sans rien installer sur les postes.

1. **Paramètres > Supervision** > onglet **Identifiants** > *Nouvel identifiant* : *Utilisateur et mot de passe* (ou
   *WinRM (Windows)* si un compte du domaine sert déjà à superviser les serveurs). Un simple compte d'utilisateur du
   domaine suffit : lire les ordinateurs n'exige aucun droit particulier. Nom : `svc-adekio@exemple.local`,
   `EXEMPLE\svc-adekio` ou nom distinctif.
2. **Paramètres > Découverte** > *Nouvelle tâche* > **Active Directory (ordinateurs)** :
   - *Contrôleur de domaine* : `ldaps://dc1.exemple.local` (port 636). Son certificat est souvent signé par l'autorité
     de l'entreprise (AD CS) : collez le certificat de cette autorité (PEM) dans *Certificat de confiance*. Sans LDAPS :
     `ldap://dc1.exemple.local` avec **Chiffrer avec STARTTLS**. Sans chiffrement du tout, le mot de passe circule en
     clair, et un domaine qui exige la signature LDAP refuse la connexion.
   - *Base de recherche* (facultatif) : `OU=Postes,DC=exemple,DC=local` pour ne lire qu'une unité d'organisation.
   - *Ignorer les ordinateurs inactifs depuis* : 90 jours par défaut (machines mises au rebut mais restées dans
     l'annuaire ; un compte jamais connecté compte depuis sa création ; 14 jours au moins, l'annuaire n'enregistrant la
     dernière connexion que tous les 9 à 14 jours) ; les comptes désactivés sont toujours ignorés.
   - *Chercher l'adresse IP dans le DNS* : par le serveur Adekio, ou par le collecteur qui exécute la tâche (§ 6.9)
     quand le serveur n'interroge pas le DNS du domaine.
3. **Tester la connexion** : ordinateurs gardés et ignorés, aperçu (classe devinée, système). Puis **Lancer**.

Chaque compte d'ordinateur devient un élément : *Poste de travail* (Windows 10 / 11, macOS), *Serveur* (Windows Server,
contrôleurs de domaine, Linux…) ou *Baie de stockage* (NetApp, Synology, QNAP…), avec son nom, son FQDN, son système, la
description de l'annuaire et son adresse IP. Il est placé dans le lieu qui porte le nom de son unité d'organisation
(`OU=Postes,OU=Paris` → lieu « Postes » s'il existe, sinon « Paris » : l'unité la plus proche d'abord), sinon dans le
lieu par défaut de la tâche. Un ordinateur déjà trouvé par une autre source (un serveur découvert en SNMP, par exemple)
est complété plutôt que créé en double : même FQDN, ou même nom quand ce nom est unique dans l'entité. Un ordinateur
renommé dans l'annuaire garde son élément. *Superviser les serveurs trouvés (ping)* ne supervise que les serveurs :
les postes, souvent éteints, déclencheraient des alertes chaque soir.

Les terminaux mobiles (PDA, téléphones) et les équipements hors domaine ne sont pas dans l'annuaire : s'ils sont gérés
par Intune, ajoutez une tâche Intune (§ 5.5) ; sinon, saisissez-les ou importez-les en CSV (§ 5.2).

### 5.5 Appareils gérés par Intune (ordinateurs, téléphones, terminaux)

Si les postes, téléphones et terminaux (PDA) sont inscrits dans Microsoft Intune, une tâche **Intune** les lit par
Microsoft Graph : numéro de série, modèle, fabricant, système, et pour les mobiles IMEI et numéro de téléphone. Rien
n'est installé sur les appareils, et le serveur Adekio n'a pas besoin d'atteindre leur réseau : il lui suffit de joindre
`login.microsoftonline.com` et `graph.microsoft.com` en HTTPS (par le proxy `HTTPS_PROXY` au besoin, ou par un
collecteur, § 6.9).

1. Portail Entra ID > *Inscriptions d'applications* > *Nouvelle inscription* (« Adekio »), puis *Autorisations des API*
   > *Ajouter une autorisation* > *Microsoft Graph* > **Autorisations d'application** >
   `DeviceManagementManagedDevices.Read.All`, et **Accorder le consentement de l'administrateur**. *Certificats et
   secrets* > *Nouveau secret client* : notez sa valeur (affichée une seule fois). Une application déjà créée pour la
   découverte Azure (§ 5.7) peut servir : ajoutez-lui cette autorisation.
2. **Paramètres > Supervision** > onglet **Identifiants** > *Nouvel identifiant* : *Microsoft Azure / Intune*, avec le
   locataire (ID de l'annuaire), l'ID d'application (client) et le secret client.
3. **Paramètres > Découverte** > *Nouvelle tâche* > **Microsoft Intune (appareils gérés)** :
   - *Ignorer les appareils inactifs depuis* : 90 jours par défaut, comptés depuis la dernière synchronisation de
     l'appareil avec Intune (appareils perdus, remplacés, mis au rebut sans être retirés) ; 0 pour les garder tous.
   - *Inclure les appareils personnels* : désactivé par défaut (téléphones et ordinateurs personnels inscrits par leurs
     utilisateurs).
   - *Lieu* : Intune ne connaît pas l'emplacement des appareils ; les nouveaux sont placés dans ce lieu, un élément déjà
     placé garde le sien.
4. **Tester la connexion** : appareils gardés et ignorés, aperçu (classe devinée, système). Puis **Lancer**.

Les téléphones et terminaux Android / iOS deviennent des *Terminaux mobiles (PDA)*, avec leur IMEI et leur numéro ; les
ordinateurs des *Postes de travail* ou des *Ordinateurs portables* (d'après le châssis qu'Intune indique, sinon le
modèle : Latitude, ThinkPad, EliteBook… → portable ; OptiPlex, ThinkCentre, iMac… → poste fixe) ; les Cloud PC des
*Machines virtuelles*. Un ordinateur déjà trouvé par une tâche Active Directory (§ 5.4) ou par SNMP est **complété**,
pas créé en double (même numéro de série, ou même nom quand ce nom est unique dans l'entité) : il gagne son numéro de
série, son modèle et son fabricant, et passe de *Poste de travail* à *Ordinateur portable* si Intune le sait (sauf
classe choisie à la main). Le système décrit par l'annuaire reste celui affiché. Un appareil inscrit plusieurs fois
(réinitialisé puis réinscrit) ne compte qu'une fois : son inscription la plus récente. Ne sont pas lus : les adresses
MAC (aléatoires en Wi-Fi, partagées par les stations d'accueil), les adresses IP et l'utilisateur principal (son nom
figure dans la description des éléments créés). Rien n'est supervisé : postes et téléphones, souvent éteints ou hors du
réseau, déclencheraient des alertes.

### 5.6 Balayage IP (imprimantes, caméras, terminaux…)

Ce qui n'a ni SNMP, ni compte dans l'annuaire, ni inscription Intune (imprimantes, caméras, téléphones IP, automates,
bornes, badgeuses…) se trouve par un **balayage IP** : chaque adresse des plages reçoit un ping et quelques connexions
TCP ; celles qui répondent sont reconnues d'après leurs ports ouverts, leur nom et leur page d'accueil web. Aucun
identifiant, aucun agent.

1. **Paramètres > Découverte** > *Nouvelle tâche* > **Balayage IP (tous les appareils)** :
   - *Plages d'adresses* : comme une tâche SNMP (`10.0.0.0/24`, `10.0.1.10-40`).
   - *Ports TCP* : 18 ports par défaut, choisis pour dire le type d'appareil : 9100, 515, 631 (imprimante), 554
     (caméra), 5060 (téléphone IP), 102 et 502 (automate), 3389, 445, 135, 139 (Windows), 22, 23, 21, 80, 443, 8080,
     8443. 64 au plus ; vide : ping seulement.
   - *Envoyer un ping*, *Chercher le nom* (DNS inverse, puis NetBIOS), *Lire la page d'accueil web* (titre, serveur et
     certificat des ports 80, 443, 8080, 8443 : le modèle exact d'une imprimante ou d'une caméra y figure souvent) :
     activés par défaut.
   - *Créer aussi les appareils d'un type inconnu* : désactivé par défaut (voir plus bas).
   - *Exécutée par* : un collecteur du site (§ 6.9) plutôt que le serveur quand le site est sur un autre réseau : un
     pare-feu entre les deux laisse rarement passer ping et ports, et seul un collecteur sur le même réseau lit
     l'**adresse MAC** des appareils (table ARP).
2. **Lancer**, puis *Voir le résultat* : chaque adresse qui a répondu, ce qu'elle a montré (« ping 2 ms ; TCP 80, 9100 ;
   web 80 : HP Color LaserJet… ») et ce qu'Adekio en a fait.

Un appareil reconnu devient un élément de la bonne classe (*Imprimante*, *Caméra IP*, *Téléphone IP*, *Automate industriel*,
*Onduleur*, *Baie de stockage*, *Pare-feu*, *Borne Wi-Fi*, *Routeur*, *Commutateur*, *Serveur*, *Poste de travail*),
avec son fabricant quand la page web le nomme. Un élément déjà connu est **complété**, pas créé en double : même adresse
MAC, même FQDN, même nom (un poste trouvé dans Active Directory ou Intune), ou enfin même adresse IP, sauf un poste, un
portable ou un terminal d'un autre nom (le DHCP a donné son adresse à un autre appareil). Une adresse portée par
plusieurs éléments n'en modifie aucun (le résultat le signale).

Les appareils qui ne disent pas ce qu'ils sont (téléphones et ordinateurs portables en Wi-Fi, objets connectés) ne
sont **pas créés** par défaut : ils complètent seulement l'élément de même nom ou de même adresse. Les postes et les
téléphones viennent mieux d'Active Directory (§ 5.4) ou d'Intune (§ 5.5), et leur adresse change au gré du DHCP.
*Créer aussi les appareils d'un type inconnu* les crée dans la classe *Autre*, avec leurs ports ouverts et le titre
de leur page web.

*Superviser les équipements trouvés (ping)* supervise ceux qui répondent au ping, sauf les postes, portables,
terminaux et écrans (souvent éteints). Limites : les adresses MAC **aléatoires** (Wi-Fi d'iOS, d'Android et de
Windows) ne servent pas d'identifiant ; un appareil qui ne répond ni au ping ni sur aucun port (pare-feu du poste) reste
invisible ; le nom donné par le DNS inverse peut être périmé.

**Être prévenu d'un nouvel appareil** : une règle de notification avec l'événement *Nouvel élément créé par
une découverte* (§ 6.6) annonce chaque élément qu'une découverte crée (balayage IP, SNMP, plateformes, annuaire, Intune, agents), avec
sa classe, son adresse et la source ; un élément déjà connu n'est pas annoncé. Exemple : « nouveaux équipements du site
de Lyon » (condition *Lieu*) vers l'équipe réseau.

### 5.7 Virtualisation et cloud

Identifiant du bon type dans **Paramètres > Supervision > Identifiants** (*VMware vCenter / ESXi*, *Proxmox VE*,
*Amazon Web Services*, *Microsoft Azure / Intune*), puis **Paramètres > Découverte** > *Nouvelle tâche* > vCenter, Proxmox, EC2
ou Azure : adresse (`https://vcenter.exemple.local`), certificat de l'autorité (PEM) ou *Ne pas vérifier le
certificat* (PoC seulement), régions ou abonnements. **Tester la connexion** affiche le nombre d'hôtes et de VM avant
d'enregistrer. Chaque VM est reliée à son hôte (« s'exécute sur »), et la relation suit les vMotion. Un compte en
lecture seule suffit (vCenter : rôle *Lecture seule* ; Proxmox : jeton d'API avec le rôle *PVEAuditor*).

**Conteneurs** : une tâche **Docker** lit un moteur Docker par son API : `https://hôte:2376` en TLS avec un
identifiant *Docker (certificat client)* (`dockerd --tlsverify`), `http://hôte:2375` sur un réseau de confiance sans
identifiant, ou `unix:///var/run/docker.sock` par un collecteur installé sur la machine (compte du service dans le
groupe `docker`). La machine hôte devient un élément, chaque conteneur un élément de la classe *Conteneur* relié à elle.
Une tâche **Kubernetes** lit un cluster (`https://k8s.exemple.local:6443`) avec un identifiant *Kubernetes (compte de
service)* : le jeton d'un compte de service lié à un ClusterRole en lecture (`get`, `list` sur `nodes`, `namespaces`,
`pods`, `deployments`, `statefulsets`, `daemonsets` ; exemple complet dans le centre d'aide, article *Conteneurs*). Les
nœuds deviennent des serveurs (un nœud qui est aussi une VM de vCenter, Proxmox ou Azure est reconnu par son UUID), les
Deployment, StatefulSet et DaemonSet des conteneurs nommés `espace/nom`.

**Cisco Meraki** : une tâche **Cisco Meraki** lit les équipements d'une organisation du Dashboard (bornes Wi-Fi,
commutateurs, pare-feu, caméras, passerelles cellulaires) avec un identifiant *Jeton* qui contient la clé d'API d'un
administrateur de l'organisation (lecture seule suffit). Le serveur (ou un collecteur) doit joindre `api.meraki.com`
en HTTPS (443). Organisation : son numéro, ou vide si la clé n'en voit qu'une. Un équipement déjà trouvé par SNMP (même
numéro de série ou même MAC) est complété ; le lieu est celui qui porte le nom du réseau Meraki.

**Baies de stockage** : une tâche **NetApp ONTAP** ou **Dell PowerStore** lit le cluster par son API REST (adresse de
gestion du cluster, identifiant *Utilisateur et mot de passe* d'un compte en lecture seule : rôle `readonly` sur ONTAP,
rôle *Opérateur* sur PowerStore). Le cluster devient un élément de la classe *Baie de stockage* (version, modèle,
capacité utile) et chaque contrôleur (ONTAP) ou appliance (PowerStore) un élément **membre** du cluster, avec son numéro
de série. Avec la supervision, le cluster reçoit le capteur de sa baie et les contrôleurs un ping. Voir le centre d'aide,
*Baies de stockage et NAS*.

### 5.8 Agents (postes et serveurs)

**Paramètres > Agents** > onglet **Jetons** > *Nouveau jeton* (entité et lieu des éléments créés). Le jeton est
affiché une fois, avec la configuration à copier :

- **GLPI Agent** (Windows, Linux, macOS : inventaire matériel, système, cartes réseau, logiciels) :
  `server = https://<adekio>:8080/api/v1/agents/glpi`, `user = agent`, `password = <jeton>`. Installateur Windows :
  ```powershell
  msiexec /i GLPI-Agent-1.x-x64.msi /quiet SERVER="https://adekio.poc.local:8080/api/v1/agents/glpi" USER=agent PASSWORD=<jeton> RUNNOW=1
  ```
  (certificat auto-signé : ajoutez `NO_SSL_CHECK=1` pour le PoC.)
- **Telegraf** (métriques : processeur, mémoire, disques…) : sortie `[[outputs.influxdb_v2]]`,
  `urls = ["https://<adekio>:8080"]`, `token = "<jeton>"`, `organization` et `bucket` libres
  (`insecure_skip_verify = true` avec un certificat auto-signé).

L'onglet **Agents** liste les agents vus, leur dernier contact et l'élément associé ; la fiche de l'élément montre ses
logiciels (onglet *Logiciels*). Un jeton ne touche qu'aux éléments de son entité et de ses sous-entités : un inventaire
dont le numéro de série ou l'adresse MAC appartient à un élément d'une autre entité crée un élément à part (conflit noté),
et un agent déjà enregistré par une autre entité est refusé (supprimez-le de l'onglet Agents pour le rattacher ailleurs).
Deux filiales peuvent avoir un hôte Telegraf du même nom : chacune a son agent. Les tâches de découverte suivent la même
règle.

### 5.9 Adresses IP et éléments disparus

Menu **Adresses IP** : *Nouveau sous-réseau* (réseau en notation CIDR, entité, lieu, VLAN, passerelle). Les adresses en
service sont celles des éléments de l'entité (adresse principale et interfaces) : rien à saisir. La fiche d'un sous-réseau
montre ses adresses, les **conflits** (une adresse portée par deux éléments) et les premières adresses libres. Les
*Réseaux à déclarer* regroupent par /24 les adresses d'éléments qu'aucun sous-réseau ne couvre : un clic pré-remplit
la déclaration.

**Paramètres > Référentiel** > onglet **Nettoyage** : un élément qu'aucune source automatique n'a revu depuis 30 jours
(réglable) est signalé comme disparu (filtre « Pas revu depuis » de l'inventaire). *Appliquer chaque jour* le passe
ensuite en « Retiré » ou le supprime ; les liaisons découvertes non confirmées sont retirées. Les éléments saisis à la
main et ceux qui portent l'étiquette de conservation ne sont jamais touchés. *Appliquer maintenant* montre d'abord ce
qui sera fait.

### 5.10 Contrats, fournisseurs et documents

Menu **Contrats** : onglet *Fournisseurs* (contact, site web, partagé avec les sous-entités), puis *Nouveau contrat*
(type, fournisseur, entité, début, fin, reconduction tacite, préavis, rappel en jours, coût). La liste se trie par
échéance (fin moins le préavis) et se filtre par état : *À échéance*, *En cours*, *À venir*, *Échu*. La fiche d'un
contrat liste ses éléments couverts (recherche pour en ajouter ; dans l'inventaire, sélection puis *Actions* > *Ajouter à
un contrat*) et ses documents. Pour être prévenu, cochez l'événement **Échéance d'un contrat** dans une règle de
Paramètres > Notifications (§ 6.6).

Documents : sur la fiche d'un élément (onglet *Contrats et documents*), d'un contrat, d'un fournisseur ou d'un lieu
(Organisation > modifier le lieu), déposez des fichiers (10 Mo au plus, gardés dans la base : sauvegardés avec elle) ou
ajoutez un lien (GED, intranet). *Éléments sans contrat* (en haut de la page Contrats) liste le matériel qu'aucun contrat
en cours ne couvre.

### 5.11 Données de démonstration (facultatif)

Pour montrer le produit « plein » (globe, tableaux de bord) avant d'avoir les données du client :

```sh
sudo /opt/adekio/bin/adekio demo seed --cis 5000 --config /etc/adekio/config.yaml      # Linux
& "C:\Program Files\Adekio\adekio.exe" demo seed --cis 5000 --config "C:\ProgramData\Adekio\config.yaml"   # Windows
```

Le parc fictif (120 sites dans le monde) est rangé sous l'entité « Démo — Groupe Adekio » ; `demo purge` le supprime
entièrement, sans toucher au reste.

---

## 6. Superviser et alerter

### 6.1 Activer la supervision d'un élément

Fiche de l'élément > onglet **Supervision** > *Activer la supervision* :

- **Profil** : *Disponibilité (ICMP)* (ping), *SNMP — système* (disponibilité, processeur, durée de fonctionnement
  et **toutes les interfaces** ; demande un identifiant SNMP), *Site web (HTTP/HTTPS)* (code de réponse, temps de
  réponse, expiration du certificat), *Port TCP*, *Certificat TLS* (expiration, durée de négociation et
  **révocation** : réponse OCSP agrafée par le serveur, sinon répondeur OCSP ou liste de révocation de l'autorité ;
  un certificat révoqué est critique ; option « Vérifier la révocation » à décocher si le serveur ou le collecteur ne
  joint pas l'autorité), ou un profil personnalisé ;
- adresse interrogée (par défaut l'IP ou le FQDN de l'élément ; une URL complète pour un site web) et intervalle
  (60 s par défaut, 10 s au minimum).

Avec le profil SNMP, l'onglet **Interfaces** de la fiche montre l'état, le trafic et les erreurs de chaque port, avec
leurs graphiques. Cocher **Surveillée** sur un port important (lien de cœur, liaison inter-sites) : s'il tombe,
l'élément passe en critique et une alerte « Gi0/1: down » s'ouvre ; les autres ports n'alertent pas. La colonne
**Seuils** donne à un port ses propres seuils d'utilisation, d'erreurs et de rejets (une liaison WAN alerte à 70 %, un
port d'accès jamais), chaque case vide reprenant celle du profil, ou l'**ignore** (un port de sauvegarde toujours plein).

Un élément passe en **critique** après 3 sondages consécutifs sans réponse (2 à 3 minutes à 60 s), et un seuil doit
être franchi 2 fois de suite : pas de fausse alerte sur un paquet perdu.

Les graphiques apparaissent dans l'onglet (1 h à 1 an). La découverte peut activer la supervision d'elle-même
(§ 5.3). L'inventaire est illimité ; la limite de l'édition Gratuite (100) et le palier d'une licence comptent les
éléments supervisés.

**Plusieurs capteurs sur un même élément** : sous la configuration, la carte **Capteurs** liste le capteur principal
(le profil choisi ci-dessus) et *Ajouter un capteur* en ajoute d'autres, chacun avec son profil, son adresse, son
intervalle et son point de sondage : par exemple un serveur web supervisé en ping (principal), en *Port TCP* sur 8443
et en *Site web* sur `https://intranet.poc.local/health`. L'état de l'élément est le **pire de ses capteurs** ; son
alerte unique nomme le capteur en cause (« Portail : connection refused ») et suit le capteur qui l'explique. Un
capteur additionnel se supprime sans toucher aux autres ; l'élément ne compte **qu'une fois** (limite de l'édition Gratuite, palier d'une licence)
(20 capteurs supplémentaires au plus). Les profils « agent » (Telegraf) ne servent qu'au capteur principal.

**Mettre un capteur en pause** : bouton *Mettre en pause* du capteur (fiche, **Supervision** ou **Capteurs**), avec un
commentaire et une durée (1 h à 30 jours, ou jusqu'à la reprise). Le capteur passe en **bleu** : il n'est plus sondé et
n'alerte plus ; les autres capteurs de l'élément continuent. Un élément dont tous les capteurs sont en pause n'a plus
d'état, son alerte se ferme et ce temps ne compte pas dans sa disponibilité. *Reprendre* (ou la fin de la durée) relance
le sondage tout de suite. Depuis **Supervision**, la pause porte sur tous les capteurs de l'élément.

**Sonder maintenant** : un capteur qu'on vient d'ajouter ou de corriger n'attend pas son intervalle. Le bouton
*Sonder maintenant* du capteur l'interroge tout de suite (l'icône tourne jusqu'au résultat), l'icône ⟳ en tête de la
liste des capteurs les interroge tous ; le capteur garde ensuite son rythme habituel. Un capteur sondé par un collecteur
l'est par ce collecteur (s'il est hors ligne : à son prochain créneau). Les capteurs alimentés par l'équipement (agent,
heartbeat) n'ont rien à sonder. Bouton ouvert à ceux qui configurent la supervision ou acquittent les alertes.

**Alertes en cascade** : la carte **Dépendances** indique par quels éléments on atteint celui-ci. *Choisir les parents*
en désigne jusqu'à 5 (le commutateur, le routeur ou le pare-feu placés devant lui ; ceux qui lui sont reliés par
LLDP/CDP sont proposés) ; sans parent choisi, une machine virtuelle dépend de son hôte (relation « s'exécute sur »).
Quand **tous** les parents d'un élément sont en panne, il passe en **inconnu** avec la mention « Injoignable : *parent*
est en panne » : pas d'alerte ni de notification pour lui, seulement pour le parent, et la période est exclue des
rapports de disponibilité. Exception : si un autre capteur de l'élément, sur la même adresse et sondé du même endroit
(serveur ou même collecteur), répond encore, l'élément n'est pas coupé du réseau et sa panne alerte (agent SNMP
arrêté alors que le ping répond). Pour un site entier : sélectionner ses éléments dans l'inventaire, *Actions* > *Choisir
les parents (alertes en cascade)*. Démonstration : couper un commutateur qui a des parents choisis → une seule
alerte, celle du commutateur.

**Serveurs sans agent (Linux par SSH, Windows par WinRM)** : créer un identifiant (**Paramètres > Supervision** >
**Identifiants**) de type *SSH (Linux)* (compte sans privilège, mot de passe ou clé ; clés d'hôte acceptées
facultatives) ou *WinRM (Windows)* (compte du domaine membre de « Utilisateurs de l'Analyseur de performances » et
« Utilisateurs de gestion à distance », ou administrateur local), puis choisir le profil livré **Linux (SSH)** ou
**Windows (WinRM)** dans l'onglet Supervision de l'élément. Côté Windows, WinRM doit être activé
(`winrm quickconfig` : écouteur HTTP 5985, messages chiffrés, ce qu'Adekio sait faire) et le pare-feu ouvert depuis
le serveur ou le collecteur. Mesures : processeur, mémoire, disque le plus plein (Windows) ; plus mémoire d'échange et
charge par processeur (Linux). **Avant de superviser beaucoup de machines Windows**, mesurer le coût sur l'une d'elles
depuis le serveur :

```powershell
$env:ADEKIO_PROBE_PASSWORD = '…'
adekio probe winrm --host srv-app01.chu.local --user 'CHU\svc-adekio' --count 20 --every 10s
# sur la machine surveillée, pendant ce temps :
Get-Counter '\Process(WmiPrvSE*)\% Processor Time','\Process(svchost*)\% Processor Time' -Continuous
```

`adekio probe` sonde exactement comme la supervision (même connexion gardée, mêmes requêtes) et affiche les valeurs
et la durée de chaque sondage ; le premier comprend la connexion et l'authentification.

### 6.2 Profils et seuils

**Paramètres > Supervision** > **Profils** > *Nouveau profil* : protocole (ICMP, SNMP, agent, site web, port TCP,
certificat TLS, Linux par SSH, Windows par WinRM), intervalle, réglages du protocole (codes HTTP attendus, texte attendu dans la page, port, vérification
du certificat…) et *Ajouter une mesure* (OID SNMP, compteur ou jauge, seuils d'avertissement et critique ; **seuils
planchers** pour les valeurs qui baissent, comme les jours avant l'expiration d'un certificat). Exemple : charge d'un onduleur
(`1.3.6.1.2.1.33.1.4.4.1.5.1`), avertissement à 70 %, critique à 90 %. L'onglet **Moteur** montre la charge du
moteur de sondage et l'espace occupé par les mesures.

Chaque mesure a une **évaluation** : *valeur mesurée* (par défaut) ; *variation* (ou *variation en %*) *sur une durée*
(une file qui grossit, un disque qui gagne 10 % en une heure) ; *somme sur une durée* (erreurs comptées à chaque
sondage) ; *volume sur une durée* d'après un débit (plus de 500 Go envoyés en une heure) ; ou *écart au comportement
habituel* : Adekio apprend la valeur de chaque heure de la semaine sur 4 semaines (2 semaines d'historique au moins) et
signale une valeur trop haute, trop basse ou les deux, au-delà d'une tolérance (3 écarts par défaut) ; la plage
habituelle s'affiche en pointillés sur le graphique. Les durées vont jusqu'à 1 440 minutes ; après un redémarrage, une
mesure sur une durée attend une durée entière.

### 6.3 Alertes

Un élément sorti de l'état nominal ouvre une alerte (avertissement ou critique) : menu **Alertes** (compteur rouge).
Les états des sites du globe et de la carte changent en temps réel, sans recharger la page ; seuls les sites en alerte
pulsent (plus vite s'ils sont critiques).

- **Filtres** : état (actives, ouvertes, acquittées, résolues), gravité, source (supervision ou événements), texte
  (nom de l'élément ou message), période (24 h, 7 j, 30 j), et ce que l'inventaire sait de l'élément : **classes**,
  **étiquettes**, **lieu** (avec ses sous-lieux). Ils restent dans l'adresse de la page (à mettre en favori).
- **Services touchés** : sous le message, les services métier qui dépendent de l'élément (classe *Service métier*,
  relations *dépend de*, *s'exécute sur*, *membre de*, et les équipements branchés derrière un commutateur), comme
  l'onglet *Impact* de la fiche. Ils figurent aussi dans les notifications (variable `{services}`).
- **Battement** : la troisième alerte d'un élément en moins d'une heure est marquée *battement* ; elle ne se ferme
  qu'après 10 minutes sans problème. Un élément qui tombe et remonte sans cesse donne ainsi une seule alerte (une
  ouverture et une résolution notifiées) au lieu d'une rafale.
- **Acquitter** : un commentaire (« carte commandée, intervention jeudi ») et une durée (1 h à 30 jours, ou jusqu'à la
  résolution). À la fin de la durée, l'alerte se rouvre si elle est toujours là. **Désacquitter** retire l'acquittement.
  Les deux boutons sont aussi dans **Supervision**, **Capteurs** et sur la fiche ; l'état acquitté y est **encadré** au
  lieu d'être plein, avec qui, jusqu'à quand et pourquoi. L'acquittement vaut pour l'élément entier (une alerte par
  élément).
- **Acquitter plusieurs alertes** : cocher les alertes ouvertes (ou toutes celles affichées), puis *Acquitter les N*.
- **Incidents** : une alerte qui s'ouvre rejoint une alerte encore ouverte depuis moins de 15 minutes sur un élément
  relié (une relation) ou du même site ; deux alertes forment un incident, affiché au-dessus de la liste (titre = le
  site, les éléments, depuis quand). Le crayon donne un titre, la personne qui s'en charge et la référence d'un ticket.
  L'incident se termine avec sa dernière alerte. Les notifications restent envoyées alerte par alerte.

### 6.4 Traps SNMP et syslog

Menu **Événements** > onglet **Réception** : cocher *Recevoir les traps* (port UDP 162, communautés acceptées) et/ou
*Recevoir le syslog* (port UDP 514), puis diriger les équipements vers l'adresse du serveur. Sous Linux, le service
installé a le droit d'utiliser ces ports ; sous Windows, ouvrir les ports UDP dans le pare-feu. *Les collecteurs
reçoivent aussi* : chaque collecteur distant écoute les mêmes ports et transmet les événements de son réseau ; ils ne sont
rattachés qu'aux éléments de l'entité du collecteur (et de ses sous-entités). Un trap SNMPv1 est rattaché à l'adresse qui
l'envoie (le champ *agent-addr*, choisi par l'émetteur, est ignoré). L'onglet indique l'état d'écoute (un port tenu par un
autre programme y est signalé) et les compteurs. Un collecteur le note dans son journal (« address already in use »).
Sous Ubuntu / Debian, le paquet `snmptrapd` tient le port 162 par un socket systemd :
`sudo systemctl disable --now snmptrapd.socket snmptrapd`.

**Traps SNMPv3** : refusés tant qu'aucun utilisateur n'est choisi. Créer l'utilisateur comme un identifiant de
supervision (**Paramètres > Supervision** > **Identifiants** > *SNMP v3* : nom, authentification, chiffrement), puis le
cocher dans *Utilisateurs SNMPv3 acceptés* (20 au plus). Le trap doit porter le niveau de sécurité de l'identifiant
(un trap non signé ou non chiffré pour un utilisateur qui l'exige est refusé, comme un mauvais mot de passe ou un
utilisateur inconnu : compteur *refusés*). Sur l'équipement : même utilisateur, mêmes protocoles et mots de passe,
traps SNMPv3 vers l'adresse du serveur ; aucun identifiant de moteur (engine ID) n'est à saisir dans Adekio : celui de
l'équipement, porté par le trap, sert au calcul des clés. Les **informs SNMPv3** ne sont
pas pris en charge (refusés : ils exigent un identifiant de moteur propre au récepteur) ; envoyer des traps. Avec
*Les collecteurs reçoivent aussi*, les utilisateurs choisis sont envoyés aux collecteurs (comme les identifiants de
supervision) ; un collecteur d'une version antérieure continue de refuser les traps SNMPv3. Un mot de passe modifié
dans l'identifiant est pris dans la minute.

**Syslog en TCP et chiffré** : *Aussi en TCP sur le même port* ajoute l'écoute TCP du port syslog (RFC 6587 : une
longueur avant chaque message, ou un message par ligne, reconnus d'eux-mêmes ; rsyslog `@@serveur:514`, syslog-ng
`network(transport("tcp"))`) ; les collecteurs la reprennent. *Recevoir le syslog chiffré (TLS, RFC 5425)* ouvre un
port TLS (6514 par défaut) avec le **certificat HTTPS du serveur** : `server.tls.cert_file` et `key_file` doivent être
réglés (sinon l'enregistrement est refusé) ; le certificat est relu à chaque connexion (un renouvellement est pris sans
redémarrage). Le TLS est reçu par le serveur seulement (les collecteurs n'ont pas de certificat). Ouvrir les ports TCP
dans le pare-feu sous Windows. Une connexion muette depuis 1 h est fermée ; 1 000 connexions au plus.

**Renvoi vers un SIEM** (même onglet, cadre *Renvoi vers un SIEM*) : le serveur renvoie en syslog les événements gardés
par les règles (traps, syslog, API ; pas ceux qu'une règle ignore) et les changements des alertes (ouverture,
aggravation, acquittement, résolution) vers 5 destinations au plus : adresse `hôte:port`, transport UDP, TCP ou TLS
(RFC 6587, une longueur avant chaque message), format **RFC 5424** (données structurées `adekio@32473` : élément,
entité, règle, alerte), **CEF** (Common Event Format, en-tête `CEF:0|Adekio|Adekio|…`) ou **JSON** (un objet après
l'en-tête RFC 5424), gravité minimale (alertes : critique = 2, avertissement = 4, autres = 5), événements et / ou
alertes. En TLS, le certificat est vérifié par les autorités du système, ou celles collées dans le champ, sauf si
*Ne pas vérifier le certificat* est coché. *Envoyer un message de test* ouvre une connexion et envoie un message
(UDP : aucun accusé, vérifier dans le SIEM). L'état de chaque destination (connectée, envoyés, en attente, perdus,
dernière erreur) s'affiche sous elle. Une destination lente ou injoignable ne retarde jamais la réception : jusqu'à
5 000 messages attendent en mémoire, les suivants sont perdus (comptés), et un message refusé trois fois est
abandonné ; nouvelle connexion après 1 s, puis jusqu'à 1 min. Le renvoi part du serveur (les événements reçus par
les collecteurs y passent aussi).

L'onglet **Journal** liste les événements des éléments visibles (filtres : type, gravité, texte ; une source sans
élément connu n'est visible que des administrateurs). L'onglet **Règles** les transforme : la première règle qui
correspond décide. Exemples : *Ignorer* le syslog de gravité « Info et plus grave » contenant « DHCP » ; *Ouvrir une
alerte critique* sur « changed state to down », levée par « changed state to up » ; alerte d'avertissement sur le trap
`1.3.6.1.6.3.1.1.5.5` (échec d'authentification), levée après 30 minutes de calme. Ces alertes apparaissent dans
**Alertes** et déclenchent les notifications comme les autres. La fiche d'un élément montre ses derniers événements.

Le **déclenchement** d'une règle d'alerte : *à chaque événement* ; *au-delà d'un nombre d'événements* (5 « Failed
password » du même élément en 10 minutes ; en dessous, simplement journalisés) ; ou *en l'absence d'un événement
attendu* (aucun « backup completed » du serveur de sauvegarde pendant 1 440 minutes ; l'alerte se lève à l'arrivée du
message ; le décompte repart au démarrage du serveur et à la modification de la règle). Une règle peut être limitée à
un **élément** (obligatoire pour une absence).

**Compteurs d'événements** : chaque minute, les événements de chaque élément sont comptés dans la base de mesures (pas
dans le SGBD) : `events.total` (tous, ignorés compris), `events.warning`, `events.error` (gravité erreur ou pire) et
`events.rule{rule=ID}` pour chaque règle qui a pris un événement de l'élément. Ces séries s'affichent sur la fiche
(onglet *Supervision*, section *Autres séries*), sur les écrans et par l'API des mesures ; elles restent à zéro un jour
après le dernier événement, puis s'arrêtent. Une alerte sur un nombre d'événements passe par une règle *au-delà d'un
nombre d'événements* (pas de seuil de capteur sur ces séries).

Le journal est gardé **hors de la base** (logs centralisés) : un fichier par jour dans `logs/` à côté des métriques,
écrit toutes les 5 secondes par blocs compressés ; la conservation de l'onglet Réception supprime les jours entiers. Au-dessus
de la liste, un **histogramme** montre le nombre d'événements par demi-heure sur 24 h avec les mêmes filtres. La base ne
garde que les événements qui ont déclenché une alerte. Mesuré : ~42 octets par message de commutateur ou de pare-feu
(compressé, blocs de 1 000) : 1 000 messages par seconde font ~3,6 Go par jour.

Recherche du journal : des mots (tous présents), une `"phrase exacte"`, `-mot` (absent), et `champ:valeur`. Les champs
sont lus dans le message au moment de la recherche : paires `clé=valeur` des pare-feu (FortiGate, Stormshield… :
`srcip:10.1.2.3 action:deny`), code d'un message Cisco (`code:LINK-3-UPDOWN`), et `source`, `app`, `kind`. Le panneau
**Valeurs fréquentes** compte les valeurs d'un champ sur 24 h ; un clic ajoute le filtre. Les filtres sont dans l'adresse
de la page : **Vues enregistrées** les garde (personnelles ou partagées avec une entité).

Démonstration rapide depuis un poste Linux : `logger -n <serveur> -P 514 -d "Interface Gi0/1 changed state to down"`.

**Événements envoyés par un autre outil ou un script** : `POST /api/v1/device-events/ingest`, avec un jeton d'API
(Mon compte > Jetons d'API, ou un compte de service) qui a le droit **Régler les événements** (`events.write`) sur
l'entité des éléments. Chaque événement nomme son élément par `ci_id`, ou par `host` (nom, FQDN ou adresse principale ;
un nom porté par plusieurs éléments est refusé), avec `severity` (`critical`, `error`, `warning`, `notice` par défaut,
`info`…), `message`, `source` (le nom de l'outil) et `time` (24 h en arrière au plus) ; 500 par appel. Les événements
prennent le type **API** : les règles de type *API* ou *Tous* s'appliquent (alerte, effacement, comptage, absence).
La réponse donne le nombre accepté et, pour chaque refus, sa position et sa raison. Exemple :
`curl -H "Authorization: Bearer adk_…" -H "Content-Type: application/json" -d '{"events":[{"host":"srv-erp",
"severity":"error","source":"sauvegarde","message":"backup failed: disk full"}]}' https://<serveur>/api/v1/device-events/ingest`.

### 6.5 Maintenance

Menu **Maintenance** > *Planifier une maintenance* : un lieu, une entité ou des éléments, une fois ou chaque jour /
semaine / mois à heure fixe. **Chaque mois** : un jour du mois (1 à 31 ; un jour absent d'un mois tombe son dernier
jour) ou le dernier jour, ou bien un rang de jour de la semaine (« 2e mardi », « dernier vendredi », 1er à 4e ou dernier). Pendant la fenêtre, les éléments restent mesurés mais n'ouvrent ni alerte ni notification. Depuis
l'onglet Supervision d'un élément, une maintenance rapide de 1 à 24 h. Une maintenance d'une filiale sur un site partagé
ne concerne que les éléments de la filiale (et de ses sous-entités) ; « avec les sous-entités » demande le droit de
maintenance sur chacune d'elles.

### 6.6 Notifications (e-mail, SMS, push, Slack, Mattermost…)

**Paramètres > Notifications** :

1. **Serveur de messagerie** : relais SMTP du client (adresse, port, sécurité, compte éventuel, expéditeur), langue des
   messages, adresse publique d'Adekio (pour les liens) ; bouton *Envoyer un e-mail de test*. Changer de serveur (adresse,
   port, sécurité) redemande le mot de passe. Les e-mails partent mis
   en page (HTML, avec une partie texte pour les messageries qui l'affichent seule).
   - **Lien « Acquitter » dans les e-mails** (désactivé par défaut, exige l'adresse publique) : un e-mail sur une alerte
     ouverte, envoyé à un **compte** de la plateforme (rôle ou personne d'astreinte, pas une adresse fixe), porte un
     bouton *Acquitter l'alerte*. Il ouvre une page qui montre l'alerte et l'acquitte au nom de ce compte, sans
     connexion, avec un commentaire et une durée facultatifs. Le lien vaut 7 jours ; les droits du compte sont
     vérifiés à l'usage (compte désactivé, droit retiré : refusé) ; le simple fait d'ouvrir le lien (antivirus de
     messagerie) n'acquitte rien ; l'acquittement figure au journal d'audit au nom du compte. Désactiver l'option
     invalide tous les liens déjà envoyés.
2. **Canaux** > *Nouveau canal* : **E-mail** (adresses fixes, et/ou les titulaires d'un rôle sur l'entité de
   l'élément) ou **Webhook** (JSON complet, `{"text": …}` pour Slack, Mattermost, Rocket.Chat, Google Chat, ou
   **Microsoft Teams** : dans Teams, Flux de travail › « Publier dans un canal lorsqu'une requête webhook est reçue »,
   puis coller l'URL ; signature HMAC facultative), **SMS**, **Notification push** ou **Script**. Bouton *Tester*. Changer l'adresse d'un
   canal redemande son secret (clé d'API, jeton, signature).
   - **SMS** : numéros fixes et/ou titulaires d'un rôle qui ont saisi leur **mobile** (*Mon compte*, ou
     *Utilisateurs* par un administrateur ; format international `+33 6 12 34 56 78`), et la personne d'astreinte.
     Envoi par **Twilio** (Account SID, Auth token, expéditeur) ou par une **requête HTTP** décrite champ par champ
     (méthode, adresse, corps formulaire / JSON / texte, en-têtes, texte attendu dans la réponse ; modèles OVHcloud
     http2sms, Brevo, routeur GSM ; valeurs `{to}`, `{to_digits}`, `{to_00}`, `{text}`, `{sender}`, `{secret}`).
     Un numéro ne reçoit qu'un message par envoi ; **SMS par numéro et par heure** (20 par défaut) : au-delà, les
     messages ne partent pas (noté dans l'historique). Texte : 320 caractères au plus.
   - **Notification push** : **ntfy** (serveur `https://ntfy.sh` ou le vôtre, sujet auquel le téléphone s'abonne ;
     sur ntfy.sh les sujets sont publics : nom difficile à deviner), **Gotify** (serveur, jeton d'application) ou
     **Pushover** (clé utilisateur, jeton d'application). Priorité selon la gravité, lien vers la fiche.
   - **Script** (administrateurs de la supervision de toute la plateforme) : un script de la bibliothèque exécuté par
     le serveur, le document JSON du webhook sur son entrée standard, le résumé dans `ADEKIO_SUBJECT`, `ADEKIO_TEXT`,
     `ADEKIO_SEVERITY`, `ADEKIO_ITEM`… ; code de sortie autre que 0 = échec réessayé ; 60 s au plus. Un script utilisé
     par un canal ne se supprime pas.
   - **Texte seul** (e-mail) : sans mise en page HTML, pour une passerelle e-mail → SMS par exemple.
   - **Personnaliser les messages** : objet et texte d'un e-mail, texte d'un webhook `{"text": …}`, écrits avec des
     variables (`{item}`, `{site}`, `{status}`, `{metric}`, `{message}`, `{link}`, `{ack_link}`…, à insérer d'un clic).
     Exemple d'objet : `{status} : {item} ({site})`. Seuls les messages d'un changement d'alerte suivent le modèle ; un
     message groupé garde sa forme habituelle. Champ vide : message standard. *Tester* montre le résultat.
3. **Règles** > *Nouvelle règle* : périmètre (entité ± sous-entités), **éléments concernés** (classes, étiquettes, lieu ;
   facultatif : par exemple « les serveurs et VM étiquetés *prod* du site de Lyon » vers l'équipe système, « les
   commutateurs et pare-feu » vers l'équipe réseau), gravité minimale, événements (ouverture,
   aggravation, résolution, **acquittement** avec son commentaire, **réouverture**, **collecteur injoignable**,
   **échéance d'un contrat**, **objectif de service menacé ou manqué** § 6.7, **nouvel élément créé par une découverte** § 5.6),
   canaux, rappel tant qu'une alerte reste
   ouverte.
   - **Critiques seulement** : un avertissement qui devient critique compte comme une ouverture (après le délai de la
     règle, s'il y en a un). Cocher *Aggravation* l'envoie tout de suite, sans attendre le délai. Un élément déjà
     critique à cause d'un capteur secondaire et qui ne répond plus du tout compte aussi comme une aggravation : nouveau
     message, acquittement levé.
   - **Délai d'envoi** : l'ouverture n'est annoncée qu'après N minutes, et pas du tout si l'alerte est résolue
     entre-temps (micro-coupures filtrées). Acquittée entre-temps, elle attend : elle part si l'acquittement est retiré
     ou arrive à échéance. Rien ne part pendant une maintenance ; les rappels comptent à partir de l'envoi.
   - **Plage horaire** : hors de la plage, la règle n'envoie rien, sauf la fin (résolution, acquittement) d'une alerte
     qu'elle a annoncée dans la plage.
   - **Escalade** : une règle « Équipe réseau, immédiat » et une règle « Responsable, après 30 min » : le responsable
     n'est prévenu que si personne n'a acquitté l'alerte en 30 minutes.
   - **Seulement certains jours et heures** : par exemple une règle « Astreinte » du lundi au dimanche de 18:00 à 08:00
     (fin avant début = la nuit), et une règle « Équipe » du lundi au vendredi de 08:00 à 18:00.
   - **Jours fériés** : avec un calendrier (onglet *Jours fériés*), un jour férié compte comme le **jour de repos** du
     pays, le dimanche le plus souvent (vendredi en Algérie, samedi en Israël) : la règle « Équipe » se tait le
     11 novembre, la règle « Astreinte » qui couvre le dimanche prend le relais toute la journée.
4. **Jours fériés** > *Nouveau calendrier* : choisissez un **pays** (246 pays et territoires, recherche par nom de pays ou
   de région), puis sa **région** si elle a ses propres jours fériés (Alsace-Moselle, Bayern, Genève… : noms dans la
   langue du pays), et/ou ajoutez des jours à la main (pont, fermeture, fête locale). Les dates sont dans le programme, sans
   connexion à Internet, jusqu'en 2040 (la liste prévient quand un pays s'arrête plus tôt) ; celles de la France et de
   ses départements d'outre-mer sont calculées chaque année. Les fêtes fixées par la lune (Aïd, Vesak…) sont
   **estimées** : vérifiez la date annoncée par le pays. La liste montre les douze prochains mois. Un calendrier sert à
   toute la plateforme ; il ne se supprime pas tant qu'une règle l'utilise.

Une panne de site (des centaines d'alertes) donne 2 ou 3 messages récapitulatifs par destinataire, pas des centaines.
**Historique** garde les envois 90 jours. Les messages à envoyer sont gardés en base : un redémarrage du serveur ou
une panne du relais SMTP ne perd rien. Un envoi en échec est retenté après 10 s, 1 min, 5 min et 15 min, puis toutes
les 30 minutes pendant 24 heures ; un bandeau d'*Historique* signale les messages en attente et la dernière erreur.

**Jira Service Management** (édition Entreprise ; sans licence Entreprise, les envois échouent avec un message dans
*Historique*) : dans JSM, *Operations > Integrations* > ajoutez une intégration **API** et copiez sa clé.
Dans Adekio, *Nouveau canal* > *Webhook*, format **Jira Service Management (alertes)**, adresse
`https://api.atlassian.com/jsm/ops/integration` (proposée), **Clé d'API** = la clé copiée. Chaque alerte Adekio devient
une alerte JSM (priorité P1 si critique, P3 sinon), prise en charge quand elle l'est dans Adekio et fermée à sa
résolution ; *Tester* crée puis referme une alerte « adekio-test ».

**Astreinte** (onglet *Astreinte*) : un planning fait tourner ses membres chaque semaine (jour et heure de relève) ou
chaque jour, dans un fuseau horaire ; les changements d'heure sont suivis. *Remplacements* : une autre personne pour
une période (le dernier ajouté l'emporte). Le planning montre qui est d'astreinte et les prochaines relèves, et
s'exporte en **iCal** (agenda Outlook ou téléphone). Dans un canal e-mail, *Personne d'astreinte* = ce planning : chaque
message part aussi vers la personne d'astreinte au moment de l'envoi (*Tester* le vérifie). Pour une escalade, une
seconde règle avec un délai vers un autre canal (responsable). Un planning utilisé par un canal garde au moins un membre
actif : supprimer ou désactiver le compte du dernier est refusé. Si la personne d'astreinte est injoignable (compte
désactivé par l'annuaire, sans adresse ni mobile), l'envoi apparaît en échec dans *Historique*.

### 6.7 Rapports de disponibilité

Menu **Rapports** : disponibilité des éléments supervisés du périmètre sur le mois en cours, le mois dernier, 7 ou 30
jours, ou un mois des douze derniers ; par site, entité ou classe, puis élément par élément (indisponibilité, nombre et
durée des pannes). **Exporter (CSV)** pour Excel, **PDF** (rapport mis en page), **Imprimer** pour une revue de service
(mise en page papier claire). L'historique commence à l'installation de la v1.0. Le temps passé en **maintenance**
(fenêtre ou maintenance d'un élément, § 6.5) n'est compté ni comme disponible ni comme panne : une intervention
planifiée ne dégrade pas le taux (depuis la version avec l'étape 57 ; les maintenances antérieures restent comptées).
De même, depuis la 1.5.1, le temps où le **serveur Adekio était arrêté** (plus de 10 minutes) est « inconnu » et sort du
taux : un élément en panne à l'arrêt n'est plus compté en panne toute la nuit.

**Heures ouvrées** : *Heures comptées* > *Heures ouvrées* : jours, de, à (une fin avant le début
couvre la nuit), fuseau, et un **calendrier de jours fériés** (Paramètres > Notifications > Jours fériés, § 6.6) dont les
jours comptent comme des jours de repos. Seul le temps passé dans ces plages compte : une panne la nuit ou le week-end
n'entame pas la disponibilité, et une panne commencée la veille ne compte qu'à partir de l'ouverture. Le réglage reste
dans l'adresse de la page (à mettre en favori), passe dans le **PDF** et se règle aussi par envoi planifié.

**Objectifs de service** (onglet du même nom ; droit *Rapports : écriture* sur l'entité) :
*Nouvel objectif* > nom, entité, filtre facultatif (classe, lieu, étiquette), **cible** (99,9 %…), **période glissante**
(les 7, 30 ou 90 derniers jours, aujourd'hui compris), fuseau, heures ouvrées facultatives. Le **budget
d'indisponibilité** est le temps de panne que la cible autorise sur le temps mesuré (99,9 % sur 30 jours : 43 min par
élément supervisé en continu). Chaque carte donne la disponibilité, ce qui reste du budget, le nombre de pannes et le
**rythme sur 24 h** (×1 : le budget s'épuise juste à la fin de la période ; ×3 : trois fois plus tôt). L'objectif est
**menacé** sous un quart du budget, **manqué** quand la disponibilité passe sous la cible. Un clic ouvre le détail : le
budget restant jour après jour, l'indisponibilité de chaque jour, les éléments les plus touchés (ceux que le compte
voit). Les chiffres couvrent toute l'entité de l'objectif, comme un rapport planifié. Une règle de notification avec
l'événement **Objectif de service menacé ou manqué** (§ 6.6) prévient au passage d'un état au suivant (vérification
toutes les heures).

**Envois planifiés** (en bas de la page, administrateurs de la supervision) : *Nouvel envoi* > nom, entité (le rapport
ne contient que ses éléments et ceux de ses sous-entités), chaque semaine (jour, heure) ou chaque mois (jour, heure),
fuseau, pièces jointes PDF et/ou CSV, langue, destinataires. Le rapport de la semaine (lundi → dimanche) ou du mois
écoulé part à l'heure dite par le serveur de messagerie de Paramètres > Notifications ; *Envoyer maintenant* pour
essayer. L'état du dernier envoi et la date du prochain s'affichent sur la ligne.

**Classement (Top N)** (même page, même période) : choisissez une **mesure** (`cpu.load`, `disk.used_pct`, `if.in_bps`…,
proposées d'après les profils) : chaque série des éléments supervisés du périmètre, instances comprises (un volume, une
interface, un capteur), est classée par **95e percentile**, moyenne ou maximum des moyennes sur 5 minutes (1 heure
au-delà de 35 jours), avec sa **tendance par jour**. Avec un **seuil** (100 pour un disque), la colonne *Jours avant le
seuil* donne la saturation prévue par la tendance (0 : déjà atteint). Bouton **CSV** pour Excel.

**Historique d'une mesure** : sur la fiche d'un élément, onglet *Supervision*, l'icône de téléchargement d'un graphique
exporte en CSV les points affichés (date UTC, moyenne, minimum, maximum) au pas du graphique. À côté des périodes
(*En direct*, 2 jours, 30 jours, 365 jours), **Dates** choisit début et fin (400 jours au plus, gardés dans l'adresse de
la page) ; sélectionner une plage d'un graphique à la souris, ou **Ctrl + molette**, zoome (valeurs relues au pas de la
nouvelle période) et **Retour** revient en arrière ; **Comparer** trace en pointillé la période précédente de même
durée, ses valeurs dans l'infobulle.

### 6.8 Écrans muraux (salle de supervision, services)

Menu **Écrans** (droit *Gérer les écrans*, donné au profil Administrateur ; il s'ajoute à un autre profil, par exemple
pour le responsable du NOC) : *Nouvel écran* > nom, **entité** (l'écran ne montre que ses éléments), taille (Full HD,
4K, portrait…), thème. L'éditeur s'ouvre :

- **Widgets**, à gauche : cliquez un widget ou glissez-le sur l'écran ; déplacez et redimensionnez-le à la souris
  (grille magnétique, Alt pour placer librement), flèches pour ajuster, Suppr pour retirer, Ctrl+Z / Ctrl+Y,
  Ctrl+S pour enregistrer ;
- **propriétés** à droite : l'élément ou le groupe (lieu, étiquette, classe, entité), la mesure, la période, le style ;
  sans sélection, les réglages de l'écran : couleur ou **image de fond** (plan d'étage, schéma réseau ; PNG, JPEG,
  WebP ou SVG, 4 Mo au plus), rafraîchissement (30 s par défaut) ;
- widgets : état (pastille, tuile ou icône, d'un élément ou d'un groupe), valeur, jauge, courbe, mini-courbe, trafic
  d'un port, disponibilité, liste d'éléments (les pires d'abord), compteurs d'états, **grille des sites**, alertes,
  classement (processeurs les plus chargés…), liaison (trait coloré par l'état d'un élément, à tracer entre deux icônes
  d'un plan), texte, horloge, image. Le même capteur peut figurer plusieurs fois sous des formes différentes.

**Réseau de magasins ou de concessions** : un lieu par magasin, sous un lieu parent (« Magasins Sud »). Puis :

1. une **règle de supervision** par rôle (Paramètres > Supervision > Règles, § 6.12) : étiquette `caisse` ou `tpe`
   (ou une classe personnalisée) → profil ping, classe *Routeur* → SNMP, *Téléphone IP* → ping avec gigue et MOS
   (§ 6.13)… Chaque nouvel élément d'un magasin est supervisé sans réglage ;
2. un **collecteur par magasin** (ou par région) affecté à son lieu, et le choix *Collecteur du site* (§ 6.9) ;
3. un capteur **HTTP / TCP** vers la passerelle de paiement, sondé depuis le magasin (« peut-on encaisser ? ») ;
4. un écran avec le widget **Grille des sites** sur le lieu parent : une tuile par magasin, colorée par le pire état
   de ses éléments, les magasins en panne d'abord. Les tuiles se redimensionnent pour que des centaines de magasins
   tiennent sur un téléviseur ; le survol donne le détail (2 critiques, 1 avertissement…).

**Partager** donne deux adresses qui affichent l'écran seul, en plein écran :

- **adresse privée** (`/screens/<n°>/display`) : connexion exigée, ouverte aux comptes qui voient l'entité de l'écran ;
  les éléments hors de leurs droits restent masqués. Une session d'écran mural reste ouverte tant qu'il affiche (les
  mises à jour la prolongent) mais pas plus de 7 jours (`security.session_max_age`) : il faut alors se reconnecter ;
- **lien public** (`/k/<clé>`, facultatif) : sans compte. À **limiter aux réseaux des écrans** (champ *Réseaux
  autorisés*, par exemple le VLAN des téléviseurs) et éventuellement à une date d'expiration ; *Nouveau lien* coupe
  aussitôt l'ancien. La fenêtre indique le dernier affichage (heure, adresse). Derrière un proxy inverse, déclarez-le dans
  `server.trusted_proxies` (§ 2.D) : sinon l'adresse vue est celle du proxy et il faut restreindre les réseaux sur lui.
  Le lien public montre toute l'entité de l'écran :
  l'activer demande de lire cette entité sans limite de lieu.

**Rotation** : dans l'éditeur, sans sélection, section *Rotation* > *Ajouter un écran* : les écrans choisis (de la même
entité seulement) s'affichent à tour de rôle après celui-ci, chacun pendant la durée réglée (15 s à 10 min), sur
l'adresse privée comme sur le lien public de cet écran, qui suffit pour tout le mur. Des points en bas à droite
indiquent l'écran affiché. Un écran retiré de l'entité ou supprimé sort de la rotation ; un compte qui ne voit pas un des
écrans passe au suivant.

Sur un **Raspberry Pi** (Raspberry Pi OS avec bureau) relié au téléviseur, lancer Chromium en kiosque au démarrage :

```sh
chromium-browser --kiosk --noerrdialogs --disable-infobars --incognito "https://adekio.poc.local:8080/k/<clé>"
```

(dans `~/.config/labwc/autostart` ou `~/.config/lxsession/LXDE-pi/autostart` selon la version ; certificat
auto-signé : l'importer dans le Pi ou ajouter `--ignore-certificate-errors` en PoC seulement). L'écran se met à jour
seul, masque le pointeur, empêche la mise en veille quand le navigateur le permet, se recharge après une mise à jour
d'Adekio et affiche un **bandeau daté** si le serveur ne répond plus (les dernières valeurs restent visibles).

**Page de statut des services métier** : créez un élément de classe *Service métier* par service (« ERP », « Caisses
Lyon »…) et supervisez-le avec un *capteur calculé* qui juge ses membres (§ 6.16), par exemple une mesure
`count("status:critical tag:erp")` avec un seuil critique à 1 (tout membre en panne) ou
`count("status:ok tag:wifi-lyon")` avec un seuil critique bas à 2 (au moins 2 bornes sur N). Puis, dans un écran,
ajoutez le widget **Statut des services (90 jours)** sur ces éléments (un élément, ou un groupe par étiquette, lieu ou
classe *Service métier*) : chaque service affiche son état, sa disponibilité sur 90 jours et une barre par jour (vert :
disponible ; orange : dégradé ou panne courte ; rouge : plus de 1 % d'indisponibilité ; gris : pas de mesure).
Publiez l'écran par son **lien public** (expiration, réseaux autorisés) : c'est la page de statut des utilisateurs. Le
widget *Statut des services* fait partie de l'édition Entreprise (sans licence, il l'indique à la place des données).

### 6.9 Réseaux isolés : les collecteurs

Pour un réseau que le serveur n'atteint pas (biomédical, industriel, DMZ, autre site) : **Paramètres > Collecteurs** >
*Nouveau collecteur* (nom, entité servie). Le jeton et les **commandes d'installation** Windows, Linux et Docker
s'affichent une fois. Sur une machine de ce réseau, avec la même version d'Adekio, lancez `Adekio-Setup-<version>.exe`
(Windows) ou `sudo ./install.sh` (Linux), choisissez le **collecteur distant** et collez l'adresse et le jeton ; ou bien,
sans questions :

```powershell
.\install.ps1 -Collector -ServerUrl "https://adekio.poc.local:8080" -Token "adkc_…" -CaFile .\cert.pem
```

```sh
sudo ./install.sh --collector --server-url https://adekio.poc.local:8080 --token adkc_… --ca-file cert.pem
```

(`-CaFile` / `--ca-file` : le certificat du serveur s'il est auto-signé. Serveur en HTTP : `-AllowHttp` /
`--allow-http`, en connaissance de cause.) Le collecteur n'ouvre **que des connexions sortantes** vers le serveur.
Ensuite :

- tâches de découverte : champ **Exécutée par** (et *Depuis* dans le test d'adresse) ;
- éléments : onglet Supervision, champ **Sondé par**.

**Sonde régionale (un collecteur par site)** : dans la fiche du collecteur, *Site desservi* l'affecte à un lieu (un
site, un bâtiment) et *Machine* le rattache à l'élément de l'inventaire sur lequel il tourne (la fiche de cet élément
le signale). Le choix **Collecteur du site** (proposé par défaut pour une nouvelle supervision ; un nouveau capteur reprend le
choix du principal) confie l'élément au collecteur de son lieu, ou du lieu le plus proche qui le contient (parmi ceux de son
entité ou d'une entité parente), au serveur s'il n'y en a pas ; un élément déplacé vers un autre site change de
collecteur de lui-même. Un collecteur affecté à un site ne peut être supprimé tant qu'il sonde des éléments, ni son
lieu supprimé.

**Plusieurs collecteurs sur un même site** (redondance ; la relève demande l'édition Entreprise, sans elle chaque
élément attend son collecteur) : affectez-les au même lieu. Ils se partagent ses éléments
(chacun en sonde une part) ; quand l'un passe hors ligne, les siens passent aux autres en quelques secondes, et lui
reviennent à son retour. Les autres éléments ne changent pas de collecteur.

S'il se tait plus de 2 minutes, il passe « Hors ligne », ses éléments en « Inconnu », et la règle « collecteur » prévient
l'astreinte.

**Coupure du lien** : le collecteur continue de sonder et garde ses résultats, en mémoire puis sur son disque (dossier
`outbox` de son dossier de données, 1 Go au plus : environ 3 jours pour 3 000 éléments sondés chaque minute, les plus
anciens abandonnés ensuite), même s'il redémarre entre-temps. Au retour du lien, il les envoie dans l'ordre et le serveur
les enregistre à leur heure : les graphiques n'ont pas de trou. Les traps, messages syslog et flux reçus pendant la
coupure restent en mémoire seulement.

### 6.10 Scripts : capteurs personnalisés

Les capteurs **EXE/Script** et **EXE/Script Advanced** de PRTG, et les **plugins Nagios**, tournent **sans
modification** :

1. **Paramètres > Supervision > Scripts > Nouveau script** : déposez le fichier (`.ps1`, `.bat`, `.cmd`, `.vbs`, `.py`,
   `.sh`, `.pl` ou `.exe`, 1 Mio au plus). L'extension choisit l'interpréteur (PowerShell sans profil, `cmd`, `cscript`,
   `python`, `/bin/sh`…). Le format de sortie est reconnu tout seul : `valeur:message` (EXE/Script), XML ou JSON
   `<prtg>` (EXE/Script Advanced : canaux, unités, limites, `<error>`, `<text>`, mode différence), code de sortie et
   *perfdata* de Nagios, ou le JSON d'Adekio (`{"status", "message", "metrics": [{"name", "value", "unit", "warn",
   "crit"}]}`) pour les nouveaux scripts.
2. **Profils > Nouveau profil**, protocole **Script** : le script, ses **arguments** (paramètres des scripts PRTG :
   `%host`, `%device`, `%windowsuser`, `%windowspassword`, `%linuxuser`… ; ou `{host}`, `{user}`, `{password}`), le délai
   (60 s par défaut, 15 min au plus). Les canaux deviennent des séries `script.<canal>` avec leurs limites ; un seuil posé
   dans le profil remplace celui du script.
3. Sur la fiche d'un élément : **Supervision**, profil du script, identifiant **facultatif**. Il est donné au script
   dans ses variables d'environnement, sous les noms de PRTG (`prtg_windowsuser`…) et d'Adekio (`ADEKIO_USER`,
   `ADEKIO_PASSWORD`), plutôt que sur la ligne de commande. **Tester maintenant** lance le script une fois et montre l'état,
   le message et chaque canal, sans rien enregistrer. Un fichier `.bat` ou `.cmd` refuse les arguments contenant un
   caractère interprété par `cmd.exe` (`& | < > ^ % ! " ( )`), y compris après remplacement de `%device` ou `{name}` :
   lisez ces valeurs dans les variables d'environnement.

Le script tourne sur le serveur, ou sur le collecteur qui sonde l'élément : celui-ci le télécharge une fois et le vérifie
par son empreinte SHA-256. `collector.scripts: false` interdit les scripts sur un collecteur. Les scripts s'exécutent avec
le compte du service (`NT SERVICE\Adekio` sous Windows) : donnez-lui les droits dont le script a besoin.

### 6.11 SNMP avancé : MIB, explorateur, états, seuils par port

- **MIB standard livrées** : 370 modules des sources officielles (RFC de l'IETF, registres de l'IANA, Net-SNMP 5.9 :
  SNMPv2-MIB, IF-MIB, HOST-RESOURCES-MIB, ENTITY-MIB, ENTITY-SENSOR-MIB, UPS-MIB, Printer-MIB, BRIDGE-MIB, BGP4-MIB,
  OSPF-MIB, UCD-SNMP-MIB…) sont intégrées : les OID standard sont nommés dès l'installation, sans rien charger. La liste
  est dans **Paramètres > Supervision > MIB > MIB standard**. Un fichier que vous chargez sous le même nom de module
  remplace la version livrée.
- **Paramètres > Supervision > MIB > Charger des MIB** : déposez les fichiers MIB de vos constructeurs (plusieurs à la
  fois ; un module qui en importe un autre attend que celui-ci soit chargé, la liste le signale). Les OID sont alors
  **nommés** partout : explorateur, vérifications, **traps reçus** (« upsOnBattery upsState.0=onBattery(2) » au lieu
  d'une suite de chiffres). La recherche et l'arborescence montrent chaque objet, son type, ses valeurs énumérées.
- Fiche d'un élément > Supervision > **Explorateur SNMP** : lit une branche de l'équipement par le serveur (système,
  interfaces, stockage, matériel, branche du constructeur…), avec l'identifiant de la supervision ou un autre ;
  « Copier l'OID » pour en faire une vérification.
- Dans un profil SNMP, une vérification peut avoir des **états par valeur** au lieu de seuils : « Reprendre les valeurs
  de … » remplit l'énumération (ifOperStatus : up, down…) et propose un état pour chacune, à relire.
- Profil SNMP avec les interfaces : **seuils d'utilisation** (% de la vitesse, dans le sens le plus chargé) et
  **d'erreurs par seconde** sur chaque port actif et connecté ; le message nomme le port (« Gi0/2: 95.0 % in »).
- **Tableaux SNMP** (une série par ligne) : cochez *Colonne d'un
  tableau SNMP* sur une vérification, mettez l'OID de la **colonne** (sans numéro de ligne, par exemple
  `1.3.6.1.2.1.25.2.3.1.6` hrStorageUsed) et, facultatif, l'OID de la colonne qui **nomme** les lignes
  (`1.3.6.1.2.1.25.2.3.1.3` hrStorageDescr). Chaque ligne devient une série (`disk.used{row=/var}`…) avec les
  seuils de la vérification, et l'alerte nomme la ligne fautive. Exemples : batteries ou phases d'un onduleur,
  sondes de température d'un châssis, opérations IP SLA d'un routeur Cisco (`rttMonLatestRttOperCompletionTime`).
  256 lignes au plus par vérification.
- **Capteur table SNMP personnalisé**, sans écrire de profil : fiche d'un élément > Supervision > **Ajouter** > **Table
  SNMP personnalisée** (ou, dans *Outils*, « Créer un capteur à partir de cette table » après une exploration). OID de
  la table (`1.3.6.1.2.1.25.2.3` hrStorageTable), de son entrée ou d'une colonne > **Lire la table** : colonnes et lignes
  avec leurs valeurs. Cocher les colonnes à mesurer (seuils et unité pour un nombre, débit pour un compteur, états pour
  une énumération de la MIB ou un texte à peu de valeurs comme `ONLINE`), choisir la colonne qui nomme les lignes, puis
  toutes les lignes ou certaines (256 au plus, retenues par leur nom, sinon par leur index). **Créer le capteur** crée
  un profil propre à l'élément (modifiable ensuite) et le capteur, qui interroge l'équipement comme sa supervision SNMP.
  Droit *Administrer la supervision* sur l'entité de l'élément.

### 6.12 Règles, identifiants hérités et seuils par élément

- **Paramètres > Supervision > Règles > Identifiants par défaut** : un identifiant SNMP, SSH ou WinRM posé sur une entité
  (une filiale) ou un lieu (un magasin) sert à tous les capteurs de cette famille sans identifiant, dans le lieu ou
  l'entité et en dessous (le plus proche l'emporte : lieu, lieux parents, entité, entités parentes). Changer la
  communauté d'une filiale se fait alors en un seul endroit. La fiche affiche « Hérité : … (entité) ».
- **Règles de supervision** : une règle choisit des éléments (classes, fabricant, modèle, nom en expression régulière,
  préfixe de sysObjectID, étiquettes, entité, lieu) et leur applique un profil (« Supervision ») ou leur ajoute un
  capteur (« Capteur supplémentaire » : un ping sur tous les commutateurs, un capteur HTTPS sur les serveurs web…).
  « Aperçu » compte les éléments concernés ; « Appliquer maintenant » configure ceux qui ne le sont pas. Les règles
  s'appliquent dans l'ordre de la liste, à chaque découverte (sauf si la tâche impose un profil), et toutes les
  5 minutes aux nouveaux éléments quand elles sont « Automatiques ». **Un élément configuré à la main n'est jamais
  modifié**, et le quota de l'entité s'applique (édition Entreprise).
- Fiche d'un élément > Supervision > Configuration > **Seuils de cet élément** : remplace, pour cet élément seulement,
  les seuils d'une vérification de son profil, ou la **désactive** (la mesure est gardée, sans alerte) : un serveur
  de calcul toujours à 95 % de processeur garde le profil commun.
- **Seuils d'un volume ou d'une ligne** : dans le même tableau, « Seuils d'un volume ou d'une ligne » choisit une série
  d'une mesure à plusieurs séries (le volume `D:` d'un serveur, la ligne `/var` d'un tableau SNMP) et lui donne ses
  propres seuils, ou la désactive : le volume de sauvegarde toujours plein n'alerte plus, les autres gardent le seuil
  de la mesure.
- **Réglages d'un capteur** : fiche > Supervision > choisir le capteur > onglet *Paramètres* (capteur
  principal) ou *Modifier* (autres capteurs). Le tableau **Seuils de cet élément** donne, par canal, un **nom affiché**,
  les seuils d'avertissement et d'erreur, et des **limites dans l'autre sens** : un plancher pour des seuils hauts (alerte
  si un débit tombe sous 1 Mbit/s alors que le profil n'alerte qu'au-dessus de 900), un plafond pour des seuils bas.
  **Réglages du capteur** : une **priorité** de 1 à 5 étoiles (tri « Priorité » de la console des capteurs), les
  **échecs avant erreur** (3 sondages en échec d'affilée par défaut, 1 pour un heartbeat), les **confirmations** d'un dépassement de seuil
  (2 par défaut, 1 : tout de suite), un **commentaire** affiché sous le nom du capteur, et les **réglages du protocole**
  propres au capteur (port, délai, texte attendu, vérification du certificat, services et processus surveillés…). Un
  champ vide garde la valeur du profil. Ce qui s'exécute (script, requête SQL, en-têtes et corps d'une requête REST,
  texte envoyé) reste dans le profil, réservé aux administrateurs de la supervision. « Tester maintenant » sonde avec
  ces réglages et ces seuils sans rien enregistrer ; tester un profil pas encore enregistré demande le droit
  d'administration de la supervision sur l'entité de l'élément.

### 6.13 Capteurs applicatifs : API REST, DNS, NTP, LDAP, SQL, messagerie, scénarios web

Paramètres > Supervision > Profils > **Nouveau profil**, protocole :

- **API REST (JSON, Prometheus)** : méthode (GET, POST, PUT, PATCH), en-têtes, corps, codes attendus (200-299 par
  défaut), texte attendu. Ajoutez une mesure par valeur à lire : `rest.file_attente` et son **chemin JSON**
  (`data.queues[0].size` ; `items.#` donne la longueur d'une liste), avec ses seuils, ou des états par valeur. Un
  identifiant « Utilisateur et mot de passe » (authentification de base) ou « Jeton (Bearer) » est facultatif.
  **Page `/metrics` d'un exportateur Prometheus** (node_exporter, windows_exporter, une application) : adresse
  `http://<hôte>:9100/metrics`, et à la place du chemin un **sélecteur** : `node_load1`, ou
  `node_filesystem_avail_bytes{fstype!="tmpfs"}` (étiquettes `="…"` ou `!="…"`). Un sélecteur qui garde plusieurs
  séries en donne une par jeu d'étiquettes (une ligne par point de montage, 500 au plus) ; type **compteur** pour les
  totaux (`http_requests_total` : débit par seconde).
- **Serveur DNS** : l'adresse de l'élément est le serveur interrogé directement ; nom à résoudre, type (A, AAAA, MX,
  PTR…), valeur attendue facultative (une adresse IP, un serveur de messagerie).
- **Serveur de temps (NTP)** : décalage de l'horloge du serveur avec celle d'Adekio (avertissement à 500 ms, critique à
  2 s par défaut), strate.
- **Annuaire LDAP** : connexion anonyme ou avec un identifiant « Utilisateur et mot de passe » (DN ou compte@domaine),
  LDAP ou LDAPS, puis une recherche si une base est indiquée (nombre d'entrées trouvées).
- **Base de données (SQL)** : PostgreSQL, SQL Server, MySQL / MariaDB ou **Oracle** (nom de service, port 1521), base, **une seule requête de lecture**
  (`SELECT count(*) AS en_attente FROM commandes WHERE statut = 'bloquee'`) ; ajoutez une mesure `sql.en_attente`
  avec la **colonne** `en_attente` de la première ligne. Ni écriture, ni verrou, ni procédure stockée (`EXEC`) : la requête est refusée. La requête tourne dans une transaction en lecture seule
  (PostgreSQL, MySQL, Oracle) ; **donnez au capteur un compte qui ne peut que lire** (indispensable sur SQL Server).
- **Serveur RADIUS** (profil livré) : une demande d'accès (PAP) avec un **compte de test**, signée (Message-Authenticator,
  exigé par les serveurs protégés contre BlastRADIUS). Identifiant « RADIUS » : utilisateur, mot de passe et secret
  partagé ; déclarez le serveur Adekio (ou le collecteur) comme client RADIUS. Accepté : normal ; refusé : critique (le
  serveur répond mais rejette le compte) ; défi (second facteur) : avertissement. Temps de réponse mesuré. UDP 1812.
- **Serveur DHCP** (profil livré) : une demande d'offre (DHCPDISCOVER) vers le serveur ; aucune adresse n'est louée
  (pas de DHCPREQUEST, l'offre expire seule). La réponse arrive sur le port client UDP 68 du réseau du serveur :
  sondez ce capteur par le **collecteur du site** (ou un serveur Adekio sur le même réseau ou derrière le relais DHCP).
  Mesures : offre reçue, temps de réponse.
- **Port TCP** : « Texte envoyé » puis « Texte attendu en réponse » vérifient un service qui répond par une bannière
  (SMTP `220`, FTP…).
- **Téléphonie (SIP)** : une requête SIP OPTIONS en UDP (port 5060 par défaut) vers l'IPBX, le SBC ou le trunk de
  l'opérateur. Toute réponse, même un refus (401, 403, 404), montre que le serveur vit ; le seuil sur le **code de
  réponse** (critique à 500) signale les 5xx et 6xx, dont 503 (trunk indisponible).
- **Qualité de la voix** (protocole ICMP) : ajoutez au profil de ping la **gigue** (`icmp.jitter_ms`, avertissement à
  30 ms) et la **qualité de la voix estimée** (`icmp.mos`, de 1 à 4,5 ; avertissement sous 3,6, critique sous 3,1),
  calculée depuis le temps de réponse, la gigue et la perte (modèle E simplifié). Sondé par le **collecteur d'un
  magasin** vers l'IPBX ou l'opérateur, ce capteur montre la qualité du lien de ce site.

- **Heartbeat (push)** (profil livré) : c'est la tâche surveillée qui
  appelle Adekio. Ajoutez le capteur, réglez « Appel attendu toutes les (s) » (3600 : chaque heure ; 86400 : chaque
  jour), puis **Générer l'URL** (`https://<adekio>/api/v1/push/adkp_…`, montrée une seule fois, remplaçable) et copiez-la
  à la fin de la sauvegarde, du script planifié ou du traitement de nuit :
  `curl -fsS "https://adekio.exemple/api/v1/push/adkp_…?status=ok&rows=1200"` ou
  `Invoke-RestMethod "https://adekio.exemple/api/v1/push/adkp_…?status=ok"`. Un appel en retard (au-delà de la période
  plus une marge) ou absent passe le capteur en erreur. L'appel peut porter un état (`status=ok|warning|critical`), un
  message, une valeur (`value=42`) et d'autres valeurs numériques (`rows=1200` → mesure `push.rows` à seuiller), en
  paramètres, en JSON `{"status", "message", "value", "values"}` ou avec la sortie d'un script PRTG. Le dernier appel
  est gardé en mémoire : après un redémarrage du serveur, le capteur attend une période avant d'échouer.

- **Serveur SMTP** (profil livré) : bannière (texte attendu facultatif, par exemple `ESMTP`), EHLO, STARTTLS quand le
  serveur le propose, puis connexion si le capteur a un identifiant « Utilisateur et mot de passe » ou « Microsoft
  Azure / Intune » (voir Microsoft 365 ci-dessous). Aucun message
  envoyé. Chiffrement : « STARTTLS si proposé » (défaut ; sans TLS, le mot de passe n'est **jamais** envoyé),
  « STARTTLS obligatoire », « TLS dès la connexion » (ports 465, 993, 995) ou « Aucun » (en clair, réseau de confiance
  seulement). Mesures : temps de réponse, jours avant l'expiration du certificat. Port 25 par défaut.
- **Boîte aux lettres IMAP / POP3** (profils livrés) : connexion avec l'identifiant de la boîte, nombre de messages
  (dossier IMAP ouvert en lecture seule ; INBOX par défaut). **Aller-retour** (facultatif, dans le profil : un profil
  par boîte) : relais SMTP (`mx.exemple.fr:25`, sans authentification) et adresse de la boîte ; à chaque sondage, un
  message au sujet `[adekio-probe] …` est envoyé par le relais, attendu dans la boîte (toutes les 2 s, 60 s au plus par
  défaut), puis **supprimé** avec les restes d'un aller-retour précédent. Mesure `mail.roundtrip_ms` (bouton
  « Aller-retour » du profil). Utilisez une boîte dédiée : les autres messages ne sont jamais touchés.
- **Microsoft 365 (OAuth2)** : Exchange Online refuse les mots de passe en IMAP, POP3 et SMTP. Donnez au capteur un
  identifiant « Microsoft Azure / Intune » (application Entra ID avec la permission d'application
  `IMAP.AccessAsApp`, `POP.AccessAsApp` ou `SMTP.SendAsApp` d'*Office 365 Exchange Online*, consentement de
  l'administrateur, puis principal de service autorisé sur la boîte dans Exchange : `New-ServicePrincipal` et
  `Add-MailboxPermission`) et renseignez **Boîte de l'application Microsoft 365** dans le profil (par défaut, l'adresse
  de l'aller-retour). Serveurs : `outlook.office365.com` (IMAP 993, POP3 995, en TLS), `smtp.office365.com` (587,
  STARTTLS).
- **Scénario web (plusieurs étapes)** : un parcours rejoué dans l'ordre, cookies gardés (page de connexion,
  formulaire, page protégée, appel d'API). Chaque étape : adresse (`/login` suit l'adresse de l'élément, ou une URL
  complète), méthode, en-têtes, corps (formulaire `a=1&b=2` ou JSON), codes attendus, **texte attendu** et **texte
  interdit** (« Mot de passe incorrect »). Une étape peut **lire une valeur** dans sa réponse (expression régulière dont
  le premier groupe est la valeur : `name="csrf" value="([^"]+)"`) reprise ensuite par `{csrf}`. L'identifiant du
  capteur (« Utilisateur et mot de passe ») remplit `{user}`, `{password}` et `{basic_auth}` (en-tête
  `Authorization: Basic {basic_auth}`), **envoyés seulement à l'hôte de l'élément** (une étape ou une redirection vers un
  autre hôte qui les porte échoue). Mesures : durée du scénario, de chaque étape (une série par étape), étapes
  réussies ; l'alerte nomme l'étape en échec (« étape 2 « Connexion » : "Bienvenue" introuvable »).
- **Traceroute** (profil livré) : la route vers l'élément (ICMP, IPv4, 30 sauts au plus par défaut) : nombre de sauts,
  aller-retour, et **changement de chemin** depuis le sondage précédent (avertissement) ; le chemin
  (`10.0.0.1 > * > 192.0.2.7 (3 sauts)`) s'affiche dans le message du capteur. Il faut le droit d'ouvrir un socket ICMP
  brut (CAP_NET_RAW, donné par les services Linux du serveur et du collecteur ; sous Windows, le compte du service).
  L'image Docker tourne sans ce droit : faites sonder ce capteur par un collecteur installé en service.

Puis, sur la fiche d'un élément, ajoutez un capteur avec ce profil (Supervision > Capteurs) et **« Tester maintenant »**
avant d'enregistrer.

### 6.14 Serveurs Windows et Linux : volumes, services, journal, compteurs

Profils **Windows (WinRM)** et **Linux (SSH)** (et leurs copies), en plus du processeur et de la mémoire :

- **Volume** (`disk.used_pct`) : une série par volume (C:, D:, /, /var…), chacun comparé au seuil ; l'alerte nomme
  le volume (« D: 96.0 % (≥ 95 %) »). « Disque le plus plein » reste disponible. Un volume peut avoir **ses propres
  seuils** (§ 6.12, « Seuils d'un volume ou d'une ligne »).
- **Services surveillés** / **Processus surveillés** : un nom par ligne (Windows : nom du service, W3SVC, et de
  l'exécutable, w3wp.exe ou w3wp ; Linux : unité systemd et nom de la commande). Mesures « Services arrêtés » et « Processus
  absents » (critique à 1 par défaut) : l'alerte nomme ceux qui manquent.
- **Erreurs du journal** : erreurs (ou avertissements et erreurs) depuis le sondage précédent ; Windows : journal
  (System par défaut, Application, Directory Service…) et source facultative ; Linux : journal systemd, le compte doit
  être membre du groupe `systemd-journal` (ou `adm`).
- **Vos propres valeurs** : « Ajouter une mesure » `wmi.<nom>` avec une requête WQL (Windows : un compteur de
  performances, `SELECT CurrentConnections FROM Win32_PerfFormattedData_W3SVC_WebService WHERE Name='_Total'`) ou
  `cmd.<nom>` avec une commande (Linux : `mailq | grep -c ^[A-F0-9]`, le premier nombre affiché).

**Kerberos** (comptes du domaine) : dans l'identifiant WinRM, *Authentification* **Kerberos (domaine)**, le compte
`svc-adekio@chu.local`, et facultativement le domaine (royaume, sinon celui du compte) et les contrôleurs de domaine
(sinon trouvés dans le DNS, `_kerberos._tcp`). Adekio demande un ticket au contrôleur (TCP 88), l'élément doit donc être
nommé par son **nom DNS** (FQDN : une adresse IP n'a pas de nom de service `HTTP/…`) et les horloges réglées à
5 minutes près. Les messages restent chiffrés en HTTP (5985), comme avec NTLM ; en HTTPS, le ticket est lié au
certificat (*Extended Protection*). AES seulement (RC4 refusé). Utile quand NTLM est restreint ou désactivé par
stratégie de groupe. Vérifier avant de généraliser :
`ADEKIO_PROBE_PASSWORD=… adekio probe winrm --host srv01.chu.local --user svc-adekio@chu.local --kerberos`.

Profils livrés : **Windows IIS**, **Windows Active Directory**, **Windows Exchange** (services du rôle, volumes,
compteurs de performances du rôle). Leurs noms de classes WMI n'ont pas encore été vérifiés sur un vrai serveur :
« Tester maintenant » sur la fiche d'un serveur avant de les généraliser ; une valeur introuvable passe le capteur en
avertissement en nommant la mesure.

### 6.15 Matériel, virtualisation, conteneurs et cloud

- **Serveurs physiques** : créez un identifiant « Utilisateur et mot de passe » (un compte en lecture seule du BMC : iLO,
  iDRAC, XClarity…), puis sur la fiche du serveur un capteur **Serveur physique (Redfish)** dont l'adresse est celle du
  **BMC**. Santé du serveur (l'alerte nomme l'alimentation, le ventilateur ou la sonde en défaut), mise sous tension,
  capteur le plus chaud, puissance consommée. Le certificat des BMC, presque toujours auto-signé, n'est pas vérifié par
  défaut.
- **Onduleurs** : profil **Onduleur (UPS-MIB)** (norme RFC 1628 : Eaton, Riello, Socomec, APC avec la MIB standard…) ou
  **Onduleur APC (PowerNet)** (cartes réseau APC) : état de la batterie, passage sur batterie, charge, autonomie restante,
  charge de sortie, tension d'entrée ; « Remplacement de la batterie » pour APC.
- **Hyper-V** : profil **Windows Hyper-V (WinRM)** (service vmms, charge de l'hyperviseur, machines
  virtuelles en santé critique ; classes de compteurs à confirmer avec « Tester maintenant »).
- **VMware vSphere** : un profil de protocole **VMware vSphere (hôtes, VM, datastores)** (Paramètres > Supervision >
  Profils > Nouveau profil, mesures proposées : espace utilisé des datastores, processeur et mémoire des hôtes et des VM,
  âge du plus ancien instantané, alarmes rouges et jaunes), un identifiant « Utilisateur et mot de passe » (un compte
  vCenter en lecture seule suffit), puis un capteur sur l'élément du **vCenter** (ou d'un ESXi seul) : chaque hôte
  allumé, chaque datastore accessible et chaque VM allumée a sa série et ses seuils (« datastore01 : 96.0 % (≥ 95 %) ») ;
  une VM qui a des instantanés a l'âge du plus ancien (seuils proposés : 3 et 7 jours) ; les alarmes de vSphere
  déclenchées et non acquittées sont comptées, le message nomme les éléments concernés. Le certificat d'un vCenter (VMCA)
  n'est pas vérifié par défaut.
- **Sauvegardes Veeam** (Backup & Replication v11 ou plus récent) : profil de protocole **Sauvegardes Veeam**,
  identifiant « Utilisateur et mot de passe » d'un compte qui a le rôle *Veeam Backup Viewer*, capteur sur l'élément du
  **serveur de sauvegarde** (API REST, port 9419, à ouvrir dans son pare-feu depuis le serveur Adekio ou le collecteur).
  Chaque travail actif a sa série (0 réussi, 1 avertissement, 2 échec) : l'alerte nomme le travail en échec. Une autre
  série par travail donne les heures depuis sa dernière sauvegarde réussie (seuils proposés : 26 h et 50 h ; pour un
  travail hebdomadaire, relever les seuils de sa série). Mesures à ajouter au besoin : nombre de travaux en échec, en
  avertissement.
- **Proxmox VE** (profil livré) : un identifiant « Proxmox VE » (jeton d'API avec le rôle **PVEAuditor** sur « / »,
  Centre de données > Permissions > Jetons d'API), puis un capteur sur l'élément d'un **nœud** (port 8006) : chaque nœud
  (en ligne, processeur, mémoire), chaque stockage disponible (espace utilisé ; un stockage partagé, Ceph ou NFS, compté
  une fois) a sa série et ses seuils ; VM et conteneurs démarrés et arrêtés ; processeur et mémoire de chaque VM ou
  conteneur démarré (mesures à ajouter au profil livré : *Ajouter une mesure*). Un seul appel par sondage
  (`/cluster/resources`). Le certificat d'un nœud (signé par l'autorité du cluster) n'est pas vérifié par défaut.
- **Docker** (profil livré) : capteur sur l'élément de la **machine hôte** (port 2376 en TLS, 2375 en HTTP, ou
  `unix:///var/run/docker.sock` sondé par un collecteur installé sur la machine) : chaque conteneur a sa série (démarré,
  en difficulté : contrôle de santé en échec, redémarrage en boucle ; arrêté sur une erreur), l'alerte nomme le
  conteneur. Un conteneur terminé avec le code 0 (tâche ponctuelle) n'est pas suivi.
- **Kubernetes** (profil livré) : capteur sur l'élément du **serveur d'API** (port 6443), identifiant *Kubernetes* :
  nœuds prêts, réplicas manquants de chaque Deployment / StatefulSet / DaemonSet, pods en attente, en échec, qui
  redémarrent en boucle. Option *Espace de noms* pour n'en suivre qu'un.
- **Microsoft 365** (profil livré) : l'état de chaque service du locataire (Exchange Online, Teams, SharePoint…) par
  Microsoft Graph, avec un identifiant *Microsoft Azure* dont l'application a la permission d'application
  `ServiceHealth.Read.All` ; capteur sans adresse, sur un élément qui représente le locataire.
- **AWS CloudWatch** (profil livré *Instance EC2 (CloudWatch)*) et **Azure Monitor** (profil livré *Machine virtuelle
  Azure (Azure Monitor)*) : métriques de la plateforme avec l'identifiant AWS (droit `cloudwatch:GetMetricData`) ou Azure
  (rôle *Lecteur de surveillance*). Chaque mesure nomme sa métrique dans son chemin (`AWS/EC2/CPUUtilization:Average`,
  `Percentage CPU:Average`) ; adresse `région/InstanceId=i-…` (déduite sur une instance trouvée par la découverte AWS)
  ou ID de la ressource Azure.
- **Cisco Meraki** (profil livré) : avec le même identifiant *Jeton*, l'état de chaque équipement de l'organisation
  (en ligne, en alerte, hors ligne) et de chaque lien WAN des pare-feu (état, pertes, latence) ; adresse = numéro de
  l'organisation (vide si la clé n'en voit qu'une).
- **NetApp ONTAP** et **Dell PowerStore** (profils livrés) : sur l'élément du cluster (adresse de gestion, port 443),
  avec un identifiant *Utilisateur et mot de passe* en lecture seule. ONTAP : état de chaque nœud, espace de chaque
  agrégat et volume, disques en panne, réplications SnapMirror et leur retard, IOPS, latence, débit. PowerStore :
  composants en panne, alertes critiques et majeures, capacité et réduction des données, espace des volumes et systèmes
  de fichiers, IOPS, latence, débit. Rapports > Top N avec le seuil 100 donne la date prévue de saturation d'un volume.
- **NAS Synology, QNAP, TrueNAS** : modèles d'équipements SNMP (catégorie *Stockage*, bouton **Détecter** de l'onglet
  Supervision) : disques, volumes, pools, températures ; un état renvoyé en texte (`ONLINE`, `DEGRADED`) est reconnu
  par la colonne *Texte reçu* des états.
- **Wi-Fi, SD-WAN, IP SLA** (modèles d'équipements, SNMP) : contrôleurs Cisco WLC, Aruba et UniFi (bornes connectées,
  état de chaque borne, clients par SSID, occupation du canal), liens SD-WAN et bornes FortiAP d'un FortiGate, opérations
  IP SLA d'un routeur Cisco (aller-retour, gigue, MOS, pertes) : *Supervision > Modèles d'équipements*, comme les autres
  modèles. Un tableau SNMP peut nommer ses lignes avec deux colonnes séparées par une virgule (« contrôleur / SSID »).

---

### 6.16 Capteurs, arbre, vues enregistrées et capteurs calculés

Menu **Supervision** : les équipements supervisés rangés par **région** (le lieu de plus haut niveau de leur lieu), puis
par **société** et **filiale** (les entités sous l'entité racine), avec le nombre de capteurs par état à chaque niveau.
Un clic sur un équipement ouvre directement l'onglet Supervision de sa fiche. Le même filtre que la console ci-dessous
s'applique (par exemple `status:critical status:warning` pour ne garder que les équipements en défaut) ; *Tout
déplier* / *Tout replier* ouvrent ou ferment l'arbre. Les équipements sans lieu sont regroupés dans « Sans lieu ».

Menu **Capteurs** : tous les capteurs des éléments supervisés (le périmètre d'entité choisi en haut de page s'applique),
avec leur état, leur dernière valeur, leur message et leur priorité (étoiles, § 6.12 ; *Trier par* > *Priorité* met les
plus importants en tête). Les pastilles comptent les capteurs par état ; un clic filtre.

- **Filtre** (bouton ? pour l'aide) : des termes `clé:valeur` et du texte libre, par exemple
  `status:critical site:Lyon`, `class:switch -tag:test`, `protocol:snmp collector:"Usine Nord"`. Deux termes de la
  même clé s'additionnent (`status:warning status:critical`), un `-` exclut, `#12` désigne un identifiant.
- **Arbre** (bouton en haut à droite) : les sites et leurs sous-lieux avec, pour chacun, le nombre de capteurs par état ;
  choisir un lieu liste ses capteurs.
- **Vues** : *Enregistrer la vue actuelle* garde le filtre et le tri (aussi dans **Alertes** et **Inventaire**) ; une vue
  peut être partagée avec une entité (les comptes qui la voient la retrouvent dans « Partagées »).
- **Modifier la sélection** : cocher des capteurs (Maj + clic pour une plage), puis changer d'un coup l'intervalle, les
  seuils d'une mesure, le collecteur, mettre en pause (commentaire, jusqu'à une date ou jusqu'à la reprise) ou reprendre ; chaque capteur est contrôlé comme
  s'il était modifié seul et ceux qui ne s'y prêtent pas sont listés.

**Capteur calculé** : **Paramètres > Supervision > Profils** > *Nouveau
profil*, protocole *Capteur calculé (formule)*, une mesure `calc.<nom>` par formule, avec ses seuils. Exemples :
`avg("icmp.rtt_ms", "site:Lyon class:switch")` (temps de réponse moyen des switchs de Lyon),
`count("status:critical tag:caisse site:Magasin-42")` (caisses en panne, seuil critique à 2),
`percent(count("status:ok tag:wifi"), count("tag:wifi"))`, `value("srv-erp", "cpu.usage_pct")`. Le profil s'applique à un
élément quelconque, y compris un **service métier** : sa fiche > Supervision. Les éléments ajoutés plus tard au site ou à
l'étiquette comptent sans toucher la formule.

### 6.17 Flux réseau : qui consomme la bande passante (NetFlow, IPFIX, sFlow)

1. **Événements > Réception > Flux réseau** : activer *Recevoir les flux* (ports UDP **2055** et **6343** par défaut,
   chacun lit tous les formats ; autoriser ces ports dans le pare-feu du serveur). *Les collecteurs reçoivent aussi*
   ouvre les mêmes ports sur chaque collecteur, qui n'envoie au serveur que des classements par minute.
2. Sur le routeur / commutateur / pare-feu : exporter NetFlow v5 ou v9, IPFIX ou sFlow vers l'adresse du serveur (ou de
   son collecteur). Exemple Cisco : `flow exporter ADEKIO` / `destination <ip>` / `transport udp 2055`.
3. Le tableau **Exportateurs de flux** (même onglet) montre chaque équipement reçu : format, échantillonnage, débit,
   refusés (normal quelques minutes en v9 / IPFIX, le temps que le modèle arrive).
4. Fiche de l'équipement > onglet **Trafic** : débit, principales sources, destinations, conversations et applications
   sur 1 h à 7 jours, nommées d'après l'inventaire et les sous-réseaux de l'IPAM.

Seuls les classements sont gardés (par 5 minutes, 7 jours par défaut, fichier `flows.db` à côté des métriques) : les
volumes sont multipliés par l'échantillonnage annoncé et les classements sont approchés.

### 6.18 Sauvegarde des configurations réseau

1. Créer un identifiant **SSH** (Supervision > Identifiants) dont le compte arrive directement en mode privilégié
   (Cisco : `privilege 15`) ; il peut être hérité par l'entité ou le lieu comme pour les capteurs.
2. Fiche d'un commutateur, routeur ou pare-feu > onglet **Configuration** : le modèle est suggéré d'après le fabricant
   (Cisco IOS / NX-OS / ASA, FortiOS, PAN-OS, Junos, MikroTik, Aruba AOS-CX / ProCurve, HPE Comware) ; sinon choisir
   *Commandes personnalisées*. *Activer la sauvegarde*, puis *Sauvegarder maintenant* pour un premier essai.
   Plusieurs équipements à la fois : Inventaire > sélection > Actions > *Sauvegarder les configurations*.
3. La configuration est relue toutes les 24 h (réglable) et **une minute après un message syslog** qui annonce un
   changement (`%SYS-5-CONFIG_I`, `UI_COMMIT`…, si la réception syslog est active). Une nouvelle version n'est gardée
   que si le contenu a changé ; l'onglet montre les versions et leurs **modifications**, secrets masqués.
4. Notifications > Règles : cocher *Configuration d'un équipement modifiée* pour recevoir les lignes changées.
5. Le menu **Configurations** liste les équipements sauvegardés et ceux en échec.

6. Configurations > **Recherche** : un texte ou une expression régulière cherché dans la dernière version de chaque
   équipement (secrets masqués : un mot de passe ne se retrouve pas par sa valeur).
7. Configurations > **Conformité** > *Nouvelle règle de conformité* : lignes **exigées** ou **interdites** (expressions
   régulières, par exemple `^ntp server ` exigée, `^snmp-server community public` interdite), pour une entité et ses
   sous-entités et, au choix, certains modèles. Une *section* (`^interface `) vérifie chaque bloc à part (« chaque
   interface a une description »). Le résultat est recalculé à chaque nouvelle version ; l'onglet **Configuration** de la
   fiche montre les règles non respectées ; *Ouvrir une alerte* crée une alerte tant que l'équipement n'est pas conforme.
8. Configurations > **Modèles et envois** > *Nouveau modèle de configuration* : lignes envoyées en mode configuration
   pour un modèle d'équipement (pas PAN-OS ni les commandes personnalisées), avec des variables (`{{name}}`, `{{ip}}`,
   `{{location}}`, `{{attr.code}}`, `{{var.nom}}` demandée à l'envoi). *Envoyer* > choisir les équipements > *Vérifier*
   (texte de chacun) > *Envoyer*. Une ligne refusée arrête l'envoi sur l'équipement ; *Enregistrer la configuration sur
   l'équipement* la rend permanente. Chaque équipement est sauvegardé de nouveau juste après ; l'historique garde la
   sortie de chacun.

Droits : voir, rechercher les configurations et lire la conformité demande *Configurations réseau* en lecture (les
règles de conformité : en écriture) ; les modèles et les envois demandent **Envoi de configurations** (rôle
Administrateur seulement, à donner avec prudence : il modifie les équipements) ; le texte brut, secrets compris, ne se
télécharge qu'avec *Administrer la supervision*. Les versions et les modèles sont chiffrés avec `secret.key` (à
sauvegarder avec la base). Un collecteur antérieur à cette version refuse l'envoi (le mettre à jour).

### 6.19 Topologie d'un site

Menu **Topologie** : choisir un site (ou un bâtiment, une salle). La carte montre ses routeurs et pare-feu en haut, puis
ses commutateurs, son Wi-Fi, et les éléments qui leur sont reliés par « Connecté à » (liens LLDP / CDP de la découverte
ou saisis à la main) ; la couleur suit l'état de supervision. Glisser un équipement le déplace ; *Enregistrer la
disposition* la garde pour tous (droit d'écrire dans le référentiel), *Disposition automatique* l'oublie. Un double-clic
ouvre la fiche. Les postes sans lien ne sont pas dessinés (500 éléments au plus).

**Météo des liens** : un lien vu par LLDP ou CDP garde ses ports (survol : « Gi0/24 ↔ Gi1/0/1 »). Si l'un des deux
équipements est supervisé en SNMP avec ses interfaces, le lien prend la couleur du taux d'utilisation de ce port, dans
le sens le plus chargé (vert, orange à 70 %, rouge à 90 %) et s'épaissit avec lui. Les liens découverts avant cette
version reçoivent leurs ports à la découverte suivante.

Les équipements sans LLDP (serveurs, imprimantes, caméras) sont placés par la **découverte SNMP** : elle lit la table
d'adresses MAC des commutateurs (Q-BRIDGE ou BRIDGE-MIB) et la table ARP des routeurs ; une adresse apprise sur un port
de bord (sans voisin LLDP / CDP, 4 adresses au plus) et reconnue (interface connue de l'inventaire, ou son IP via l'ARP)
crée un lien « Connecté à » d'origine *fdb*. La découverte doit donc interroger aussi les commutateurs et un routeur du
site. Cisco IOS sans Q-BRIDGE ne donne que le VLAN 1 (table par VLAN non lue).

### 6.20 Modèles d'équipements : détection automatique des capteurs

Un **modèle d'équipement** reconnaît des équipements (préfixe de sysObjectID,
texte du sysDescr, classe, fabricant, modèle) et propose des capteurs. **L'équipement est interrogé avant** (par le
serveur ou par le collecteur de son site) : seuls les capteurs dont les OID répondent sont créés, un capteur déjà
présent n'est pas dupliqué, et le quota de l'entité s'applique.

- **Paramètres > Supervision > Modèles** : la **bibliothèque livrée** (31 modèles) — système MIB-2, ressources du
  système (processeurs, mémoire, stockage), Linux / Unix Net-SNMP, capteurs matériels ENTITY-SENSOR, pile TCP/IP,
  spanning tree, PoE, VRRP, sessions BGP, voisins OSPF, onduleurs (UPS-MIB), imprimantes (Printer-MIB : consommables,
  bacs, alertes) ; constructeurs : Cisco (dont contrôleurs Wi-Fi et IP SLA), Juniper, HPE Aruba / ProCurve, Huawei,
  H3C / Comware, MikroTik, Ubiquiti UniFi, Fortinet, Palo Alto, Check Point, Dell iDRAC, HPE iLO, Synology, QNAP,
  TrueNAS, APC. Les modèles des MIB standard s'appuient sur les RFC ;
  **les OID des constructeurs viennent de leur documentation et n'ont pas encore été vérifiés sur de vrais
  équipements** : un capteur qui ne répond pas n'est simplement pas créé.
- **Vos modèles** : *Nouveau modèle* (critères de reconnaissance, puis les **profils** à ajouter, un « principal » qui
  devient la supervision principale d'un élément qui n'en a pas ; OID exigés facultatifs). Depuis la fiche d'un élément
  déjà bien supervisé, *Créer un modèle à partir de cet élément* reprend ses capteurs. Un modèle peut être désactivé.
- Fiche d'un élément > Supervision > **Détecter** : l'aperçu liste, modèle par modèle, les capteurs qui répondent (« à
  créer », « déjà présent », « sans réponse ») ; décochez un modèle, puis *Créer N capteurs*. Identifiant SNMP : celui
  de la supervision de l'élément, hérité de son lieu ou de son entité, ou un autre ; adresse facultative (hôte[:port]).
- **Inventaire** > sélection > **Détecter les capteurs (modèles)** : la même chose sur des centaines d'éléments.
- **Découverte** > tâche SNMP > *Détecter les capteurs avec les modèles d'équipements* : chaque équipement découvert et
  supervisé par la tâche reçoit aussi les capteurs des modèles auxquels il répond.

### 6.21 Exporter et importer la configuration de supervision

Pour préparer la supervision sur une installation de test (un labo, une maquette) puis la reprendre en production :
**Paramètres > Supervision > Export / import** (administrateurs de la supervision de toute la plateforme).

- **Exporter** télécharge un fichier JSON : scripts (avec leur contenu), profils écrits par les administrateurs (pas les
  profils livrés, présents partout), modèles d'équipements, règles de supervision et, avec le droit de lecture des
  événements, règles d'événements. **Aucun identifiant n'est exporté** : une règle garde seulement le nom du sien. Les
  en-têtes et corps de requête des profils partent tels quels : n'y laissez pas de secret.
- **Importer** : choisissez le fichier, *Aperçu* liste ce qui serait créé, remplacé, gardé ou refusé sans rien changer,
  puis *Importer*. Les objets sont retrouvés **par leur nom** (un profil par le nom de son script, un modèle et une règle
  par le nom de leurs profils, une règle par le nom de ses étiquettes, de son entité, de son lieu et de son identifiant).
  Un objet de même nom est gardé, sauf avec *Remplacer les objets de même nom*. Chaque objet est vérifié comme s'il
  était saisi ; un objet refusé n'arrête pas les autres. Un identifiant absent : la règle est importée sans lui (à
  compléter). Les profils et modèles créés appartiennent à l'entité racine.
- Les règles d'événements demandent le droit d'écriture sur les événements ; un fichier d'une version plus récente
  d'Adekio est refusé (mettre l'installation à jour d'abord).

## 7. Démonstration client : le scénario

Un déroulé d'une heure qui montre la valeur, dans cet ordre :

1. **Page de connexion aux couleurs du client**, connexion avec un compte AD (§ 3 et 4.3).
2. **Globe** (accueil) : sites du client colorés par état, ceux en alerte pulsent (plus vite si critiques), villes nommées en zoomant ; zoom continent →
   pays → site, recherche ; *Vue 2D du site* ouvre la carte détaillée au niveau de la rue.
   Bascule **Carte 2D** pour les postes sans carte graphique.
3. **Tableau de bord** : répartition du parc, alertes, activité ; widgets déplaçables.
4. **Découverte en direct** d'une plage réelle (ou du simulateur), résultat détaillé, liaisons créées (graphe de la fiche).
5. **Fiche d'un équipement** : détails, interfaces (trafic de chaque port), relations en graphe et **impact** (« si ce
   commutateur tombe… »), historique, supervision (graphes 1 h à 1 an). Dans l'inventaire : *Grouper par fabricant*,
   sélection de quelques éléments et action groupée (étiquette « Projet X »).
6. **Panne simulée** : sur un équipement supervisé avec un intervalle de 10 s (onglet Supervision), le débrancher ou
   l'arrêter → critique en une trentaine de secondes, notification e-mail ou Slack reçue ; le rebrancher → résolution.
7. **Maintenance** planifiée : plus d'alerte pendant l'intervention. **Rapport** du mois (disponibilité par site),
   imprimé.
8. **Écran mural** : un plan du bâtiment avec les équipements en icônes et leurs liaisons, ouvert par son lien public
   sur un téléviseur ; couper un équipement du simulateur et le voir passer au rouge sans rien toucher.
9. **Cloisonnement** : les mêmes pages vues par un technicien limité à une entité.
10. **Traçabilité** : **Paramètres > Journal d'audit** (qui a modifié ou supprimé quoi, accès refusés) ; import / export
   CSV ; **API** documentée hors ligne (À propos > Documentation de l'API) pour les intégrations (jetons d'API dans
   *Mon compte*).
11. **Réseau isolé** : un collecteur qui supervise un VLAN que le serveur ne voit pas.

---

## 8. Exploiter : sauvegarde, mise à jour, dépannage

### 8.1 Sauvegarder et restaurer

**Sauvegarde quotidienne** : chaque nuit à 02:30 (heure du serveur), Adekio écrit `adekio-backup-<date>.zip` dans
`<dossier de données>\backups` : la **base** (lue table par table à travers le programme, donc restaurable dans un autre
moteur), la clé **`secret.key`** (**sans elle, les identifiants enregistrés sont indéchiffrables**), le fichier de
configuration, les **mesures**, flux et journaux (`tsdb\`). Les 7 dernières sont gardées ; pas de sauvegarde si le disque
n'a pas assez de place (512 Mio toujours laissés libres). Réglages : section `backup` de la configuration (`enabled`,
`dir`, `time`, `keep`, `no_data`). **Paramètres > Santé de la plateforme**, carte *Sauvegardes* : dernière et prochaine
sauvegarde, fichiers gardés, *Sauvegarder maintenant* ; un échec s'affiche en tête de la page. Pas de téléchargement
depuis la console (les sauvegardes contiennent la clé secrète) : **copiez-les chaque jour sur une autre machine** et
protégez-les comme le serveur.

| | Dossier de données | Configuration |
|---|---|---|
| Windows | `C:\ProgramData\Adekio` | `C:\ProgramData\Adekio\config.yaml` |
| Linux | `/var/lib/adekio` | `/etc/adekio/config.yaml` |
| Docker | volume `adekio-data` (`/data`) | variables d'environnement |

**À la main** : `adekio backup --config <configuration> [--out fichier] [--no-data]` (Linux : `sudo -u adekio` ; Docker :
`docker compose run --rm adekio backup --out /data/backups/manuelle.zip`). Sans `--out`, le fichier
`adekio-manual-<date>.zip` va dans le dossier des sauvegardes (`backup.dir`), hors de la rétention des sauvegardes
quotidiennes (à supprimer soi-même). Serveur démarré, il garde les mesures
ouvertes : la commande ne sauvegarde alors que la base, la clé et la configuration (et le dit). SQL Server : sans
`ALLOW_SNAPSHOT_ISOLATION ON`, les tables sont lues l'une après l'autre (signalé). `pg_dump` / `BACKUP DATABASE` restent
possibles, avec le dossier de données.

**Restaurer** : arrêtez le service, puis `adekio restore --config <configuration> --force <fichier>`, puis redémarrez.
Une sauvegarde d'une version **plus ancienne** se restaure, puis la base est mise à jour comme lors d'une mise à jour.
Une sauvegarde d'une version **plus récente** se restaure si sa base n'a fait que gagner des tables et des colonnes
depuis la version installée : elles sont laissées de côté et listées à la fin ; sinon la commande refuse et nomme la
version à utiliser. `--force` est exigé si la
base contient déjà une installation (tables supprimées puis recréées) ; la clé et les mesures en place sont renommées
`*.before-restore-<date>`. La configuration n'est pas restaurée (elle est dans la sauvegarde, sous `config/`). Nouvelle
machine : installer la même version (ou une plus récente), arrêter le service, restaurer. Changer de moteur : indiquer la nouvelle base dans la
configuration, puis restaurer.

### 8.2 Mettre à jour

Sauvegardez, puis lancez l'installation de la **nouvelle** version — `Adekio-Setup-<version>.exe` sous Windows,
`sudo ./install.sh` de la nouvelle archive sous Linux — et choisissez **Mettre à jour** : la configuration existante est
gardée et le schéma de la base est migré au démarrage. Sans questions : `.\install.ps1` sans `-DatabaseUrl` (répétez
`-InstallDir` / `-DataDir` s'ils avaient été changés) ou `sudo ./install.sh --yes`. Docker : changez
`ADEKIO_VERSION` dans `.env`, puis `docker compose pull && docker compose up -d`. Collecteurs : même version que le
serveur, même assistant (ou `-Collector` / `--collector --yes`).

**Depuis la console (à partir de la version 1.2)** : **Paramètres > Mise à jour** (administrateurs de la plateforme).
Le serveur cherche aussi une nouvelle version chaque jour (depuis la 1.8.1) et l'annonce aux administrateurs à leur
connexion ; `update.auto_check: false` dans la configuration l'en empêche (serveur sans accès Internet).
*Vérifier les mises à jour* interroge le dépôt public des versions (accès HTTPS sortant vers `api.github.com` et
`github.com`, proxy `HTTPS_PROXY` pris en compte) et affiche les notes de la nouvelle version ; *Installer la version …*
la télécharge, vérifie sa signature (clé intégrée au programme) et son empreinte, puis la confie au **service de mise à
jour** : un petit service du système (*AdekioUpdate* sous Windows, `adekio-update.path` sous Linux) installé par le
script, qui revérifie la version, arrête Adekio, remplace le programme, le redémarre (le schéma de la base est mis à
jour à ce moment) et remet l'ancien programme si le nouveau n'a pas démarré dans les 15 minutes. Un écran suit les
étapes et la page se recharge sur la nouvelle version. Les collecteurs se mettent ensuite à jour seuls : chacun
télécharge la version du serveur **depuis le serveur**, vérifie sa signature et redémarre (5 minutes pour démarrer,
sinon retour à l'ancienne). Le service Adekio ne peut toujours pas modifier son propre programme : seul le service de
mise à jour le peut, et il n'installe qu'une version signée **plus récente** que celle en place.

- **Première fois** : le service de mise à jour est installé par le script d'installation ; un serveur ou un collecteur
  installé avec une version antérieure se met à jour une fois avec le script de la nouvelle version, ensuite depuis la
  console.
- **Serveur sans accès Internet** : téléchargez sur un autre poste, depuis la page de la version, l'archive du serveur
  (et celles des collecteurs : Windows, Linux amd64 / arm64), `checksums.txt` et `checksums.txt.sig`, puis déposez-les
  dans *Serveur sans accès Internet* : la signature est vérifiée au dépôt et la version devient installable ; les
  collecteurs reçoivent leur archive du serveur.
- **Docker** : l'image se met à jour avec `docker compose pull` (la page l'indique).
- **Suivi** : `C:\Program Files\Adekio\update\update.log` (Windows) ou `journalctl -u adekio-update` (Linux) ; le programme
  précédent reste à côté du nouveau (`adekio.exe.previous`, `adekio.previous`) ; une version qui n'a pas démarré reste
  en `.failed`. Si la nouvelle version a déjà mis à jour la base avant d'échouer, restaurez la sauvegarde.
- **Antivirus (Windows)** : l'antivirus analyse le nouveau programme dès qu'il est écrit et lancé (contrôle de sa
  version), et Windows refuse de le déplacer tant que l'analyse dure. Le service de mise à jour attend la fin de
  l'analyse (5 minutes au plus) **avant** d'arrêter Adekio, puis jusqu'à 1 minute pour chaque fichier déplacé. Si l'écran
  affiche encore « … being used by another process », relancez l'installation quelques minutes plus tard ou, si votre
  politique de sécurité le permet, excluez le dossier du programme (`C:\Program Files\Adekio`) de l'analyse en temps
  réel. Le service de mise à jour de la 1.7.1 ou d'une version antérieure n'attend pas : la mise à jour depuis une de
  ces versions peut échouer une première fois puis réussir quand on la relance (rien n'est changé entre-temps).

**Avant de passer à une version avec les filiales (étape 39)** : la permission *Administrer la supervision* ne
s'appliquait qu'avec un droit sur la racine, avec ses sous-entités ; elle agit désormais sur l'entité où elle est donnée
(§ 4.4). Un rôle qui la contient (le rôle livré *Administrateur*, par exemple) et qui est accordé sur une **autre
entité** que la racine donne donc à ses titulaires, après la mise à jour, l'administration de la supervision de cette
entité : profils, identifiants, découvertes, collecteurs, jetons d'agent, notifications. Relisez ces droits dans
**Paramètres > Utilisateurs > Comptes** (et les correspondances des annuaires) avant de mettre à jour ; retirez la
permission de ces rôles, ou donnez-leur un rôle sans elle, si ce n'est pas voulu. Rien ne change pour les droits sur la
racine.

**Version avec les droits découpés (étape 55)** : *Administrer la supervision* ne couvre plus les identifiants, la
découverte, les collecteurs et agents, les notifications et l'astreinte, qui ont chacun leur droit. À la mise à jour,
chaque rôle qui avait *Administrer la supervision* reçoit ces quatre droits : personne ne perd rien. Décochez ensuite ce
qui doit être retiré.

**Version avec la grille des rôles (étape 66, v1.1)** : chaque domaine d'un rôle se règle sur aucun accès, lecture ou
écriture. À la mise à jour, chaque rôle reçoit les lectures et écritures qui correspondent à ce qu'il permettait : un rôle
qui consultait les éléments garde la lecture des entités, contrats, adresses IP, écrans, événements, rapports, licence et
identifiants ; *Modifier l'inventaire* donne l'écriture des contrats et des adresses IP ; *Configurer la supervision*
donne l'écriture de la maintenance et des configurations réseau ; *Administrer la supervision* donne les règles
d'événements et les envois planifiés de rapports. Un seul changement visible : qui configurait la supervision (rôle
*Technicien*) peut désormais **lire** les configurations sauvegardées (secrets masqués), puisqu'il les sauvegarde ;
retirez-lui la ligne *Configurations réseau* si ce n'est pas voulu.

### 8.3 Dépanner

**Vue d'administration de la machine** (premier réflexe quand la console ne répond pas) : menu Démarrer > *Adekio -
Administration* sous Windows (installé par l'assistant), `sudo adekio-admin` sous Linux, ou `adekio admin` en
administrateur (`--once` pour écrire l'état une fois). Elle montre, pour le serveur et le collecteur de la machine :
service (démarré depuis, PID, redémarrages), version, réponse de la console, base, mémoire, disque, tailles des données,
dernière et prochaine sauvegarde, service et dernier résultat de mise à jour, certificat HTTPS, mot de passe provisoire
en attente, liaison du collecteur et dernières lignes du journal (en couleur : vert, orange, rouge) ; et permet de
redémarrer, arrêter ou démarrer le service, tester la base, sauvegarder, écrire le paquet de diagnostic et redonner un
mot de passe provisoire au compte `admin` (réservé aux administrateurs de la machine : UAC ou `sudo` ; noté dans le
journal d'audit et signalé par e-mail aux administrateurs d'Adekio qui ont une adresse, par la messagerie de
*Paramètres > Notifications* : la régler dès l'installation).

| Symptôme | Que faire |
|---|---|
| Page inaccessible depuis un autre poste | pare-feu de la VM (profil réseau Windows « Public », `ufw`, `firewalld`) ; `adekio healthcheck` sur le serveur |
| Le service ne démarre pas | journaux : Windows `C:\ProgramData\Adekio\logs\adekio.log`, Linux `journalctl -u adekio -n 100` ; tester la base : `adekio check --db --config <config.yaml>` |
| Mot de passe `admin` perdu ou compte verrouillé | `adekio user reset-password admin --config <config.yaml>` (jusqu'à la 1.9.7, l'option doit précéder le nom du compte ; noté dans le journal d'audit, administrateurs avertis par e-mail) ; `adekio user unlock admin --config <config.yaml>` |
| « Quota de licence atteint » en activant une supervision | Paramètres > Licence (quota, installation d'une licence) |
| Découverte : aucune réponse | *Tester une adresse* ; ACL SNMP de l'équipement ; communauté ou compte SNMP v3 ; UDP 161 filtré ? |
| Globe lent ou absent | normal sans carte graphique (mode éco) ; Paramètres > Apparence > *Page d'accueil* |
| Graphiques avec des trous, alertes en retard | Paramètres > Santé de la plateforme (§ 8.5) : moteur en retard, places de sondage prises, base ou disque lents |
| Collecteur « Jamais connecté » | sur la machine du collecteur : journal (`journalctl -u adekio-collector`, ou `C:\ProgramData\Adekio Collector\logs`) ; adresse du serveur, certificat, jeton |

**Paquet de diagnostic** (à joindre à toute demande d'aide) : Paramètres > Santé de la plateforme > *Paquet de
diagnostic*, ou `adekio support --config <config.yaml> [--days 7] [--out <fichier.zip>]` (même serveur arrêté, aussi sur
un collecteur). Un zip avec les versions, la configuration et les journaux récents (mots de passe et jetons masqués), le
résumé de la base, les éléments en erreur, les collecteurs et les dernières découvertes ; jamais `secret.key` ni les
identifiants enregistrés. Il nomme vos éléments et adresses : le relire avant de l'envoyer. Le téléchargement depuis
l'interface est inscrit au journal d'audit.

### 8.4 Désinstaller

Relancez l'installation et choisissez **Désinstaller** (Windows : aussi *Paramètres > Applications > Adekio >
Désinstaller*) : services, programme, règle de pare-feu et entrée des applications sont retirés ; la configuration et
les données sont gardées, sauf si vous cochez leur suppression. Pour ne retirer que le collecteur ou le serveur :
**Modifier**. En réinstallant sur une configuration gardée, celle-ci est réutilisée ; un port ou un mot de passe de base
donnés de nouveau y sont écrits. Sans questions :

```powershell
.\install.ps1 -Uninstall            # garde la configuration et les données ; -Purge les supprime aussi
.\install.ps1 -Collector -Uninstall -Purge
```

```sh
sudo ./install.sh --uninstall       # --purge supprime aussi configuration et données
sudo ./install.sh --collector --uninstall --purge
```

La base de données n'est jamais supprimée par ces scripts.

### 8.5 Mesurer la charge : santé de la plateforme et banc d'essai

**Paramètres > Santé de la plateforme** (administrateurs) montre la charge réelle des 5 dernières minutes : sondages de
la dernière minute face aux sondages attendus, retard au départ (p50, p95, p99), sondages simultanés et limite
(`monitoring.workers`), durée et échecs par protocole, séries temporelles (taille, écritures), base de données (temps de
réponse, connexions), processeur et mémoire du serveur, espace libre du disque des séries. Un bandeau signale ce qui
dépasse : moteur en retard, places de sondage toutes prises, écriture lente, base lente, disque presque plein. Les mêmes
compteurs existent au format Prometheus (`GET /api/v1/system/metrics`, avec un jeton d'API d'un compte qui a
`settings.manage`) pour un Grafana ou un autre outil de supervision.

**Mesures des éléments dans Grafana** : une API de requête au format Prometheus est servie sous `/api/prom`. Dans
Grafana : *Connections* > *Data sources* > *Prometheus*, adresse `https://<serveur>/api/prom`, en-tête HTTP personnalisé
`Authorization` = `Bearer adk_…` (jeton d'API ; un compte de service en *Lecture seule* sur les bonnes entités : il ne
lit que les éléments qu'il voit). Les mesures s'appellent `adekio_<mesure>` (`cpu.usage_pct` → `adekio_cpu_usage_pct`)
avec les étiquettes de la série (`vol`, `sensor`, étiquettes Telegraf…) et de l'élément (`ci`, `ci_id`, `entity`,
`class`). Langage : sélecteurs `=`, `!=`, `=~`, `!~` ; `sum`, `avg`, `min`, `max`, `count`, `topk`, `bottomk` avec
`by (…)` ou `without (…)` ; `+ - * /` avec des nombres ; pas de `rate()` (les compteurs sont déjà en débit) ni d'autres
fonctions. Une période longue lit les résumés de 5 min ou d'une heure selon le pas. Limites par requête : 5 000
éléments, 5 000 séries par sélecteur, 5 millions de valeurs, 11 000 points par série. Les variables de tableau de bord
(`label_values(adekio_cpu_usage_pct, ci)`) passent par les mêmes appels.

Avant de dimensionner une installation, **mesurez la machine cible** avec le banc d'essai : il crée un parc simulé
(équipements SNMP du mélange d'un site — routeur, pare-feu, commutateurs de 24 et 26 ports, serveurs, imprimantes,
onduleurs, bornes, téléphones — avec toutes leurs interfaces, plus un capteur HTTP par élément), le sonde avec le vrai
moteur et la vraie base, puis rend un rapport. Il lui faut une **base vide qui lui est réservée** (il refuse une base
qui contient d'autres éléments et efface ses données à la fin) :

```powershell
# Créer d'abord une base vide, par exemple adekio_bench, avec le même compte que la base d'Adekio
.\adekio.exe bench --database "postgres://adekio:<mot de passe>@<serveur>:5432/adekio_bench" --items 25000 --duration 10m
```

| Option | Sens |
|---|---|
| `--items N` | éléments simulés (chacun : un capteur SNMP, ~30 séries avec les interfaces) ; 40 000 au plus |
| `--extra 0`, `1`, `2` | capteurs supplémentaires par élément : HTTP, puis TCP (1 par défaut) |
| `--interval 60s` | intervalle de sondage de tous les capteurs |
| `--workers N` | sondages simultanés (par défaut : `monitoring.workers` de la configuration, 256) |
| `--json fichier` | rapport aussi en JSON ; `--profile dossier` : profils CPU, mémoire et attentes pour le support |

Les équipements simulés écoutent en UDP sur des ports locaux à partir de 20161 (`--first-port`) : rien ne sort de la
machine. Le rapport indique les sondages faits face aux attendus, les retards, le processeur et la mémoire d'Adekio,
l'espace disque des séries par jour et le volume qu'elles écrivent par minute (usure des disques). Il finit par « OK » ou par la liste de ce qui ne tient pas. Pour mesurer aussi
les résumés 5 min et 1 h (ils sont calculés à la fermeture des fenêtres de 2 h), lancez-le plus de 2 h 10 :
`--duration 2h30m --data <dossier>` (le dossier garde les séries pour en voir la taille).

### 8.6 Haute disponibilité

Adekio tourne avec **un seul serveur actif par base** : la planification des sondages, les quotas et les files de
notification vivent en mémoire. **Ne démarrez jamais deux serveurs sur la même base**, même « en secours ». La tenue
aux pannes repose sur l'infrastructure, déjà en place chez la plupart des clients :

- **Serveur** : la haute disponibilité de l'hyperviseur (vSphere HA, cluster de basculement Hyper-V, Proxmox HA)
  redémarre la VM sur un autre hôte, disque compris : mesures, flux, logs et `secret.key` sont gardés, et le service
  repart seul. Pour un site de secours : réplication de la VM (vSphere Replication, réplica Hyper-V), une seule copie
  démarrée à la fois. Pendant l'arrêt, les graphiques gardent un trou et les regroupements de notifications en
  attente sont perdus.
- **Base** (sur sa propre VM) : sa haute disponibilité habituelle (PostgreSQL : réplication avec Patroni ; SQL Server :
  groupe de disponibilité Always On, `ADEKIO_DATABASE_URL` vers l'écouteur). Pendant la bascule, les pages et les
  écritures échouent ; elles reprennent ensuite (connexions rouvertes à la demande). En cas de doute, redémarrez le
  service Adekio.
- **Sondes des sites** : deux collecteurs sur le même lieu se relaient (§ 6.9).

La sauvegarde (§ 8.1) reste indispensable : la haute disponibilité ne protège ni d'une erreur ni d'une corruption.

---

## 9. Check-list du PoC

À valider avec le client, en début de PoC pour les objectifs, en fin de PoC pour le bilan :

- [ ] Installation sur l'infrastructure du client (système, base, HTTPS avec son autorité) et sauvegarde testée
- [ ] Charte du client, connexion AD / Entra ID, droits par entité vérifiés avec un compte limité
- [ ] Une filiale administre sa supervision (rôle délégué sur son entité) ; quota de son entité testé
- [ ] Organisation : entités et sites placés sur la carte
- [ ] Inventaire : import de l'existant (CSV), découverte d'au moins une plage réseau, d'un vCenter / Proxmox, agents
      sur quelques serveurs ; pas de doublon entre les sources
- [ ] Supervision des équipements critiques (ports de cœur surveillés, sites web et certificats), seuils adaptés,
      alertes et notifications reçues par l'astreinte (e-mail, Teams…)
- [ ] Champs personnalisés et étiquettes du client ; rapport de disponibilité du mois présenté
- [ ] Une panne réelle ou simulée détectée et notifiée ; une maintenance planifiée sans alerte
- [ ] Un réseau isolé supervisé par un collecteur
- [ ] Un écran mural affiché sur un téléviseur (lien public limité au réseau des écrans, ou adresse privée)
- [ ] Journal d'audit et export CSV montrés au RSSI ; fichiers de la version vérifiés (sommes et signature)
- [ ] Bilan : nombre d'éléments inventoriés et supervisés → dimensionnement de la licence
