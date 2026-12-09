#!/usr/bin/env bash
# =============================================================================
#  Désinstalle le live : MediaMTX, la config du live (Nginx ou Caddy) et le certificat.
#  Usage :   sudo bash uninstall.sh
#  Sans clone :  curl -fsSL https://raw.githubusercontent.com/DaSilva129/DaSilva129-Streamwebsite/main/uninstall.sh \
#                  | sudo bash -s -- --yes
#  Caddy et tes autres sites ne sont jamais supprimés : seul le bloc du live est retiré.
# =============================================================================
set -uo pipefail

INSTALL_DIR="/opt/mediamtx"
DEMO_DIR="/var/www/live-demo"
NGINX_SITE="live-stream"
LOG_DIR="/var/log/live-stream-kit"
CADDY_BEGIN="# >>> live-stream-kit : début (géré par install.sh) >>>"
CADDY_END="# <<< live-stream-kit : fin <<<"

[[ $EUID -eq 0 ]] || { echo "Lance ce script avec sudo."; exit 1; }

if [[ "${1:-}" != "--yes" ]]; then
  echo "Cela supprime MediaMTX, la config du live et son certificat HTTPS."
  echo "(Nginx, Caddy, tes autres sites et les ports 22/80/443 ne sont pas touchés.)"
  answer=""
  if (exec </dev/tty) 2>/dev/null; then
    read -rp "Tape OUI pour continuer : " answer </dev/tty || true
  else
    echo "Aucun terminal disponible : relance avec --yes pour confirmer."
    exit 1
  fi
  [[ "$answer" == "OUI" ]] || { echo "Annulé."; exit 0; }
fi

DOMAIN=""; WEB_MODE="nginx"; CADDYFILE=""; RTMP_PORT="1935"
if [[ -f "$INSTALL_DIR/install.env" ]]; then
  DOMAIN="$(sed -n 's/^DOMAIN=//p' "$INSTALL_DIR/install.env" | head -n1)"
  WEB_MODE="$(sed -n 's/^WEB_MODE=//p' "$INSTALL_DIR/install.env" | head -n1)"
  CADDYFILE="$(sed -n 's/^CADDYFILE=//p' "$INSTALL_DIR/install.env" | head -n1)"
  RTMP_PORT="$(sed -n 's/^RTMP_PORT=//p' "$INSTALL_DIR/install.env" | head -n1)"
  WEB_MODE="${WEB_MODE:-nginx}"; RTMP_PORT="${RTMP_PORT:-1935}"
fi

echo "[1/6] Retrait du live de la configuration web..."
if [[ "$WEB_MODE" == "caddy" && -n "$CADDYFILE" && -f "$CADDYFILE" ]]; then
  backup="${CADDYFILE}.bak-uninstall-$(date +%Y%m%d-%H%M%S)"
  tmp="$(mktemp)"
  cp -a "$CADDYFILE" "$backup"
  awk -v b="$CADDY_BEGIN" -v e="$CADDY_END" '$0==b{s=1;next} $0==e{s=0;next} !s' "$CADDYFILE" > "$tmp"
  cat "$tmp" > "$CADDYFILE"
  if caddy validate --config "$CADDYFILE" --adapter caddyfile >/dev/null 2>&1; then
    systemctl reload caddy 2>/dev/null || true
    echo "      Bloc du live retiré, Caddy rechargé (sauvegarde : $backup)"
  else
    cat "$backup" > "$CADDYFILE"
    echo "      Configuration invalide après retrait : restaurée. Retire le bloc à la main (sauvegarde : $backup)"
  fi
  rm -f "$tmp"
else
  rm -f "/etc/nginx/sites-enabled/$NGINX_SITE" "/etc/nginx/sites-available/$NGINX_SITE"
  if systemctl is-active --quiet nginx; then
    nginx -t 2>/dev/null && systemctl reload nginx
  fi
fi

echo "[2/6] Arrêt du service..."
systemctl stop mediamtx 2>/dev/null || true
systemctl disable mediamtx 2>/dev/null || true
rm -f /etc/systemd/system/mediamtx.service
systemctl daemon-reload

echo "[3/6] Suppression de la page de test..."
rm -rf "$DEMO_DIR"

echo "[4/6] Suppression du certificat (mode Nginx uniquement)..."
if [[ "$WEB_MODE" == "nginx" && -n "$DOMAIN" ]]; then
  certbot delete --cert-name "$DOMAIN" --non-interactive 2>/dev/null || true
fi

echo "[5/6] Suppression des fichiers MediaMTX..."
rm -rf "$INSTALL_DIR" "$LOG_DIR"
id mediamtx &>/dev/null && userdel mediamtx 2>/dev/null

echo "[6/6] Fermeture du port RTMP ($RTMP_PORT) dans ufw si présent..."
ufw delete allow "${RTMP_PORT}/tcp" >/dev/null 2>&1 || true

echo "Terminé."
