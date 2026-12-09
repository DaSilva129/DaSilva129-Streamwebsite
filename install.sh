#!/usr/bin/env bash
# =============================================================================
#  DaSilva129-Streamwebsite : serveur de live RTMP -> HLS en HTTPS
#  MediaMTX + Nginx (ou Caddy déjà en place) + Let's Encrypt, sur Ubuntu / Debian.
#
#  Installation en UNE commande, sans aucune question :
#    curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/install.sh \
#      | sudo bash -s -- live.exemple.fr
#
#  Ou depuis un clone du dépôt :
#    sudo bash install.sh live.exemple.fr
#
#  Si Caddy tourne déjà sur ce serveur, le live s'y ajoute automatiquement,
#  sans toucher à tes autres sites. Relancer le script met à jour MediaMTX
#  et conserve ta clé de stream.
# =============================================================================
set -Eeuo pipefail

REPO="${REPO:-DaSilva129/DaSilva129-Streamwebsite}"
BRANCH="${BRANCH:-main}"
ARCHIVE_URL="${ARCHIVE_URL:-https://github.com/${REPO}/archive/refs/heads/${BRANCH}.tar.gz}"

INSTALL_DIR="/opt/mediamtx"
DEMO_DIR="/var/www/live-demo"
NGINX_SITE="live-stream"
LOG_DIR="/var/log/live-stream-kit"
CADDY_BEGIN="# >>> live-stream-kit : début (géré par install.sh) >>>"
CADDY_END="# <<< live-stream-kit : fin <<<"
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
APT_OPTS=(-y -q -o DPkg::Lock::Timeout=300
          -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

log()  { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ OK ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[ERREUR]\033[0m %s\n' "$*" >&2; exit 1; }
step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
trap 'die "Échec à la ligne ${LINENO}. Lis les messages ci-dessus pour comprendre pourquoi."' ERR

# Lance une commande en silence ; en cas d'échec, affiche la fin du log
run_quiet() {
  local logfile="$1"; shift
  if ! "$@" >>"$logfile" 2>&1; then
    tail -n 20 "$logfile" >&2
    die "Échec de : $* (log complet : $logfile)"
  fi
}

# Processus qui écoute sur un port (chaîne vide si personne n'écoute)
owner_of() { ss -H -ltnp "sport = :$1" 2>/dev/null | head -n1 || true; }
# Nom du processus, extrait de la sortie de ss
proc_of()  { grep -oE '"[^"]+"' <<<"$1" | head -n1 | tr -d '"' || true; }

# Remplace les marqueurs __XXX__ d'un modèle
render() {
  sed -e "s|__DOMAIN__|${DOMAIN}|g" \
      -e "s|__STREAM_KEY__|${STREAM_KEY}|g" \
      -e "s|__CORS_ORIGIN__|${CORS_ORIGIN}|g" \
      -e "s|__HLS_URL__|https://${DOMAIN}/live/index.m3u8|g" \
      -e "s|__RTMP_PORT__|${RTMP_PORT}|g" \
      "$1" > "$2"
}

# Contenu d'un Caddyfile sans notre bloc (sur stdout)
strip_caddy_block() {
  awk -v b="$CADDY_BEGIN" -v e="$CADDY_END" '$0==b{s=1;next} $0==e{s=0;next} !s' "$1"
}

# Attend que le HTTPS du domaine réponde (certificat obtenu)
wait_https() {
  local _
  for _ in $(seq 1 "${HTTPS_TRIES:-30}"); do
    if curl -fsS -o /dev/null --max-time 10 "https://${DOMAIN}/"; then
      return 0
    fi
    sleep 3
  done
  return 1
}

usage() {
  cat <<USAGE
Usage : sudo bash install.sh [domaine]

  domaine   Nom de domaine du live, ex : live.exemple.fr
            (son enregistrement DNS A doit déjà pointer vers ce serveur)

Réglages optionnels (config.env ou variables d'environnement) :
  RTMP_PORT          port RTMP pour OBS (défaut 1935)
  WEB_MODE           nginx ou caddy (défaut : détecté automatiquement)
  CADDYFILE          chemin du Caddyfile, si Caddy est utilisé
  SITE_ORIGIN, STREAM_KEY, MEDIAMTX_VERSION, CONFIGURE_FIREWALL, SKIP_DNS_CHECK
USAGE
}

DOMAIN_ARG=""
for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    -*) die "Option inconnue : $arg (voir sudo bash install.sh --help)" ;;
    *)  DOMAIN_ARG="$arg" ;;
  esac
done

[[ $EUID -eq 0 ]] || die "Lance le script avec sudo, ex : sudo bash install.sh live.exemple.fr"

# --------------------------------------------------------------------------- 0
# Trouver les modèles. Lancé via « curl ... | bash », le script n'a pas le dossier
# du projet à côté de lui : on télécharge le projet depuis GitHub, puis on relance.
SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

if [[ -z "$SCRIPT_DIR" || ! -f "$SCRIPT_DIR/templates/mediamtx.yml.tpl" ]]; then
  step "Téléchargement du projet (${REPO}, branche ${BRANCH})"
  if ! command -v curl >/dev/null 2>&1 || ! command -v tar >/dev/null 2>&1; then
    apt-get update -y -q >/dev/null
    apt-get install -y -q curl tar ca-certificates >/dev/null
  fi
  BOOT_DIR="$(mktemp -d)"
  if ! curl -fsSL --retry 3 "$ARCHIVE_URL" | tar -xz -C "$BOOT_DIR" --strip-components=1; then
    die "Impossible de télécharger le projet depuis $ARCHIVE_URL. Vérifie la connexion et le nom du dépôt."
  fi
  ok "Projet téléchargé"
  if bash "$BOOT_DIR/install.sh" "$@"; then rc=0; else rc=$?; fi
  rm -rf "$BOOT_DIR"
  exit "$rc"
fi

# --------------------------------------------------------------------------- 1
step "Vérifications"
[[ -r /etc/os-release ]] || die "Système non reconnu."
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}" in
  ubuntu|debian) ;;
  *) die "Système non supporté (${ID:-inconnu}). Ubuntu ou Debian requis." ;;
esac
command -v systemctl >/dev/null || die "systemd est requis."
ok "Système : ${PRETTY_NAME:-$ID}"

# --------------------------------------------------------------------------- 2
step "Configuration"
if [[ -f "$SCRIPT_DIR/config.env" ]]; then
  # tr -d '\r' : tolère un fichier édité sous Windows
  # shellcheck disable=SC1090
  source <(tr -d '\r' < "$SCRIPT_DIR/config.env")
  log "Réglages lus dans config.env"
fi

# Priorité : argument > variable d'environnement > config.env
DOMAIN="${DOMAIN_ARG:-${DOMAIN:-}}"
SITE_ORIGIN="${SITE_ORIGIN:-}"
STREAM_KEY="${STREAM_KEY:-}"
MEDIAMTX_VERSION="${MEDIAMTX_VERSION:-}"
RTMP_PORT="${RTMP_PORT:-1935}"
WEB_MODE="${WEB_MODE:-}"
CADDYFILE="${CADDYFILE:-}"
CONFIGURE_FIREWALL="${CONFIGURE_FIREWALL:-yes}"
SKIP_DNS_CHECK="${SKIP_DNS_CHECK:-no}"

# Relance sans argument : on reprend le domaine de l'installation précédente
if [[ -z "$DOMAIN" && -f "$INSTALL_DIR/install.env" ]]; then
  DOMAIN="$(sed -n 's/^DOMAIN=//p' "$INSTALL_DIR/install.env" | head -n1 || true)"
  [[ -n "$DOMAIN" ]] && log "Domaine repris de l'installation précédente : $DOMAIN"
fi
# Relance : on garde le mode web de l'installation précédente, pour ne jamais
# basculer silencieusement sur Nginx si Caddy est simplement arrêté
if [[ -f "$INSTALL_DIR/install.env" ]]; then
  if [[ -z "$WEB_MODE" ]]; then
    WEB_MODE="$(sed -n 's/^WEB_MODE=//p' "$INSTALL_DIR/install.env" | head -n1 || true)"
    [[ -n "$WEB_MODE" ]] && log "Mode web repris de l'installation précédente : $WEB_MODE"
  fi
  if [[ -z "$CADDYFILE" ]]; then
    CADDYFILE="$(sed -n 's/^CADDYFILE=//p' "$INSTALL_DIR/install.env" | head -n1 || true)"
  fi
fi

