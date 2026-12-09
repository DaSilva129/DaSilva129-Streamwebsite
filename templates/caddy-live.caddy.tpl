__DOMAIN__ {
    # Flux HLS public : la clé de stream reste cachée derrière /live/
    # (handle_path retire le préfixe /live avant la réécriture)
    handle_path /live/* {
        # MediaMTX 1.22+ exige ce paramètre (contrôle par cookie) : Caddy l'ajoute côté serveur
        rewrite * /__STREAM_KEY__{path}?cookieCheck=1&{query}
        reverse_proxy 127.0.0.1:8888 {
            flush_interval -1
            header_down -Set-Cookie
            header_down -Access-Control-Allow-Origin
            header_down -Cache-Control
            header_down Location "^/__STREAM_KEY__/" "/live/"
            # Les erreurs de MediaMTX contiennent le chemin réel, donc la clé :
            # on remplace leur contenu par un message neutre, en gardant le code HTTP
            @erreur status 4xx 5xx
            handle_response @erreur {
                respond "Flux indisponible" 404
            }
        }
        header Access-Control-Allow-Origin "__CORS_ORIGIN__"
        header Cache-Control "no-cache"
    }

    # Tout le reste : page de test / lecteur, intégrable en iframe
    handle {
        root * /var/www/live-demo
        file_server
    }
}
