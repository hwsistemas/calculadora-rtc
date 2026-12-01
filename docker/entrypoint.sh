#!/usr/bin/env bash
set -euo pipefail

PROFILE="${SPRING_PROFILES_ACTIVE:-offline}"
RR_OPTS="${REGIME_REGULAR_JAVA_OPTS:--XX:MaxRAMPercentage=45 -Djava.net.preferIPv4Stack=true}"
SN_OPTS="${SIMPLES_NACIONAL_JAVA_OPTS:--XX:MaxRAMPercentage=35 -Djava.net.preferIPv4Stack=true}"

PID_RR=""
PID_SN=""
SHUTTING_DOWN=0

shutdown() {
  if [ "$SHUTTING_DOWN" -eq 1 ]; then
    return
  fi
  SHUTTING_DOWN=1
  echo "[entrypoint] Encerrando APIs..."
  for pid in "$PID_RR" "$PID_SN"; do
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done
  wait "$PID_RR" 2>/dev/null || true
  wait "$PID_SN" 2>/dev/null || true
}

trap 'shutdown; exit 0' INT TERM

echo "[entrypoint] Iniciando api-regime-geral (perfil: $PROFILE, opts: $RR_OPTS)..."
# shellcheck disable=SC2086
java $RR_OPTS -jar /app/api-regime-geral.jar --spring.profiles.active="$PROFILE" \
  > >(sed -u 's/^/[regime-regular] /') \
  2> >(sed -u 's/^/[regime-regular] /' >&2) &
PID_RR=$!

echo "[entrypoint] Iniciando api-simples-nacional (perfil: $PROFILE, opts: $SN_OPTS)..."
# shellcheck disable=SC2086
java $SN_OPTS -jar /app/api-simples-nacional.jar --spring.profiles.active="$PROFILE" \
  > >(sed -u 's/^/[simples-nacional] /') \
  2> >(sed -u 's/^/[simples-nacional] /' >&2) &
PID_SN=$!

while true; do
  if ! kill -0 "$PID_RR" 2>/dev/null; then
    echo "[entrypoint] ERRO: api-regime-geral (PID $PID_RR) encerrou inesperadamente." >&2
    shutdown
    exit 1
  fi
  if ! kill -0 "$PID_SN" 2>/dev/null; then
    echo "[entrypoint] ERRO: api-simples-nacional (PID $PID_SN) encerrou inesperadamente." >&2
    shutdown
    exit 1
  fi
  sleep 2
done