# Dernier recours : une seule question, et seulement si un terminal est disponible
if [[ -z "$DOMAIN" ]] && (exec </dev/tty) 2>/dev/null; then
  read -rp "Nom de domaine du live (ex : live.exemple.fr) : " DOMAIN </dev/tty || true
fi

# Nettoyage : on accepte aussi « https://live.exemple.fr/ » en entrée
DOMAIN_INPUT="$DOMAIN"
DOMAIN="${DOMAIN,,}"
DOMAIN="${DOMAIN#http://}"; DOMAIN="${DOMAIN#https://}"; DOMAIN="${DOMAIN%%/*}"
DOMAIN="${DOMAIN//[[:space:]]/}"
SITE_ORIGIN="${SITE_ORIGIN%/}"

re_domain='^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.[a-z]{2,}$'
re_origin='^https?://[A-Za-z0-9.:-]+$'
re_key='^[A-Za-z0-9]{8,64}$'
re_ver='^v[0-9]+\.[0-9]+\.[0-9]+$'

[[ -n "$DOMAIN" ]] || die "Aucun domaine fourni. Relance avec le domaine :
  curl -fsSL https://raw.githubusercontent.com/${REPO}/${BRANCH}/install.sh | sudo bash -s -- live.exemple.fr"
[[ "$DOMAIN" =~ $re_domain ]] || die "Domaine invalide : « $DOMAIN_INPUT ». Exemple : live.exemple.fr"
[[ -z "$SITE_ORIGIN" || "$SITE_ORIGIN" =~ $re_origin ]] || die "SITE_ORIGIN invalide (ex : https://monsite.fr, sans slash final)."
[[ -z "$STREAM_KEY" || "$STREAM_KEY" =~ $re_key ]] || die "STREAM_KEY invalide : 8 à 64 lettres ou chiffres."
[[ -z "$MEDIAMTX_VERSION" || "$MEDIAMTX_VERSION" =~ $re_ver ]] || die "MEDIAMTX_VERSION invalide (ex : v1.22.1)."
[[ -z "$WEB_MODE" || "$WEB_MODE" == nginx || "$WEB_MODE" == caddy ]] || die "WEB_MODE doit valoir nginx ou caddy."
if ! [[ "$RTMP_PORT" =~ ^[0-9]+$ ]] || (( RTMP_PORT < 1024 || RTMP_PORT > 65535 )); then
  die "RTMP_PORT invalide : un nombre entre 1024 et 65535 (1935 par défaut)."
fi

CORS_ORIGIN="${SITE_ORIGIN:-*}"
mkdir -p "$LOG_DIR"
ok "Domaine : $DOMAIN"
ok "Port RTMP pour OBS : $RTMP_PORT"

# --------------------------------------------------------------------------- 3
step "Vérification du DNS"
if [[ "$SKIP_DNS_CHECK" == "yes" ]]; then
  warn "Vérification DNS ignorée (SKIP_DNS_CHECK=yes)"
else
  SERVER_IP="$(curl -4 -fsS --max-time 10 https://api.ipify.org 2>/dev/null \
    || curl -4 -fsS --max-time 10 https://ifconfig.me 2>/dev/null || true)"
  DNS_IP="$(getent ahostsv4 "$DOMAIN" 2>/dev/null | awk 'NR==1{print $1}' || true)"
  TARGET_IP="${SERVER_IP:-adresse IP de ce serveur}"
  if [[ -z "$DNS_IP" ]]; then
    die "$DOMAIN ne pointe vers aucune IP. Crée un enregistrement DNS de type A vers $TARGET_IP, attends quelques minutes, puis relance."
  fi
  if [[ -n "$SERVER_IP" && "$DNS_IP" != "$SERVER_IP" ]]; then
    die "$DOMAIN pointe vers $DNS_IP mais ce serveur a l'IP $SERVER_IP. Corrige l'enregistrement A (ou mets SKIP_DNS_CHECK=\"yes\" si tu passes par un proxy comme Cloudflare)."
  fi
  ok "$DOMAIN -> $DNS_IP"
fi

# --------------------------------------------------------------------------- 4
step "Serveur web existant et ports"
if ! command -v ss >/dev/null 2>&1; then
  run_quiet "$LOG_DIR/apt.log" apt-get update "${APT_OPTS[@]}"
  run_quiet "$LOG_DIR/apt.log" apt-get install "${APT_OPTS[@]}" iproute2
