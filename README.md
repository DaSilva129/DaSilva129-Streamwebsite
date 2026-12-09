# DaSilva129-Streamwebsite

Un serveur de **live streaming** prêt à l'emploi. Tu diffuses depuis **OBS**, tes spectateurs regardent dans leur navigateur, le tout en **HTTPS**.

Installation en **une seule commande**, sans aucune question et sans adresse e-mail.

**Stack** : [MediaMTX](https://github.com/bluenviron/mediamtx) (RTMP → HLS) + **Caddy** ou **Nginx** (HTTPS) + Let's Encrypt (certificat) + systemd (démarrage automatique).

## Installation

Sur ton serveur, remplace `live.exemple.fr` par ton sous-domaine et lance :

```bash
curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh | sudo bash -s -- live.exemple.fr
```

C'est tout. Le script télécharge le projet, installe ce qu'il faut, configure le streaming et le HTTPS, puis affiche ta clé de stream et le lien du lecteur.

### Avant de lancer

- Un serveur **Ubuntu 22.04 / 24.04 / 26.04** ou **Debian 11+** avec un accès **root / sudo**
- Un **enregistrement DNS de type A** pour ton sous-domaine (ex : `live.exemple.fr`) pointant vers l'IP du serveur. Attends quelques minutes après l'avoir créé.
- Le port **80** et le port **443** accessibles depuis Internet (pour le certificat HTTPS)
- Le port **1935** (ou celui que tu choisis, voir *Changer le port*) accessible depuis Internet, pour OBS
- **OBS Studio** sur ton ordinateur : <https://obsproject.com>

Tu n'as rien d'autre à installer : **FFmpeg n'est pas nécessaire**, il n'y a pas de transcodage.

### Tu as déjà des sites sur le serveur ?

Pas de souci. Le script détecte le serveur web déjà en place :

- **Caddy** tourne déjà (port 80) : le live s'ajoute à ta configuration Caddy. Un bloc isolé est ajouté, une sauvegarde de ton `Caddyfile` est créée, et la configuration est vérifiée avant d'être rechargée. Tes autres sites ne sont pas modifiés, et Caddy gère le certificat tout seul.
- **Aucun serveur web** : le script installe Nginx et Let's Encrypt.
- **Un autre service** occupe le port 80 (Apache, etc.) : le script s'arrête et te l'indique, sans rien modifier.

Le sous-domaine du live doit être **différent** des domaines déjà utilisés par Caddy. Si le script te le signale, crée un nouveau sous-domaine dans ton DNS et relance avec lui.

### Lire le script avant de le lancer (recommandé)

```bash
curl -fsSLO https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh
less install.sh
sudo bash install.sh live.exemple.fr
```

### Depuis un clone du dépôt

```bash
git clone https://github.com/DaSilva129/DaSilva129-Streamwebsite.git
cd DaSilva129-Streamwebsite
sudo bash install.sh live.exemple.fr
```

## Ce que le script installe

| Élément | Rôle |
|---|---|
| **MediaMTX** (dernière version, téléchargée depuis GitHub) | Reçoit le RTMP d'OBS et le sert en HLS |
| Service **systemd** `mediamtx` | Démarrage automatique au boot, redémarrage en cas de crash |
| **Caddy** (si déjà présent) ou **Nginx** + Let's Encrypt | HTTPS et relais du flux |
| Page de test `https://ton-domaine/` | Lecteur intégrable en iframe |

La clé de stream est générée automatiquement. Elle est conservée si tu relances le script.

## Après l'installation

Le script affiche tes informations. Tu peux les retrouver à tout moment :

```bash
sudo cat /opt/mediamtx/INFOS.txt
```

## Configurer OBS

**Paramètres → Stream** : service « Personnalisé »

| Champ | Valeur |
|---|---|
| Serveur | `rtmp://live.exemple.fr:1935` (adapte le port si tu l'as changé) |
| Clé de stream | celle affichée à la fin de l'installation |

**Paramètres → Sortie** (mode Avancé) :

- Encodeur **x264**, contrôle du débit **CBR**, **4000 kbit/s** (3000 en 720p)
- Intervalle d'images clés : **2 s** (important pour le HLS)
- Préréglage `veryfast`, profil `high`
- Audio AAC 128 kbit/s
- Vidéo : 1920×1080 ou 1280×720, 30 FPS

## Changer le port RTMP

Si le port 1935 est déjà utilisé sur ton serveur, choisis-en un autre (entre 1024 et 65535) :

```bash
curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh | sudo RTMP_PORT=1936 bash -s -- live.exemple.fr
```

Reporte ensuite ce port dans OBS (`rtmp://live.exemple.fr:1936`) et ouvre-le dans le pare-feu de ton hébergeur. Les ports 80 et 443 ne se changent pas : ils servent au HTTPS.

## Afficher le live sur ton site

**Option A, la plus simple : iframe.** Colle ceci dans ta page (sous WordPress : bloc « HTML personnalisé ») :

```html
<iframe src="https://live.exemple.fr/" width="100%"
  style="aspect-ratio:16/9;border:0" allow="autoplay; fullscreen" allowfullscreen></iframe>
```

**Option B : lecteur directement dans ta page.** Indique d'abord ton site à l'installation (voir *Réglages* ci-dessous), puis colle :

```html
<video id="live" controls autoplay muted playsinline style="width:100%"></video>
<script src="https://cdn.jsdelivr.net/npm/hls.js@1"></script>
<script>
  var src = "https://live.exemple.fr/live/index.m3u8";
  var v = document.getElementById("live");
  if (Hls.isSupported()) { var h = new Hls(); h.loadSource(src); h.attachMedia(v); }
  else if (v.canPlayType("application/vnd.apple.mpegurl")) { v.src = src; }
</script>
```

## Réglages

Le domaine est le seul élément nécessaire. Les autres réglages sont facultatifs. Tu peux les passer comme variables avant `bash` :

```bash
curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh | sudo SITE_ORIGIN=https://monsite.fr bash -s -- live.exemple.fr
```

Ou dans un fichier `config.env` si tu as cloné le dépôt (`cp config.env.example config.env`).

| Variable | Rôle | Défaut |
|---|---|---|
| `RTMP_PORT` | Port RTMP pour OBS | `1935` |
| `WEB_MODE` | `caddy` ou `nginx` | détecté automatiquement |
| `CADDYFILE` | Chemin du Caddyfile (si Caddy) | `/etc/caddy/Caddyfile` |
| `SITE_ORIGIN` | Adresse de ton site, pour autoriser le lecteur sur tes pages (ex : `https://monsite.fr`) | tous les sites |
| `STREAM_KEY` | Clé de stream personnalisée (8 à 64 lettres ou chiffres) | générée |
| `MEDIAMTX_VERSION` | Version précise de MediaMTX (ex : `v1.22.1`) | dernière version |
| `CONFIGURE_FIREWALL` | Ouvrir le port RTMP dans `ufw` si `ufw` est actif | `yes` |
| `SKIP_DNS_CHECK` | Ignorer le test DNS (utile derrière Cloudflare) | `no` |

## Commandes utiles

```bash
sudo systemctl status mediamtx        # état du service de streaming
sudo journalctl -u mediamtx -f        # logs en direct (voir la connexion d'OBS)
sudo systemctl restart mediamtx       # redémarrer
sudo cat /opt/mediamtx/INFOS.txt      # retrouver la clé et les liens
```

## Mettre à jour

Relance la même commande d'installation. MediaMTX est mis à jour, ta clé de stream et ton domaine sont conservés. Le mode web de l'installation précédente est repris : si le live tourne avec Caddy, le script n'essaie jamais de basculer sur Nginx à ta place.

Avec Caddy, chaque relance fait une sauvegarde de ton `Caddyfile` (fichiers `Caddyfile.bak-…`, à côté de l'original).

## Changer la clé de stream

Si ta clé a fuité, relance l'installation avec une nouvelle valeur :

```bash
curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh | sudo STREAM_KEY=nouvelle_cle_ici bash -s -- live.exemple.fr
```

Pense ensuite à mettre à jour la clé dans OBS.

## Désinstaller

```bash
curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/uninstall.sh | sudo bash
```

Le script demande de taper `OUI` pour confirmer. Il supprime MediaMTX, le certificat et le bloc du live dans Caddy (ou la config Nginx du live). **Caddy, Nginx et tes autres sites ne sont jamais supprimés.**

## Dépannage

| Problème | Piste |
|---|---|
| « ne pointe vers aucune IP » | Crée l'enregistrement DNS de type A, attends quelques minutes, puis relance |
| « Le port 80 est déjà utilisé par … » | Un service autre que Caddy ou Nginx occupe le port. Arrête-le, ou utilise un serveur web déjà en place |
| « … est déjà utilisé dans Caddy » | Le domaine sert déjà un autre site. Crée un nouveau sous-domaine pour le live |
| « WEB_MODE=caddy demandé, mais Caddy n'écoute pas… » | Caddy est arrêté. Démarre-le : `sudo systemctl start caddy`, puis relance |
| « Le port RTMP 1935 est déjà utilisé… » | Relance avec `RTMP_PORT=1936` (ou un autre port libre) |
| Certificat : Caddy ou Certbot échoue | Le DNS doit pointer vers le serveur, et les ports 80 et 443 doivent être accessibles depuis Internet (y compris le pare-feu de l'hébergeur) |
| OBS ne se connecte pas | Le port RTMP est-il ouvert (serveur et hébergeur) ? La clé est-elle bonne ? Regarde `sudo journalctl -u mediamtx -f` |
| Lecteur bloqué sur « hors ligne » | Intervalle d'images clés à 2 s dans OBS, puis attends 10 secondes après le début du live |
| `/live/index.m3u8` répond 404 | Normal tant qu'OBS n'envoie rien : la playlist n'existe que pendant le live |
| Cloudflare devant le domaine | Mets `SKIP_DNS_CHECK="yes"`. Le RTMP ne passe pas par le proxy Cloudflare : pour OBS, utilise un enregistrement DNS « DNS only » ou l'IP directe |

## Sécurité

- Seule la bonne clé de stream permet de publier. L'URL publique du flux ne la révèle pas : les spectateurs ne reçoivent jamais de redirection ni de message d'erreur qui la contiendraient.
- Le RTMP n'est pas chiffré : ne diffuse pas depuis un réseau non fiable.
- Le script n'active **jamais** `ufw` lui-même : sur un serveur avec d'autres services, cela pourrait bloquer ces services. Si `ufw` est déjà actif, il ajoute seulement les ports nécessaires (RTMP, et 80/443 en mode Nginx).
- Aucune adresse e-mail n'est demandée. Le renouvellement du certificat est automatique.
- La page `https://ton-domaine/` est une page de test publique. Supprime `/var/www/live-demo/index.html` si tu n'en veux pas.

## Capacité (indicatif, serveur 4 vCores / 8 Go / 1 Gbit/s)

Il n'y a **pas de transcodage** : une seule qualité, redistribuée telle quelle. Le CPU et la RAM ne sont pas le facteur limitant, c'est la **bande passante** :

- 1080p à ~4,5 Mbit/s : environ **150 spectateurs** simultanés
- 720p à ~3 Mbit/s : environ **250 spectateurs**
- Au-delà, ou si ton hébergeur limite le trafic mensuel, place un **CDN** devant `/live/`
- Latence normale du HLS : 6 à 10 secondes

## Structure du projet

```
install.sh                  installation complète (une commande)
uninstall.sh                désinstallation
config.env.example          modèle de réglages optionnels
templates/                  modèles MediaMTX, systemd, Nginx, Caddy et lecteur
```

## Licence

MIT, voir [LICENSE](LICENSE).
