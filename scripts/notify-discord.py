#!/usr/bin/env python3
"""Envia notificação de nova versão (ou teste) para um webhook do Discord."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
import sys
import urllib.error
import urllib.request


def format_component(prefix: str, repo_slug: str, changed: bool, retagged: bool) -> str:
    """Formata o resumo de versão e link de diff de um submodule."""
    old_tag = os.environ.get(f"{prefix}_OLD_TAG", "-")
    old_sha_full = os.environ.get(f"{prefix}_OLD_SHA", "")
    new_tag = os.environ.get(f"{prefix}_TAG", "-")
    new_sha_full = os.environ.get(f"{prefix}_SHA", "")

    old_sha = old_sha_full[:8]
    new_sha = new_sha_full[:8]

    if not changed:
        return f"`{new_tag}` (`{new_sha}`) — sem alteração"

    diff_url = (
        f"https://github.com/ReceitaFederal/{repo_slug}"
        f"/compare/{old_sha_full}...{new_sha_full}"
    )
    suffix = " ⚠️ *(tag re-apontada)*" if retagged else ""
    return f"`{old_tag}` (`{old_sha}`) → `{new_tag}` (`{new_sha}`){suffix} · [ver diff]({diff_url})"


def build_payload() -> dict:
    """Constrói o payload Discord Embed a partir das variáveis de ambiente."""
    test_mode = os.environ.get("TEST_DISCORD", "false").lower() == "true"
    rr_changed = os.environ.get("RR_CHANGED", "false").lower() == "true"
    sn_changed = os.environ.get("SN_CHANGED", "false").lower() == "true"
    rr_retagged = os.environ.get("RR_RETAGGED", "false").lower() == "true"
    sn_retagged = os.environ.get("SN_RETAGGED", "false").lower() == "true"
    pr_url = os.environ.get("PR_URL", "").strip()
    run_url = os.environ.get("RUN_URL", "").strip()
    repo_name = os.environ.get("REPO_NAME", "hwsistemas/calculadora-rtc")

    if test_mode and not rr_changed and not sn_changed:
        title = "🧪 Teste de notificação — Calculadora RTC"
        color = 3066993
        next_step = f"Nenhuma nova tag upstream no momento. [Ver execução]({run_url})"
    elif rr_retagged or sn_retagged:
        title = "⚠️ Tag upstream re-apontada — Calculadora RTC"
        color = 15105570
        next_step = "Revise as alterações e faça merge do PR para iniciar **Build → Staging → Produção**."
    else:
        title = "🚀 Nova versão da Calculadora RTC detectada"
        color = 3447003
        next_step = "Revise e faça merge do PR para iniciar a aprovação de **Build → Staging → Produção**."

    fields = [
        {
            "name": "Regime Regular",
            "value": format_component("RR", "calculadora-rtc-regime-regular", rr_changed, rr_retagged),
            "inline": False,
        },
        {
            "name": "Simples Nacional",
            "value": format_component("SN", "calculadora-rtc-simples-nacional", sn_changed, sn_retagged),
            "inline": False,
        },
        {
            "name": "Pull Request" if pr_url else "Execução",
            "value": f"[Abrir Pull Request]({pr_url})" if pr_url else f"[Abrir GitHub Actions]({run_url})",
            "inline": True,
        },
        {
            "name": "Próximo passo",
            "value": next_step,
            "inline": False,
        },
    ]

    return {
        "username": "Calculadora RTC Bot",
        "embeds": [
            {
                "title": title,
                "color": color,
                "fields": fields,
                "footer": {"text": repo_name},
                "timestamp": datetime.now(timezone.utc).isoformat(),
            }
        ],
    }


def send_webhook(webhook_url: str, payload: dict) -> None:
    """Envia o payload JSON para o webhook do Discord."""
    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        webhook_url,
        data=body,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "User-Agent": "CalculadoraRTC-CI/1.0",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            if resp.status < 200 or resp.status >= 300:
                raise RuntimeError(f"Discord retornou status HTTP inesperado: {resp.status}")
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Erro HTTP {exc.code} ao enviar ao Discord: {err_body}") from exc
    except urllib.error.URLError as exc:
        raise RuntimeError(f"Falha de rede ao enviar ao Discord: {exc.reason}") from exc


def main() -> int:
    parser = argparse.ArgumentParser(description="Notifica nova versão no Discord via Webhook.")
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Imprime o JSON gerado sem enviar requisição HTTP.",
    )
    args = parser.parse_args()

    payload = build_payload()

    if args.dry_run:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0

    webhook_url = os.environ.get("DISCORD_WEBHOOK_URL", "").strip()
    if not webhook_url:
        print("::warning::Secret DISCORD_WEBHOOK_URL não configurado; notificação no Discord ignorada.")
        return 0

    send_webhook(webhook_url, payload)
    print("Notificação enviada ao Discord.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except RuntimeError as exc:
        print(f"ERRO: {exc}", file=sys.stderr)
        raise SystemExit(1)
