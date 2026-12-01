# AutoDiag — Sistema Distribuído de Gestão de Oficina Automotiva (Cloud Run & gRPC)

Sistema distribuído em arquitetura de microsserviços empacotados em contêineres Docker (*multi-stage build*) e implantados de forma 100% gerenciada (*serverless*) no **Google Cloud Platform (GCP)** utilizando **Cloud Run**, **Artifact Registry** e **Cloud SQL (PostgreSQL)**.

---

## Endpoints Públicos (Google Cloud Run — HTTPS)

| Componente | Serviço Cloud Run | Protocolo | Endpoint Público HTTPS |
| :--- | :--- | :--- | :--- |
| **Frontend + API Gateway** | `autodiag-gateway` | HTTP/1.1 + REST/JSON + JWT | https://autodiag-gateway-wwx2heeqcq-uc.a.run.app |
| **Microsserviço de Catálogo** | `autodiag-catalog` | gRPC sobre HTTP/2 + TLS | https://autodiag-catalog-wwx2heeqcq-uc.a.run.app |
| **Microsserviço de Diagnóstico** | `autodiag-diagnostic` | gRPC sobre HTTP/2 + TLS | https://autodiag-diagnostic-wwx2heeqcq-uc.a.run.app |
| **Microsserviço de Faturamento** | `autodiag-billing` | gRPC sobre HTTP/2 + TLS | https://autodiag-billing-wwx2heeqcq-uc.a.run.app |

> **Credenciais de demonstração na interface Web:** Usuário `mecanico` | Senha `123456`

---

## Arquitetura Serverless no GCP

A aplicação opera sem nenhuma máquina virtual ativa no Compute Engine (`autodiag-server` e `autodiag-client` formalmente encerradas). O tráfego externo entra via HTTPS pelo **API Gateway**, que autentica requisições com JWT e converte chamadas REST em chamadas **gRPC sobre HTTP/2 com TLS** para os microsserviços internos. Todos os serviços conectam-se ao **Cloud SQL** por meio de túnel criptografado via **Unix Socket** (`/cloudsql/sd-kaike-2026:us-central1:db-clinica`).

```mermaid
flowchart TB
    Client["Navegador Web / Cliente HTTP<br/>(SPA HTML/JS/CSS)"]

    subgraph GCP["Google Cloud Platform — Região us-central1 (100% Gerenciado)"]
        subgraph CloudRun["Google Cloud Run (Autoscaling Serverless)"]
            GW["autodiag-gateway<br/>FastAPI + Uvicorn + JWT<br/>(REST Gateway & Frontend)"]
            CAT["autodiag-catalog<br/>gRPC Server (HTTP/2 + TLS)"]
            DIAG["autodiag-diagnostic<br/>gRPC Server (HTTP/2 + TLS)"]
            BILL["autodiag-billing<br/>gRPC Server (HTTP/2 + TLS)"]
        end

        AR[("Google Artifact Registry<br/>Imagens Docker Multi-Stage")]
        SQL[("Google Cloud SQL<br/>PostgreSQL: db-clinica / clinica_db")]
        LOG["Cloud Logging & Cloud Build"]
    end

    Client -- "HTTPS / REST + Bearer JWT" --> GW
    GW -- "gRPC + TLS (Retry/Backoff)" --> CAT
    GW -- "gRPC + TLS (Retry/Backoff)" --> DIAG
    GW -- "gRPC + TLS (Retry/Backoff)" --> BILL

    DIAG -- "gRPC + TLS (Baixa Estoque)" --> CAT
    DIAG -- "gRPC + TLS (Gera Fatura)" --> BILL
    BILL -- "gRPC + TLS (Consulta Peça)" --> CAT

    GW -. "Unix Socket (/cloudsql/...)" .-> SQL
    CAT -. "Unix Socket (/cloudsql/...)" .-> SQL
    DIAG -. "Unix Socket (/cloudsql/...)" .-> SQL
    BILL -. "Unix Socket (/cloudsql/...)" .-> SQL

    AR -. "Deploy de Contêineres" .-> CloudRun
    CloudRun -. "Telemetria & Logs" .-> LOG
```

---

## Tecnologias e Boas Práticas Implementadas

* **Containerização Otimizada (`Docker` + `Artifact Registry`):**
  * Quatro `Dockerfiles` dedicados (`Dockerfile.gateway`, `Dockerfile.catalog`, `Dockerfile.diagnostic`, `Dockerfile.billing`) estruturados com **Multi-Stage Build** (`python:3.11-slim`).
  * Estágio `builder` isola a compilação de dependências em `/opt/venv`; estágio `runtime` copia apenas o ambiente virtual e o código estritamente necessário de cada microsserviço, executando sob usuário não-root (`appuser`).
* **API Gateway & Segurança (`FastAPI` + `PyJWT` + `bcrypt`):**
  * Roteamento unificado, validação de payloads com Pydantic, emissão e verificação de tokens JWT (`Bearer`) e propagação de metadados de rastreabilidade (`x-correlation-id`).
