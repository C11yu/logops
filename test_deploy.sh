#!/usr/bin/env bash
set -euo pipefail
T=$(mktemp -d /tmp/logops-deploy-mock.XXXXXX)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/proj"/{conf,out,data/logs} "$T/bin"
cp "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/deploy.sh" "$T/proj/deploy.sh"
cat > "$T/proj/.env" <<'EOT'
WEB_PORT=8080
WEB_INTERNAL_PORT=8080
TOP_N=10
DISK_THRESHOLD=80
MEM_THRESHOLD=90
APP_PASSWORD=unit-test-value
HOST_UID=1000
HOST_GID=1000
EOT
printf 'FROM nginx:1.27-alpine AS builder\nFROM nginx:1.27-alpine AS final\n' > "$T/proj/Dockerfile"
printf 'name: logops\n' > "$T/proj/compose.yml"
printf 'fake log\n' > "$T/proj/data/logs/access.log"
cat > "$T/proj/analyze.sh" <<'EOT'
#!/usr/bin/env bash
if [[ ${MOCK_ANALYZE_FAIL:-0} == 1 ]]; then exit 1; fi
if [[ ${MOCK_ANALYZE_STALE:-0} == 1 ]]; then exit 0; fi
if [[ ${MOCK_ANALYZE_BAD_CSV:-0} == 1 ]]; then
    printf 'metric,dimension,value\n' > out/summary.csv
    printf '# report\n' > out/report.md
    exit 0
fi
printf 'metric,dimension,value\ntotal_requests,all,1\n' > out/summary.csv
printf '# report\n' > out/report.md
EOT
cat > "$T/bin/docker" <<'EOT'
#!/usr/bin/env bash
set -euo pipefail
printf 'docker %s\n' "$*" >> "$MOCK_TRACE"
if [[ $1 == "compose" ]]; then
  shift
  case "$1" in
    version) exit 0 ;;
    config) if [[ ${2:-} == "--hash" ]]; then printf 'web %s\n' "${MOCK_CONFIG_HASH:-testhash}"; fi; exit 0 ;;
    ps) if [[ -f $MOCK_STATE ]]; then printf 'container123\n'; fi; exit 0 ;;
    build) if [[ ${MOCK_BUILD_FAIL:-0} == 1 ]]; then exit 1; fi; exit 0 ;;
    up) if [[ ${MOCK_UP_FAIL:-0} == 1 ]]; then printf 'exited\n' > "$MOCK_STATE"; exit 1; fi; printf 'running\n' > "$MOCK_STATE"; exit 0 ;;
    start) printf 'running\n' > "$MOCK_STATE"; exit 0 ;;
    rm) rm -f "$MOCK_STATE"; exit 0 ;;
    stop) printf 'exited\n' > "$MOCK_STATE"; exit 0 ;;
    logs) exit 0 ;;
  esac
fi
if [[ $1 == "inspect" ]]; then
  if [[ $* == *"com.docker.compose.config-hash"* ]]; then printf '%s\n' "${MOCK_CONTAINER_HASH:-testhash}"; exit 0; fi
  if [[ $* == *"com.docker.compose.project.working_dir"* ]]; then printf '%s\n' "${MOCK_DIFFERENT_OWNER:-$MOCK_ROOT}"; exit 0; fi
  if [[ $* == *".State.Status"* ]]; then cat "$MOCK_STATE"; exit 0; fi
  if [[ $* == *".State.Health"* ]]; then printf '%s\n' "${MOCK_HEALTH:-healthy}"; exit 0; fi
fi
case "$1" in
  info) exit 0 ;;
  image) [[ ${MOCK_NO_IMAGE:-0} != 1 ]] ;;
  *) exit 1 ;;
