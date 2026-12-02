# Calculadora RTC Unificada (Regime Regular + Simples Nacional)

Repositório unificado que empacota os dois projetos oficiais da Receita Federal como **Git submodules** em uma única imagem Docker (**Java 25 + Spring Boot 4.1.2 + SQLite compartilhado via Flyway**), com pipeline automatizado para detecção de novas versões, build/smoke test, publicação no Docker Hub privado e deploy com aprovação manual para **Staging** e **Produção** no **Coolify**.

## Projetos Incluídos (Submodules)

| Submodule | Função | Porta API | Porta Health/Metrics |
|---|---|---|---|
| `submodules/calculadora-rtc-regime-regular` | API Regime Geral (`api-regime-geral.jar`) + scripts Flyway | `8080` (`/api`) | `9101` (`/health`, `/metrics`) |
| `submodules/calculadora-rtc-simples-nacional` | API Simples Nacional (`api-simples-nacional.jar`) | `8082` (`/api`) | `9103` (`/health`, `/metrics`) |

As versões exatas (tag e commit SHA) em uso ficam registradas em [`upstream-versions.env`](upstream-versions.env).

---

## Como Funciona a Automação

1. **Monitoramento de Tags (`watch-upstream-tags.yml`):**
   - Executa uma vez ao dia (`cron` às 09:00 UTC / 06:00 BRT) ou manualmente (`workflow_dispatch`, com opção `test_discord` para testar o webhook).
   - Consulta `git ls-remote --tags` nos dois repositórios da Receita Federal via [`scripts/check-upstream-tags.sh`](scripts/check-upstream-tags.sh), comparando **nome da tag e commit SHA** (proteção caso uma tag seja re-apontada após publicada).
   - Quando há atualização, atualiza o(s) submodule(s) e o arquivo `upstream-versions.env` na branch `chore/upstream-update`, abre/atualiza um **Pull Request** para `main` e envia uma notificação para o **Discord** via [`scripts/notify-discord.py`](scripts/notify-discord.py) (evitando reenvios repetidos se o PR da mesma versão já estiver aberto).
2. **Validação de PR (`build-and-deploy.yml` em `pull_request`):**
   - Pausa aguardando **Required Reviewers** no environment `build`; após aprovação, compila a imagem multi-stage em Java 25 e executa [`scripts/smoke-test.sh`](scripts/smoke-test.sh) (healthchecks `9101`/`9103`, endpoints `/versao` e cálculos reais das duas APIs), sem publicar nem fazer deploy.
3. **Publicação e Deploy (`build-and-deploy.yml` após merge em `main`):**
   - **Stage 1 (`build-and-smoke-test`):** pausa aguardando **Required Reviewers** no environment `build`; após aprovação, gera a imagem com tag imutável (`rr-<versao>_sn-<versao>`), valida no smoke test, publica no **Docker Hub privado** (`<DOCKERHUB_IMAGE>:<IMAGE_TAG>` e `:latest`) e cria a Git tag correspondente.
   - **Stage 2 (`deploy-staging`):** pausa aguardando **Required Reviewers** no environment `staging`; após aprovação, atualiza `docker_registry_image_tag` via API v1 do Coolify e dispara o deploy de Staging.
   - **Stage 3 (`deploy-production`):** pausa aguardando **Required Reviewers** no environment `production`; após aprovação, promove **a mesma imagem** validada em Staging para Produção no Coolify.

---

## Execução Local

```bash
# Clonar com submodules
git clone --recursive https://github.com/hwsistemas/calculadora-rtc.git
cd calculadora-rtc

# Verificar se há novas tags upstream
bash scripts/check-upstream-tags.sh

# Build local
docker build \
  --build-arg REGIME_REGULAR_TAG=1.7.3 \
  --build-arg SIMPLES_NACIONAL_TAG=1.0.2 \
  -t calculadora-rtc:local .

# Subir com Docker Compose
docker compose up -d

# Rodar smoke tests (healthchecks + /versao + cálculos golden)
bash scripts/smoke-test.sh
```

### Variáveis de Ambiente da Imagem

| Variável | Padrão | Descrição |
|---|---|---|
| `SPRING_PROFILES_ACTIVE` | `offline` | Perfil Spring Boot das duas APIs |
| `REGIME_REGULAR_JAVA_OPTS` | `-XX:MaxRAMPercentage=45 -Djava.net.preferIPv4Stack=true` | Opções JVM da API Regime Regular |
| `SIMPLES_NACIONAL_JAVA_OPTS` | `-XX:MaxRAMPercentage=35 -Djava.net.preferIPv4Stack=true` | Opções JVM da API Simples Nacional |

