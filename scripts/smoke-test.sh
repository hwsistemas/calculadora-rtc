#!/usr/bin/env bash
set -euo pipefail

RR_PORT="${RR_PORT:-8080}"
SN_PORT="${SN_PORT:-8082}"
RR_HEALTH_PORT="${RR_HEALTH_PORT:-9101}"
SN_HEALTH_PORT="${SN_HEALTH_PORT:-9103}"
TIMEOUT_SEC="${TIMEOUT_SEC:-120}"

PYTHON_BIN=""
for candidate in python3 python; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c "import json, decimal" >/dev/null 2>&1; then
    PYTHON_BIN="$candidate"
    break
  fi
done

if [ -z "$PYTHON_BIN" ]; then
  echo "ERRO: python3 ou python funcional é obrigatório para validar respostas JSON." >&2
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "--- Aguardando healthchecks (9101 e 9103) até ${TIMEOUT_SEC}s..."
deadline=$((SECONDS + TIMEOUT_SEC))
while true; do
  h1="$(curl -fsS "http://127.0.0.1:${RR_HEALTH_PORT}/health" 2>/dev/null || true)"
  h2="$(curl -fsS "http://127.0.0.1:${SN_HEALTH_PORT}/health" 2>/dev/null || true)"
  if [[ "$h1" == *"UP"* && "$h2" == *"UP"* ]]; then
    echo "Health Regime Regular  (${RR_HEALTH_PORT}): $h1"
    echo "Health Simples Nacional (${SN_HEALTH_PORT}): $h2"
    break
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "ERRO: timeout aguardando healthchecks." >&2
    echo "Último health Regime Regular  : $h1" >&2
    echo "Último health Simples Nacional: $h2" >&2
    exit 1
  fi
  sleep 2
done

echo "--- Validando endpoints /versao..."
curl -fsS "http://127.0.0.1:${RR_PORT}/api/calculadora/dados-abertos/versao" > "$TMP/versao-rr.json"
curl -fsS "http://127.0.0.1:${SN_PORT}/api/versao" > "$TMP/versao-sn.json"

"$PYTHON_BIN" - "$TMP/versao-rr.json" "$TMP/versao-sn.json" <<'PY'
import json, sys

rr = json.load(open(sys.argv[1], encoding="utf-8"))
sn = json.load(open(sys.argv[2], encoding="utf-8"))
assert rr.get("versaoApp") and rr.get("versaoDb"), f"Versão RR inválida: {rr}"
assert sn.get("versaoApp") and sn.get("versaoDb"), f"Versão SN inválida: {sn}"
print(f"Regime Regular  versaoApp={rr['versaoApp']} versaoDb={rr['versaoDb']}")
print(f"Simples Nacional versaoApp={sn['versaoApp']} versaoDb={sn['versaoDb']}")
PY

echo "--- Golden test: Regime Regular (observabilidade)..."
curl -fsS -X POST "http://127.0.0.1:${RR_PORT}/api/calculadora/observabilidade/regime-geral" \
  -H 'Content-Type: application/json' \
  -d '{"id":"smoke","versao":"0.0.1","dhFatoGerador":"2026-01-01T09:50:05-03:00","municipio":4314902,"itens":[{"numero":1,"ncm":"24021000","cst":"000","cClassTrib":"000001","baseCalculo":200,"quantidade":1,"unidade":"VN"}]}' \
  > "$TMP/regime.json"

"$PYTHON_BIN" - "$TMP/regime.json" <<'PY'
import json, sys
from decimal import Decimal

d = json.load(open(sys.argv[1], encoding="utf-8"))
g = d["objetos"][0]["tribCalc"]["IBSCBS"]["gIBSCBS"]
assert Decimal(str(g["vBC"])) == Decimal("200.00"), g
assert Decimal(str(g["gCBS"]["vCBS"])) == Decimal("1.80"), g
print(f"Regime Regular golden test OK: vBC={g['vBC']} vCBS={g['gCBS']['vCBS']}")
PY

echo "--- Golden test: Simples Nacional (nao-assistido)..."
curl -fsS -X POST "http://127.0.0.1:${SN_PORT}/api/calculadora/observabilidade/simples-nacional/nao-assistido" \
  -H 'Content-Type: application/json' \
  -d '{"id":"op-1","versao":"3.0.0","data":"2027-03-15","tpDoc":"91","opSimpNac":"3","regApIBSCBSSN":"1","regApTribSN":"1","aliquotasEfetivas":{"fatorR":true,"anexoIII":{"pCBSSN":"2.2154","pIBSSN":"0.0257"}},"itens":[{"numero":1,"cAtivSN":"07","cClassTrib":"000001","baseCalculo":"10000.00","tribISSQN":"1","tpRetISSQN":"1"}]}' \
  > "$TMP/simples.json"

"$PYTHON_BIN" - "$TMP/simples.json" <<'PY'
import json, sys
from decimal import Decimal

d = json.load(open(sys.argv[1], encoding="utf-8"))
t = d["objetos"][0]["tribCalc"]
assert Decimal(str(t["vCBSSN"])) == Decimal("222.00"), t
assert Decimal(str(t["vIBSSN"])) == Decimal("3.00"), t
assert Decimal(str(t["totalItem"])) == Decimal("225.00"), t
print(f"Simples Nacional golden test OK: vCBSSN={t['vCBSSN']} vIBSSN={t['vIBSSN']} totalItem={t['totalItem']}")
PY

echo "Todos os smoke tests passaram com sucesso."