fi
P80="$(proc_of "$(owner_of 80)")"
P443="$(proc_of "$(owner_of 443)")"
P_RTMP="$(proc_of "$(owner_of "$RTMP_PORT")")"

if [[ -z "$WEB_MODE" ]]; then
  case "$P80" in
    "")           WEB_MODE="nginx" ;;
    caddy|nginx)  WEB_MODE="$P80" ;;
    *) die "Le port 80 est déjà utilisé par « $P80 ». Arrête ce service, ou relance avec WEB_MODE=caddy si c'est Caddy." ;;
  esac
fi

if [[ "$WEB_MODE" == "nginx" ]]; then
  [[ -z "$P80" || "$P80" == nginx ]] || die "Le port 80 est pris par « $P80 » : arrête ce service, ou relance avec WEB_MODE=caddy si c'est Caddy."
  [[ -z "$P443" || "$P443" == nginx ]] || die "Le port 443 est pris par « $P443 ». Arrête ce service, ou relance avec WEB_MODE=caddy si c'est Caddy."
  ok "Serveur web : Nginx (installé par le script)"
else
  command -v caddy >/dev/null 2>&1 || die "Caddy n'est pas installé. Installe-le, ou relance avec WEB_MODE=nginx."
  [[ "$P80" == caddy ]] || die "WEB_MODE=caddy demandé, mais Caddy n'écoute pas sur le port 80. Démarre-le : sudo systemctl start caddy"
  if [[ -z "$CADDYFILE" ]]; then
    # shellcheck disable=SC2009
    CADDYFILE="$(ps -o args= -C caddy 2>/dev/null | grep -oE -- '--config [^ ]+' | head -n1 | awk '{print $2}' || true)"
    CADDYFILE="${CADDYFILE:-/etc/caddy/Caddyfile}"
  fi
  [[ -f "$CADDYFILE" ]] || die "Fichier de configuration Caddy introuvable : $CADDYFILE. Indique-le avec CADDYFILE=/chemin/vers/Caddyfile."
  CADDY_USER_CONF="$(strip_caddy_block "$CADDYFILE")"
  esc="${DOMAIN//./\\.}"
  if grep -qE "^[[:space:]]*(https?://)?${esc}([[:space:],{]|\$)" <<<"$CADDY_USER_CONF"; then
    die "$DOMAIN est déjà utilisé dans Caddy pour un autre service. Crée un autre sous-domaine pour le live (dans ton DNS), pointe-le vers ce serveur, puis relance avec lui."
  fi
  ok "Caddy détecté, configuration : $CADDYFILE (tes autres sites ne seront pas modifiés)"
fi

if [[ -n "$P_RTMP" && "$P_RTMP" != mediamtx ]]; then
  die "Le port RTMP $RTMP_PORT est déjà utilisé par « $P_RTMP ». Relance avec un autre port, ex : RTMP_PORT=1936."
fi
ok "Port RTMP $RTMP_PORT disponible"

# --------------------------------------------------------------------------- 5
step "Installation des paquets"
PKGS=(curl tar ufw openssl ca-certificates iproute2)
if [[ "$WEB_MODE" == "nginx" ]]; then
  PKGS+=(nginx certbot python3-certbot-nginx)
fi
run_quiet "$LOG_DIR/apt.log" apt-get update "${APT_OPTS[@]}"
run_quiet "$LOG_DIR/apt.log" apt-get install "${APT_OPTS[@]}" "${PKGS[@]}"
ok "Paquets installés"

# --------------------------------------------------------------------------- 6
step "Clé de stream"
mkdir -p "$INSTALL_DIR"
if [[ -z "$STREAM_KEY" ]]; then
  if [[ -s "$INSTALL_DIR/stream_key" ]]; then
    STREAM_KEY="$(tr -d '[:space:]' < "$INSTALL_DIR/stream_key")"
    log "Clé de stream existante conservée"
  else
    STREAM_KEY="$(openssl rand -hex 16)"
    log "Clé de stream générée automatiquement"
  fi
fi
[[ "$STREAM_KEY" =~ $re_key ]] || die "Clé de stream illisible : supprime $INSTALL_DIR/stream_key puis relance."
printf '%s' "$STREAM_KEY" > "$INSTALL_DIR/stream_key"
chmod 600 "$INSTALL_DIR/stream_key"
ok "Clé de stream prête"

