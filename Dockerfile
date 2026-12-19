# Single Nginx container (M4, multi-stage)
# Stage 1: validate static assets and templates (offline, no extra packages)
# Stage 2: runtime image with only the files needed at runtime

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
    sed 's/#.*//' templates/default.conf.tpl | grep -q '__WEB_INTERNAL_PORT__'; \
    chmod 0755 entrypoint.sh; \
    find web templates -type d -exec chmod 0755 {} +; \
    find web templates -type f -exec chmod 0644 {} +

# ---------- Stage 2: runtime ----------
FROM nginx:1.27-alpine AS final

# Fallback internal port; overridden by WEB_INTERNAL_PORT at runtime
ENV WEB_INTERNAL_PORT=8080

COPY --from=builder /src/templates/nginx.conf.tpl   /etc/nginx/templates/nginx.conf.tpl
COPY --from=builder /src/templates/default.conf.tpl /etc/nginx/templates/default.conf.tpl
COPY --from=builder /src/entrypoint.sh             /usr/local/bin/entrypoint.sh
COPY --from=builder /src/web/                       /usr/share/nginx/html/

# Non-root friendly: read-only resources are root-owned but world-readable,
# entrypoint is executable; every writable path goes to /tmp or a bind mount.
RUN set -eu; \
    chmod 0755 /usr/local/bin/entrypoint.sh; \
    find /etc/nginx/templates -type d -exec chmod 0755 {} +; \
    find /etc/nginx/templates -type f -exec chmod 0644 {} +; \
    find /usr/share/nginx/html -type d -exec chmod 0755 {} +; \
    find /usr/share/nginx/html -type f -exec chmod 0644 {} +; \
    test -r /etc/nginx/templates/nginx.conf.tpl; \
    test -r /etc/nginx/templates/default.conf.tpl; \
    test -r /usr/share/nginx/html/index.html; \
    test -x /usr/local/bin/entrypoint.sh

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=3s --retries=3 --start-period=10s \
  CMD wget -q -O /dev/null "http://127.0.0.1:${WEB_INTERNAL_PORT}/health" || exit 1

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

CMD ["nginx", "-c", "/tmp/nginx/conf/nginx.conf", "-g", "daemon off;"]