> **Memória recomendada:** como duas JVMs executam no mesmo container, reserve pelo menos **1,5 GB a 2 GB de RAM** no Coolify/Docker para evitar `OOMKilled`.

---

## Configuração no GitHub

### 1. Permissões do GitHub Actions
Em **Settings → Actions → General → Workflow permissions**:
- Selecione **Read and write permissions**.
- Marque **Allow GitHub Actions to create and approve pull requests**.

### 2. Repository Secrets (`Settings → Secrets and variables → Actions → Secrets`)

| Secret | Obrigatório | Descrição |
|---|---|---|
| `DOCKERHUB_USERNAME` | Sim | Usuário do Docker Hub |
| `DOCKERHUB_TOKEN` | Sim | Access Token do Docker Hub (permissão Read & Write) |
| `COOLIFY_API_TOKEN` | Sim | API Token do Coolify (permissões de leitura, escrita e deploy) |
| `DISCORD_WEBHOOK_URL` | Opcional | URL do webhook do Discord para notificação quando `watch-upstream-tags.yml` detectar nova versão |
| `PR_AUTOMATION_TOKEN` | Opcional | PAT fine-grained (`contents: write`, `pull_requests: write`) caso queira que PRs abertos pelo watcher disparem o check de PR automaticamente |

### 3. Repository Variables (`Settings → Secrets and variables → Actions → Variables`)

| Variável | Exemplo | Descrição |
|---|---|---|
| `DOCKERHUB_IMAGE` | `hwsistemas/calculadora-rtc` | Repositório da imagem no Docker Hub privado |
| `COOLIFY_BASE_URL` | `https://coolify.seudominio.com` | URL base da sua instância Coolify (sem `/api/v1`) |

### 4. Environments com Aprovação Manual (`Settings → Environments`)
Crie três environments (**exatamente com estes nomes**):

1. **`build`**
   - Habilite **Required reviewers**, adicione os aprovadores e clique em **Save protection rules**.
   - Controla quando a imagem Docker pode ser compilada e publicada (tanto em PRs quanto após merge em `main`). Não precisa de `COOLIFY_APP_UUID`.
2. **`staging`**
   - Habilite **Required reviewers**, adicione os aprovadores e clique em **Save protection rules**.
   - Em *Environment variables*, crie `COOLIFY_APP_UUID` com o UUID da aplicação de Staging no Coolify.
3. **`production`**
   - Habilite **Required reviewers**, adicione os aprovadores e clique em **Save protection rules**.
   - Em *Environment variables*, crie `COOLIFY_APP_UUID` com o UUID da aplicação de Produção no Coolify.

---

## Configuração no Coolify

1. No servidor do Coolify que executa os containers, certifique-se de que o Docker está autenticado no Docker Hub privado (`docker login`) ou configurado nas credenciais de registry do Coolify.
2. Crie duas aplicações do tipo **Docker Image** (uma no ambiente `staging` e outra em `production`) apontando para `hwsistemas/calculadora-rtc`.
3. Configure os domínios no Traefik/Caddy apontando para as portas desejadas do container:
   - Porta `8080` → API Regime Regular (`/api`)
   - Porta `8082` → API Simples Nacional (`/api`)
   - Portas `9101` e `9103` → Actuator `/health` e `/metrics` (uso interno / healthcheck)
4. Copie o **UUID** de cada aplicação no Coolify e preencha `COOLIFY_APP_UUID` nos respectivos environments do GitHub.

---

## Particularidades Técnicas (Baseadas nas Issues Oficiais)

- **Banco SQLite compartilhado (`simples-nacional#5`):** o repositório `calculadora-rtc-simples-nacional` não possui pasta `flyway/`; o banco `./calculadora/db/calculadora-pro.db` é gerado uma única vez no stage `db-builder` a partir do `calculadora-rtc-regime-regular` e montado em modo somente leitura (`0444`) para ambas as APIs.
- **Java 25 + Spring Boot 4.1.2 (`regime-regular#27` / `simples-nacional#12`):** o build e o runtime utilizam `eclipse-temurin:25-jdk` e `eclipse-temurin:25-jre`.
- **Tags movidas (`regime-regular#26`):** `check-upstream-tags.sh` compara `(TAG, SHA)` e não apenas o nome da tag; se uma tag upstream for movida para outro commit, o pipeline detecta e publica uma tag imutável com sufixo `-<short_sha>`.