# --------------------------------------------------------------------------- 7
step "Pare-feu (ufw)"
if [[ "$CONFIGURE_FIREWALL" == "yes" ]]; then
  ufw_status="$(ufw status 2>/dev/null || true)"
  if grep -q "Status: active" <<<"$ufw_status"; then
    # ufw est déjà actif : on ajoute seulement nos ports, sans rien retirer
    ufw allow "${RTMP_PORT}/tcp" >/dev/null
    if [[ "$WEB_MODE" == "nginx" ]]; then
      ufw allow 80/tcp >/dev/null
      ufw allow 443/tcp >/dev/null
    fi
    ok "Port ${RTMP_PORT} ouvert dans ufw (pare-feu déjà actif)"
  else
    # Le script n'active JAMAIS ufw : sur un serveur avec d'autres services,
    # l'activer bloquerait tout ce qui n'est pas dans ses règles.
    warn "ufw n'est pas actif : il n'est pas activé par le script, aucun port n'est bloqué localement."
  fi
  warn "Si ton hébergeur a un pare-feu dans son panneau web, ouvre le port ${RTMP_PORT} (TCP) là-bas."
else
  warn "Pare-feu non configuré (CONFIGURE_FIREWALL=no) : ouvre toi-même le port ${RTMP_PORT} (TCP)."
fi

# --------------------------------------------------------------------------- 8
step "MediaMTX (serveur RTMP -> HLS)"
case "$(uname -m)" in
  x86_64|amd64)  ARCH_CANDIDATES=(amd64) ;;
  aarch64|arm64) ARCH_CANDIDATES=(arm64 arm64v8) ;;   # le nom a changé selon les versions
  armv7l)        ARCH_CANDIDATES=(armv7) ;;
  armv6l)        ARCH_CANDIDATES=(armv6) ;;
  *) die "Architecture non supportée : $(uname -m)" ;;
esac

if [[ -z "$MEDIAMTX_VERSION" ]]; then
  # La page « latest » redirige vers la dernière version : pas de limite d'API GitHub
  latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' --max-time 20 \
    https://github.com/bluenviron/mediamtx/releases/latest 2>/dev/null || true)"
  MEDIAMTX_VERSION="${latest_url##*/}"
fi
if [[ ! "$MEDIAMTX_VERSION" =~ $re_ver ]]; then
  MEDIAMTX_VERSION="$(curl -fsS --max-time 20 \
    https://api.github.com/repos/bluenviron/mediamtx/releases/latest 2>/dev/null \
    | grep -m1 '"tag_name"' | cut -d '"' -f 4 || true)"
fi
[[ "$MEDIAMTX_VERSION" =~ $re_ver ]] \
  || die "Impossible de connaître la dernière version de MediaMTX (GitHub injoignable ?). Mets MEDIAMTX_VERSION=\"v1.22.1\" dans config.env."
log "Version : $MEDIAMTX_VERSION"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ARCH=""
for cand in "${ARCH_CANDIDATES[@]}"; do
  url="https://github.com/bluenviron/mediamtx/releases/download/${MEDIAMTX_VERSION}/mediamtx_${MEDIAMTX_VERSION}_linux_${cand}.tar.gz"
  if curl -fsSL --retry 3 "$url" -o "$TMP_DIR/mediamtx.tar.gz" 2>/dev/null; then
    ARCH="$cand"
    break
  fi
done
[[ -n "$ARCH" ]] || die "Téléchargement de MediaMTX ${MEDIAMTX_VERSION} impossible pour l'architecture $(uname -m). Vérifie la connexion ou la version (MEDIAMTX_VERSION)."
ok "Archive téléchargée (${MEDIAMTX_VERSION}, ${ARCH})"

systemctl stop mediamtx 2>/dev/null || true
tar -xzf "$TMP_DIR/mediamtx.tar.gz" -C "$INSTALL_DIR" mediamtx
id mediamtx &>/dev/null || useradd --system --no-create-home --shell /usr/sbin/nologin mediamtx

