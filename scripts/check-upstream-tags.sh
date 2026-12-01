#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT/upstream-versions.env"
GITHUB_OUTPUT_FILE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --github-output)
      GITHUB_OUTPUT_FILE="${2:-}"
      shift 2
      ;;
    *)
      echo "Uso: $0 [--github-output <arquivo>]" >&2
      exit 2
      ;;
  esac
done

if [ ! -f "$ENV_FILE" ]; then
  echo "ERRO: arquivo não encontrado: $ENV_FILE" >&2
  exit 1
fi

# shellcheck source=/dev/null
source "$ENV_FILE"

resolve_latest_tag() {
  local repo_url="$1"
  local ls_out tags latest_tag commit_sha

  ls_out="$(git ls-remote --tags "$repo_url")"
  if [ -z "$ls_out" ]; then
    echo "ERRO: nenhuma tag encontrada em $repo_url" >&2
    return 1
  fi

  tags="$(printf '%s\n' "$ls_out" \
    | awk '{print $2}' \
    | sed -n 's#^refs/tags/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$#\1#p' \
    | sort -V -u)"

  latest_tag="$(printf '%s\n' "$tags" | tail -n 1)"
  if [ -z "$latest_tag" ]; then
    echo "ERRO: nenhuma tag semântica (X.Y.Z) encontrada em $repo_url" >&2
    return 1
  fi

  # Prefere commit peeled (^{}) para tags anotadas; fallback para lightweight tag
  commit_sha="$(printf '%s\n' "$ls_out" \
    | awk -v ref="refs/tags/${latest_tag}^{}" '$2 == ref {print $1; exit}')"

  if [ -z "$commit_sha" ]; then
    commit_sha="$(printf '%s\n' "$ls_out" \
      | awk -v ref="refs/tags/${latest_tag}" '$2 == ref {print $1; exit}')"
  fi

  if [ -z "$commit_sha" ]; then
    echo "ERRO: não foi possível resolver o SHA da tag $latest_tag em $repo_url" >&2
    return 1
  fi

  printf '%s %s\n' "$latest_tag" "$commit_sha"
}

read -r RR_LATEST_TAG RR_LATEST_SHA < <(resolve_latest_tag "$REGIME_REGULAR_REPO")
read -r SN_LATEST_TAG SN_LATEST_SHA < <(resolve_latest_tag "$SIMPLES_NACIONAL_REPO")

RR_CHANGED=false
RR_RETAGGED=false
if [ "$RR_LATEST_TAG" != "$REGIME_REGULAR_TAG" ] || [ "$RR_LATEST_SHA" != "$REGIME_REGULAR_SHA" ]; then
  RR_CHANGED=true
  if [ "$RR_LATEST_TAG" = "$REGIME_REGULAR_TAG" ] && [ "$RR_LATEST_SHA" != "$REGIME_REGULAR_SHA" ]; then
    RR_RETAGGED=true
  fi
fi

SN_CHANGED=false
SN_RETAGGED=false
if [ "$SN_LATEST_TAG" != "$SIMPLES_NACIONAL_TAG" ] || [ "$SN_LATEST_SHA" != "$SIMPLES_NACIONAL_SHA" ]; then
  SN_CHANGED=true
  if [ "$SN_LATEST_TAG" = "$SIMPLES_NACIONAL_TAG" ] && [ "$SN_LATEST_SHA" != "$SIMPLES_NACIONAL_SHA" ]; then
    SN_RETAGGED=true
  fi
fi

CHANGED=false
if [ "$RR_CHANGED" = true ] || [ "$SN_CHANGED" = true ]; then
  CHANGED=true
fi

echo "=== Verificação de Tags Upstream ==="
echo "Regime Regular : atual=${REGIME_REGULAR_TAG} (${REGIME_REGULAR_SHA:0:8}) | remoto=${RR_LATEST_TAG} (${RR_LATEST_SHA:0:8}) | changed=${RR_CHANGED} | retagged=${RR_RETAGGED}"
echo "Simples Nacional: atual=${SIMPLES_NACIONAL_TAG} (${SIMPLES_NACIONAL_SHA:0:8}) | remoto=${SN_LATEST_TAG} (${SN_LATEST_SHA:0:8}) | changed=${SN_CHANGED} | retagged=${SN_RETAGGED}"
echo "changed=${CHANGED}"

if [ -n "$GITHUB_OUTPUT_FILE" ]; then
  {
    echo "changed=${CHANGED}"
    echo "rr_old_tag=${REGIME_REGULAR_TAG}"
    echo "rr_old_sha=${REGIME_REGULAR_SHA}"
    echo "rr_tag=${RR_LATEST_TAG}"
    echo "rr_sha=${RR_LATEST_SHA}"
    echo "rr_changed=${RR_CHANGED}"
    echo "rr_retagged=${RR_RETAGGED}"
    echo "sn_old_tag=${SIMPLES_NACIONAL_TAG}"
    echo "sn_old_sha=${SIMPLES_NACIONAL_SHA}"
    echo "sn_tag=${SN_LATEST_TAG}"
    echo "sn_sha=${SN_LATEST_SHA}"
    echo "sn_changed=${SN_CHANGED}"
    echo "sn_retagged=${SN_RETAGGED}"
  } >> "$GITHUB_OUTPUT_FILE"
fi