* **Comunicação Interna de Alta Performance (`gRPC` + `Protocol Buffers`):**
  * Contratos tipados em `protos/*.proto` (`catalog.proto`, `diagnostic.proto`, `billing.proto`) trafegando sobre HTTP/2 com negociação automática de canal seguro (`grpc.ssl_channel_credentials`) em `protos/grpc_utils.py`.
* **Persistência e Controle de Concorrência (`Cloud SQL` + `PostgreSQL`):**
  * Persistência relacional real sem mocks, utilizando transações ACID e bloqueio pessimista em nível de linha (`SELECT ... FOR UPDATE`) para evitar condições de corrida (*race conditions*) na baixa de estoque.

---

## Estratégia de Resiliência e Tolerância a Falhas

1. **Retries Automáticos com Exponential Backoff (`protos/grpc_utils.py`):**
   * Todos os canais gRPC são configurados com `grpc.service_config` definindo até **4 tentativas** (`maxAttempts: 4`), atraso inicial de `0.2s`, máximo de `2.0s` e multiplicador `2.0` para falhas transitórias (`UNAVAILABLE`).
2. **Timeouts Explícitos e Degradação Graciosa (`gateway/main.py`):**
   * Chamadas gRPC possuem limite de `8.0s` (`timeout=8.0`). Em caso de indisponibilidade persistente de um microsserviço, o Gateway captura `grpc.RpcError` e responde de forma controlada com **HTTP `503 Service Unavailable`**, isolando a falha sem derrubar o restante da aplicação.
3. **Atomicidade e Rollback Transacional:**
   * Falhas durante a orquestração distribuída entre `DiagnosticService`, `CatalogService` e `BillingService` acionam `conn.rollback()` no PostgreSQL, impedindo inconsistências entre ordens de serviço, faturas e saldo de peças.

---
## Estrutura do Repositório

```text
autodiag/
├── Dockerfile.gateway          # Build multi-stage do API Gateway + Frontend SPA
├── Dockerfile.catalog          # Build multi-stage do microsserviço CatalogService
├── Dockerfile.diagnostic       # Build multi-stage do microsserviço DiagnosticService
├── Dockerfile.billing          # Build multi-stage do microsserviço BillingService
├── .dockerignore               # Exclusão de artefatos locais do contexto de build
├── requirements.txt            # Dependências Python (FastAPI, gRPC, psycopg2, PyJWT, bcrypt)
├── iniciar_sistema.sh          # Script auxiliar de inicialização para ambiente local
├── frontend/index.html         # Interface Web SPA (Login JWT, Catálogo, Diagnósticos e Faturas)
├── gateway/main.py             # API Gateway REST/JSON, autenticação JWT e cliente gRPC
├── catalog_service/server.py   # Servidor gRPC de veículos, peças e controle de estoque
├── diagnostic_service/server.py# Servidor gRPC de ordens de serviço e orquestração distribuída
├── billing_service/server.py   # Servidor gRPC de faturamento e cálculo de descontos (PIX)
├── protos/                     # Contratos .proto, grpc_utils.py (TLS/Retry) e stubs gerados
├── database/                   # DDL (schema.sql) e carga inicial (seed.sql) no PostgreSQL
└── client/                     # Script de teste de concorrência (SELECT ... FOR UPDATE)
```

---

## Guia Rápido de Implantação (GCP Cloud Run)

```bash
export PROJECT_ID="sd-kaike-2026"
export REGION="us-central1"
export INSTANCE_CONN="sd-kaike-2026:us-central1:db-clinica"
export BASE_ENV="DB_HOST=/cloudsql/$INSTANCE_CONN,DB_PORT=5432,DB_NAME=clinica_db,DB_USER=postgres,DB_PASS=<SENHA_DB>"

# 1. Deploy dos microsserviços gRPC (HTTP/2 + túnel Cloud SQL)
for pair in "catalog:autodiag-catalog" "billing:autodiag-billing" "diagnostic:autodiag-diagnostic"; do
  FILE="${pair%%:*}"; SVC="${pair##*:}"
  cp "Dockerfile.$FILE" Dockerfile
  gcloud run deploy "$SVC" --source . --region=$REGION --use-http2 --allow-unauthenticated --add-cloudsql-instances=$INSTANCE_CONN --set-env-vars="$BASE_ENV"
done

# 2. Deploy do API Gateway + Frontend SPA
cp Dockerfile.gateway Dockerfile
gcloud run deploy autodiag-gateway --source . --region=$REGION --allow-unauthenticated --add-cloudsql-instances=$INSTANCE_CONN --set-env-vars="$BASE_ENV,JWT_SECRET_KEY=<CHAVE_JWT>,CATALOG_HOST=<URL_CATALOG>,BILLING_HOST=<URL_BILLING>,DIAGNOSTIC_HOST=<URL_DIAGNOSTIC>"
rm -f Dockerfile
```
