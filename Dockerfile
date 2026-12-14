# Single Nginx container (M4, multi-stage)
# Stage 1: validate static assets and templates (offline, no extra packages)
# Stage 2: runtime image with only the files needed at runtime
# Build: docker build -t logops-web:1.27 .

# ---------- Stage 1: build-time validation ----------
FROM nginx:1.27-alpine AS builder

WORKDIR /src

COPY web/ ./web/
COPY templates/ ./templates/
COPY entrypoint.sh ./entrypoint.sh

RUN set -eu; \
    test -f web/index.html; \
    test -f web/style.css; \
    test -f web/app.js; \
    test -f templates/nginx.conf.tpl; \
    test -f templates/default.conf.tpl; \
    test -f entrypoint.sh; \
    grep -q '__WEB_INTERNAL_PORT__' templates/nginx.conf.tpl; \
    grep -q '__WEB_INTERNAL_PORT__' templates/default.conf.tpl; \
    chmod 0755 entrypoint.sh

# ---------- Stage 2: runtime ----------
FROM nginx:1.27-alpine AS final

# Fallback internal port; overridden by WEB_INTERNAL_PORT at runtime
ENV WEB_INTERNAL_PORT=8080
# Nginx config templates (contain __WEB_INTERNAL_PORT__ placeholder)
COPY --from=builder /src/templates/nginx.conf.tpl   /etc/nginx/templates/nginx.conf.tpl
COPY --from=builder /src/templates/default.conf.tpl /etc/nginx/templates/default.conf.tpl

# Entrypoint: render templates into /tmp, then exec nginx
COPY --from=builder /src/entrypoint.sh /usr/local/bin/entrypoint.sh

# Static dashboard assets baked into the image (out/ is mounted as /data, CSV only)
COPY --from=builder /src/web/ /usr/share/nginx/html/

EXPOSE 8080

# Healthcheck defined here so plain docker run also reports health
HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

# Start with the rendered main config, do not rewrite /etc/nginx/nginx.conf
CMD ["nginx", "-c", "/tmp/nginx/conf/nginx.conf", "-g", "daemon off;"]