render "$SCRIPT_DIR/templates/mediamtx.yml.tpl" "$INSTALL_DIR/mediamtx.yml"
# Les anciennes versions de MediaMTX ne connaissent pas l'option « moq » et refusent
# la config : on teste le vrai binaire et on retire cette option seulement si besoin.
probe="$(cd "$TMP_DIR"; timeout 3 "$INSTALL_DIR/mediamtx" "$INSTALL_DIR/mediamtx.yml" 2>&1 || true)"
if grep -q 'unknown field "moq"' <<<"$probe"; then
  sed -i '/^moq:/d' "$INSTALL_DIR/mediamtx.yml"
  warn "Version ${MEDIAMTX_VERSION} sans l'option « moq » : option ignorée"
fi
chown -R root:mediamtx "$INSTALL_DIR"
chmod 750 "$INSTALL_DIR" "$INSTALL_DIR/mediamtx"
chmod 640 "$INSTALL_DIR/mediamtx.yml"
chmod 600 "$INSTALL_DIR/stream_key"
ok "MediaMTX installé dans $INSTALL_DIR"

# --------------------------------------------------------------------------- 9
step "Service systemd"
install -m 644 "$SCRIPT_DIR/templates/mediamtx.service" /etc/systemd/system/mediamtx.service
systemctl daemon-reload
systemctl enable mediamtx >/dev/null 2>&1 || true
systemctl restart mediamtx || true
for _ in $(seq 1 15); do
  systemctl is-active --quiet mediamtx && ss -ltn | grep -q ":${RTMP_PORT} " && break
  sleep 1
done
if ! systemctl is-active --quiet mediamtx || ! ss -ltn | grep -q ":${RTMP_PORT} "; then
  journalctl -u mediamtx -n 30 --no-pager || true
  die "Le service mediamtx ne démarre pas (voir les logs ci-dessus)."
fi
ok "Service mediamtx actif (redémarre tout seul au boot et après un crash)"

