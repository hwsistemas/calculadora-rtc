# syntax=docker/dockerfile:1.7

# Base comum para os builds Maven (curl necessário para o maven-wrapper baixar o Maven)
FROM eclipse-temurin:25-jdk AS maven-base

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Stage 1: Gera o SQLite compartilhado via Flyway a partir do submodule regime-regular
FROM maven-base AS db-builder

WORKDIR /workspace
COPY submodules/calculadora-rtc-regime-regular/ ./

RUN --mount=type=cache,id=rtc-m2-v1,target=/root/.m2,sharing=locked \
    sed -i 's/\r$//' mvnw .mvn/wrapper/maven-wrapper.properties \
    && chmod +x mvnw \
    && mkdir -p calculadora/db \
    && ./mvnw -B -ntp --errors flyway:migrate \
       -Dflyway.configFiles=./flyway/flyway-pro.conf \
    && test -s calculadora/db/calculadora-pro.db

# Stage 2: Compila a API do Regime Geral (Regime Regular)
FROM maven-base AS build-regime-regular

WORKDIR /workspace
COPY submodules/calculadora-rtc-regime-regular/ ./

RUN --mount=type=cache,id=rtc-m2-v1,target=/root/.m2,sharing=locked \
    sed -i 's/\r$//' mvnw .mvn/wrapper/maven-wrapper.properties \
    && chmod +x mvnw \
    && ./mvnw -B -ntp --errors clean package -DskipTests \
    && test -s target/api-regime-geral.jar

# Stage 3: Compila a API do Simples Nacional
FROM maven-base AS build-simples-nacional

WORKDIR /workspace
COPY submodules/calculadora-rtc-simples-nacional/ ./

RUN --mount=type=cache,id=rtc-m2-v1,target=/root/.m2,sharing=locked \
    sed -i 's/\r$//' mvnw .mvn/wrapper/maven-wrapper.properties \
    && chmod +x mvnw \
    && ./mvnw -B -ntp --errors clean package -DskipTests \
    && test -s target/api-simples-nacional.jar

# Stage 4: Imagem final unificada (Java 25 JRE + 2 APIs + SQLite somente leitura)
FROM eclipse-temurin:25-jre AS runtime

ARG REGIME_REGULAR_TAG=unknown
ARG SIMPLES_NACIONAL_TAG=unknown

LABEL org.opencontainers.image.title="Calculadora RTC Unificada (Regime Regular + Simples Nacional)" \
      org.opencontainers.image.source="https://github.com/hwsistemas/calculadora-rtc" \
      br.gov.receitafederal.regime-regular.version="${REGIME_REGULAR_TAG}" \
      br.gov.receitafederal.simples-nacional.version="${SIMPLES_NACIONAL_TAG}"

RUN apt-get update \
    && apt-get install -y --no-install-recommends curl ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 calculadora \
    && useradd --uid 10001 --gid 10001 --create-home --shell /usr/sbin/nologin calculadora

WORKDIR /app

COPY --from=build-regime-regular --chown=calculadora:calculadora /workspace/target/api-regime-geral.jar /app/api-regime-geral.jar
COPY --from=build-simples-nacional --chown=calculadora:calculadora /workspace/target/api-simples-nacional.jar /app/api-simples-nacional.jar
COPY --from=db-builder --chown=calculadora:calculadora /workspace/calculadora/db/calculadora-pro.db /app/calculadora/db/calculadora-pro.db
COPY --chown=calculadora:calculadora docker/entrypoint.sh /app/entrypoint.sh

RUN chmod 0444 /app/calculadora/db/calculadora-pro.db \
    && chmod 0555 /app/entrypoint.sh

USER calculadora

ENV SPRING_PROFILES_ACTIVE=offline \
    REGIME_REGULAR_JAVA_OPTS="-XX:MaxRAMPercentage=45 -Djava.net.preferIPv4Stack=true" \
    SIMPLES_NACIONAL_JAVA_OPTS="-XX:MaxRAMPercentage=35 -Djava.net.preferIPv4Stack=true"

EXPOSE 8080 8082 9101 9103

HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
    CMD curl -fsS http://127.0.0.1:9101/health | grep -q UP \
     && curl -fsS http://127.0.0.1:9103/health | grep -q UP \
     || exit 1

ENTRYPOINT ["/app/entrypoint.sh"]
