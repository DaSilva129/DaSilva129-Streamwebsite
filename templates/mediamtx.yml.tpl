# Configuration MediaMTX générée par install.sh (ne pas éditer à la main :
# relance install.sh pour la régénérer).
logLevel: info

# Protocoles inutiles désactivés. MoQ est activé par défaut dans les versions
# récentes de MediaMTX et écoute publiquement sur les ports 8892/8893 : on le coupe.
rtsp: no
webrtc: no
srt: no
moq: no

# Entrée : OBS publie en RTMP (port défini par RTMP_PORT, 1935 par défaut)
rtmp: yes
rtmpAddress: :__RTMP_PORT__

# Sortie : HLS, écouté uniquement en local (Nginx fait le relais en HTTPS)
hls: yes
hlsAddress: 127.0.0.1:8888
hlsVariant: mpegts
hlsSegmentDuration: 2s
hlsSegmentCount: 7

# Seul ce chemin accepte une publication : la clé de stream.
# Pas de "all_others" : toute autre tentative de publication est refusée.
paths:
  __STREAM_KEY__:
