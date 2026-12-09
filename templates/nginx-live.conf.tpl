# Généré par install.sh (ne pas éditer à la main : relance install.sh).
server {
    listen 80;
    listen [::]:80;
    server_name __DOMAIN__;

    # Page de test / lecteur, intégrable en iframe
    root /var/www/live-demo;
    index index.html;

    location / {
        try_files $uri $uri/ =404;
    }

    # Flux HLS public. Le vrai chemin côté MediaMTX contient la clé de stream :
    # Nginx fait la traduction, et le spectateur ne voit jamais la clé.
    location /live/ {
        # MediaMTX 1.22+ répond 302 + cookie tant que la requête ne porte pas
        # ce paramètre. Nginx l'ajoute côté serveur : aucune redirection, et les
        # spectateurs n'ont besoin d'aucun cookie (utile pour les iframes).
        rewrite ^/live/(.*)$ /__STREAM_KEY__/$1?cookieCheck=1 break;
        proxy_pass http://127.0.0.1:8888;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_buffering off;

        # Filet de sécurité : aucune redirection ne doit révéler le chemin réel
        proxy_redirect ~^/__STREAM_KEY__/(.*)$ /live/$1;
        proxy_hide_header Set-Cookie;
        proxy_hide_header Access-Control-Allow-Origin;
        proxy_hide_header Cache-Control;

        # Les erreurs de MediaMTX contiennent le chemin réel (donc la clé) :
        # on les remplace par un message neutre, en gardant le code HTTP
        proxy_intercept_errors on;
        error_page 400 401 403 404 405 409 429 500 502 503 504 = @flux_indisponible;

        add_header Access-Control-Allow-Origin "__CORS_ORIGIN__" always;
        add_header Cache-Control "no-cache" always;
    }

    location @flux_indisponible {
        default_type text/plain;
        return 404 "Flux indisponible\n";
    }
}