# --------------------------------------------------------------------------- 10
if [[ "$WEB_MODE" == "nginx" ]]; then
  step "Nginx et page de test"
  mkdir -p "$DEMO_DIR"
  render "$SCRIPT_DIR/templates/player.html.tpl" "$DEMO_DIR/index.html"
  chmod -R a+rX "$DEMO_DIR"

  NGINX_CONF="/etc/nginx/sites-available/$NGINX_SITE"
  render "$SCRIPT_DIR/templates/nginx-live.conf.tpl" "$NGINX_CONF"
  ln -sf "$NGINX_CONF" "/etc/nginx/sites-enabled/$NGINX_SITE"
  if ! nginx -t 2>"$TMP_DIR/nginx-test.log"; then
    # Serveur sans IPv6 : on retire les écoutes [::] (y compris celles du site par défaut)
    if grep -qF "[::]" "$TMP_DIR/nginx-test.log"; then
      warn "IPv6 indisponible sur ce serveur : Nginx écoute en IPv4 uniquement"
      shopt -s nullglob
      for site in /etc/nginx/sites-available/*; do
        [[ -f "$site" ]] && sed -i "/listen \[::\]/d" "$site"
      done
      shopt -u nullglob
    fi
    if ! nginx -t 2>"$TMP_DIR/nginx-test.log"; then
      cat "$TMP_DIR/nginx-test.log" >&2
      die "Configuration Nginx invalide (voir ci-dessus)."
    fi
  fi
  systemctl enable nginx >/dev/null 2>&1 || true
  systemctl reload nginx 2>/dev/null || systemctl restart nginx
  ok "Nginx configuré"

  step "Certificat HTTPS (Let's Encrypt, sans e-mail)"
  # --keep-until-expiring : relancer le script ne redemande pas de certificat
  # (évite d'épuiser le quota Let's Encrypt). Aucun e-mail n'est demandé.
  CERT_LOG="$LOG_DIR/certbot.log"
  if ! certbot --nginx -d "$DOMAIN" --agree-tos --non-interactive --redirect \
        --keep-until-expiring --register-unsafely-without-email >"$CERT_LOG" 2>&1; then
    tail -n 15 "$CERT_LOG" >&2
    die "Certbot a échoué. Vérifie que $DOMAIN pointe vers ce serveur et que le port 80 est accessible depuis Internet, puis relance : sudo bash install.sh $DOMAIN"
  fi
  ok "HTTPS activé (renouvellement automatique)"
  if wait_https; then
    ok "https://${DOMAIN}/ répond"
  else
    warn "https://${DOMAIN}/ ne répond pas encore. Réessaie dans une minute."
  fi
else
  step "Caddy : ajout du live (tes autres sites ne sont pas modifiés)"
  mkdir -p "$DEMO_DIR"
  render "$SCRIPT_DIR/templates/player.html.tpl" "$DEMO_DIR/index.html"
  chmod -R a+rX "$DEMO_DIR"
  render "$SCRIPT_DIR/templates/caddy-live.caddy.tpl" "$TMP_DIR/live.caddy"

  # Sauvegarde, puis remplacement de notre seul bloc. Rien d'autre n'est modifié.
  CADDY_BACKUP="${CADDYFILE}.bak-$(date +%Y%m%d-%H%M%S)"
  cp -a "$CADDYFILE" "$CADDY_BACKUP"
  ok "Sauvegarde de ta configuration : $CADDY_BACKUP"
  {
    strip_caddy_block "$CADDY_BACKUP"
    printf '\n%s\n' "$CADDY_BEGIN"
    cat "$TMP_DIR/live.caddy"
    printf '%s\n' "$CADDY_END"
  } > "$TMP_DIR/Caddyfile.new"
  cat "$TMP_DIR/Caddyfile.new" > "$CADDYFILE"

  if ! caddy validate --config "$CADDYFILE" --adapter caddyfile >"$TMP_DIR/caddy-check.log" 2>&1; then
    cat "$CADDY_BACKUP" > "$CADDYFILE"
    cat "$TMP_DIR/caddy-check.log" >&2
    die "La configuration Caddy avec le live n'est pas valide. Ta configuration d'origine a été restaurée."
  fi
  if ! systemctl reload caddy >"$TMP_DIR/caddy-reload.log" 2>&1; then
    cat "$CADDY_BACKUP" > "$CADDYFILE"
    systemctl reload caddy >/dev/null 2>&1 || true
    cat "$TMP_DIR/caddy-reload.log" >&2
    die "Caddy n'a pas pu recharger la configuration. Ta configuration d'origine a été restaurée."
  fi
  ok "Caddy rechargé"
  if wait_https; then
    ok "https://${DOMAIN}/ répond (certificat géré par Caddy)"
  else
    warn "https://${DOMAIN}/ ne répond pas encore : Caddy obtient le certificat en quelques secondes à une minute. Réessaie ensuite."
  fi
fi

# --------------------------------------------------------------------------- 11
step "Finalisation"
{
  printf 'DOMAIN=%s\n' "$DOMAIN"
  printf 'WEB_MODE=%s\n' "$WEB_MODE"
  printf 'CADDYFILE=%s\n' "$CADDYFILE"
  printf 'RTMP_PORT=%s\n' "$RTMP_PORT"
} > "$INSTALL_DIR/install.env"
chmod 600 "$INSTALL_DIR/install.env"

if [[ "$WEB_MODE" == "caddy" ]]; then
  WEB_LINE="Caddy ($CADDYFILE) : le HTTPS est géré par Caddy"
else
  WEB_LINE="Nginx + Let's Encrypt"
fi

cat > "$INSTALL_DIR/INFOS.txt" <<INFO
=== Live Stream Kit : informations ===

OBS > Paramètres > Stream > Service « Personnalisé »
  Serveur       : rtmp://${DOMAIN}:${RTMP_PORT}
  Clé de stream : ${STREAM_KEY}

Lien du flux HLS (lecteurs)  : https://${DOMAIN}/live/index.m3u8
Page de test / lecteur       : https://${DOMAIN}/
Serveur web                  : ${WEB_LINE}

Intégrer sur ton site (iframe) :
  <iframe src="https://${DOMAIN}/" width="100%" style="aspect-ratio:16/9;border:0" allow="autoplay; fullscreen" allowfullscreen></iframe>
INFO
chmod 600 "$INSTALL_DIR/INFOS.txt"

printf '\n\033[1;32m============================================================\033[0m\n'
printf '\033[1;32m  INSTALLATION TERMINÉE\033[0m\n'
printf '\033[1;32m============================================================\033[0m\n'
cat "$INSTALL_DIR/INFOS.txt"
printf '\n(Sauvegardé dans %s/INFOS.txt. Pour le retrouver : sudo cat %s/INFOS.txt)\n' "$INSTALL_DIR" "$INSTALL_DIR"