esac
EOT
cat > "$T/bin/curl" <<'EOT'
#!/usr/bin/env bash
if [[ ${MOCK_CURL_FAIL:-0} == 1 ]]; then exit 7; fi
printf '%s' "${MOCK_HTTP:-200}"
EOT
chmod +x "$T/bin/docker" "$T/bin/curl" "$T/proj/deploy.sh"
export PATH="$T/bin:$PATH" MOCK_TRACE="$T/trace" MOCK_STATE="$T/state" MOCK_ROOT="$T/proj"
cd "$T/proj"
check(){ local n="$1" expected="$2"; shift 2; local got=0; "$@" > "$T/out.txt" 2>&1 || got=$?; if [[ "$got" != "$expected" ]]; then echo "FAIL $n expected $expected got $got"; cat "$T/out.txt"; exit 1; fi; echo "PASS $n ($got)"; }
check help 0 ./deploy.sh --help
check bad_arg 2 ./deploy.sh --what
check bad_arg_extra 2 ./deploy.sh --help extra
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; check fresh_ok 0 ./deploy.sh
[[ $(grep -c '^docker compose build --pull=false web$' "$MOCK_TRACE") == 1 ]] || exit 1
[[ $(grep -c '^docker compose up' "$MOCK_TRACE") == 1 ]] || exit 1
: > "$MOCK_TRACE"; check repeat_healthy 0 ./deploy.sh
! grep -q '^docker compose build\|^docker compose up' "$MOCK_TRACE" || { echo 'FAIL unnecessary build/up'; exit 1; }
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_BUILD_FAIL=1 check build_fails 1 ./deploy.sh
[[ ! -f "$MOCK_STATE" ]] || exit 1
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_UP_FAIL=1 check up_fails_cleanup 1 ./deploy.sh
[[ ! -f "$MOCK_STATE" ]] || { echo 'FAIL cleanup after up'; exit 1; }
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_HTTP=503 check bad_health_http_cleanup 1 ./deploy.sh
[[ ! -f "$MOCK_STATE" ]] || { echo 'FAIL cleanup after bad HTTP'; exit 1; }
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_ANALYZE_FAIL=1 check analysis_fails_cleanup 1 ./deploy.sh
[[ ! -f "$MOCK_STATE" ]] || { echo 'FAIL cleanup after analyze'; exit 1; }
rm -f "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_NO_IMAGE=1 check missing_image 1 ./deploy.sh
[[ ! -f "$MOCK_STATE" ]] || exit 1
printf 'running\n' > "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_DIFFERENT_OWNER=/tmp/another-logops check refuses_foreign_container 1 ./deploy.sh
[[ "$(cat "$MOCK_STATE")" == running ]] || { echo 'FAIL foreign container preserved'; exit 1; }
! grep -Eq '^docker compose (build|up|start|rm|stop)\b' "$MOCK_TRACE" || { echo 'FAIL foreign container modified'; exit 1; }
printf 'running\n' > "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_CONFIG_HASH=changed check refuses_config_drift 1 ./deploy.sh
[[ "$(cat "$MOCK_STATE")" == running ]] || { echo 'FAIL drift preserve container'; exit 1; }
! grep -q '^docker compose build\|^docker compose up\|^docker compose start' "$MOCK_TRACE" || { echo 'FAIL drift touched container'; exit 1; }
printf 'running\n' > "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_ANALYZE_STALE=1 check refuses_old_report 1 ./deploy.sh
printf 'running\n' > "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_ANALYZE_BAD_CSV=1 check refuses_missing_total_requests 1 ./deploy.sh
[[ "$(cat "$MOCK_STATE")" == running ]] || { echo 'FAIL existing container preserved'; exit 1; }
printf 'exited\n' > "$MOCK_STATE"; : > "$MOCK_TRACE"; MOCK_HTTP=503 check old_stopped_restore 1 ./deploy.sh
[[ "$(cat "$MOCK_STATE")" == exited ]] || { echo 'FAIL old stopped restore'; exit 1; }
! grep -q '^docker compose build\|^docker compose up' "$MOCK_TRACE" || { echo 'FAIL stopped container replaced'; exit 1; }
grep -q '^docker compose start' "$MOCK_TRACE" || { echo 'FAIL stopped container not started'; exit 1; }
sed -i 's/WEB_PORT=8080/WEB_PORT=xyz/' .env
check invalid_port 1 ./deploy.sh
sed -i 's/WEB_PORT=xyz/WEB_PORT=8080/' .env
: > .env
check missing_settings 1 ./deploy.sh
printf 'ALL MOCK TESTS PASSED\n'
