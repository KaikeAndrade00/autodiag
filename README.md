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

---

## 🎯 Visão Geral e Propósito

Oficinas mecânicas e centros automotivos operam sob cenários críticos de negócio: orçamentos simultâneos disputando peças escassas em estoque, pagamentos processados em balcões concorrentes e necessidade de rastreabilidade de ponta a ponta.

O AutoDiag foi construído como um ecossistema distribuído que desacopla responsabilidades em serviços especializados, substituindo monólitos tradicionais por uma malha de **microsserviços gRPC** coordenados por um **API Gateway**, consumindo banco de dados relacional gerenciado e garantindo proteção contra vendas duplicadas ou inconsistências contábeis.
---

## 🏛️ Arquitetura Geral do Sistema

O ecossistema combina dois modelos de comunicação complementares:
* **Borda Externa (Client-to-Gateway):** Protocolo HTTP/1.1 com payloads em formato JSON e autenticação via tokens JWT (*JSON Web Tokens*).
* **Malha Interna (Service-to-Service):** Protocolo gRPC sobre HTTP/2 com serialização binária via *Protocol Buffers* (Protobuf), garantindo multiplexação de chamadas, tipagem rígida e baixa latência.

```text
  [ Cliente Web (Navegador) ]             [ Nó Cliente de Carga (VM 2) ]
              │                                          │
              │ HTTP/REST (Porta 8000)                   │ HTTP/REST (Porta 8000)
              ▼                                          ▼
   ┌─────────────────────────────────────────────────────────────┐
   │                FastAPI API Gateway (VM 1)                   │
   │  - Autenticação & Autorização Stateless (JWT)               │
   │  - Validação de Entrada & Rastreabilidade (Correlation ID)  │
   │  - Tradução de Protocolos (HTTP/JSON <-> gRPC/Protobuf)     │
   │  - Servidor de Arquivos Estáticos (Frontend SPA)            │
   └──────┬───────────────────────┬───────────────────────┬──────┘
          │ gRPC (:50051)         │ gRPC (:50052)         │ gRPC (:50053)
          ▼                       ▼                       ▼
   ┌───────────────┐       ┌───────────────┐       ┌───────────────┐
   │ CatalogSvc    │       │ DiagnosticSvc │       │  BillingSvc   │
   │               │       │ (Orquestrador)│       │               │
   │ - Veículos    │       │ - Abertura OS │       │ - Mão de Obra │
   │ - Estoque     │       │ - Fechamento  │       │ - Descontos   │
   │ - Almoxarif.  │       │ - Coordenação │       │ - Faturamento │
   └──────┬────────┘       └──────┬────────┘       └──────┬────────┘
          │                       │                       │
          └───────────────────────┼───────────────────────┘
                                  ▼
                   ┌─────────────────────────────┐
                   │   GCP Cloud SQL (Postgres)  │
                   │  - Trava Pessimista (Lock)  │
                   │  - Garantias ACID           │
                   └─────────────────────────────┘
```
---

## ⚙️ Especificação dos Componentes e Microsserviços

### 1. API Gateway (`gateway/main.py`)
Atua como o ponto de entrada único (*Single Point of Contact*) para todos os clientes externos:
* **Segurança na Borda:** Interceta requisições protegidas verificando a assinatura e a expiração do token JWT emitido na rota `/auth/login`.
* **Tradução de Protocolos:** Converte chamadas HTTP REST (JSON) em requisições gRPC binárias para os nós internos via canais gRPC dedicados (`insecure_channel`).
* **Injeção de Rastreabilidade:** Gera ou propaga o cabeçalho `x-correlation-id` nos metadados gRPC, permitindo rastrear uma transação por todos os serviços do cluster.
* **Hospedagem Web:** Serve a interface gráfica estática (`frontend/index.html`) e a documentação interativa OpenAPI/Swagger (`/docs`).

### 2. Catalog Service (`catalog_service/server.py`)
Responsável pela integridade e governança das peças e frotas de veículos:
* Fornece a listagem de modelos automotivos homologados para manutenção.
* Controla as quantidades disponíveis no almoxarifado de peças de reposição.
* Realiza a baixa física de unidades sob demanda do serviço de diagnóstico (`BaixarEstoque`), garantindo que a quantidade nunca se torne negativa (`quantidade_estoque >= 0`).
* Permite reposição e ajuste manual de inventário pelo operador da oficina.

### 3. Diagnostic Service (`diagnostic_service/server.py`)
Atua como o **orquestrador transacional** do ciclo de vida das Ordens de Serviço:
* Regista novas OS com validação de vínculo entre cliente, veículo e peça a reparar.
* Implementa o fluxo de conclusão: antes de liquidar o serviço, contacta o `CatalogService` para checagem de preço/peça, solicita a baixa do estoque físico e aciona o `BillingService` para apuração dos custos.
* Executa o controle de concorrência com bloqueio atómico de linha para impedir liquidações redundantes.

### 4. Billing Service (`billing_service/server.py`)
Centraliza as regras de tarifação financeira e emissão contábil:
* Calcula o custo dinâmico de mão de obra conforme a complexidade da categoria técnica da peça (`MOTOR`, `CAMBIO`, `FREIO`, `ELETRICA`, `SUSPENSAO` ou `GERAL`).
* Consolida o valor total (`Peça + Mão de Obra`).
* Aplica tabelas de desconto por modalidade de pagamento (ex.: abatimento de 10% para pagamentos via PIX ou dinheiro em espécie).
* Persiste a fatura oficial associada à respetiva Ordem de Serviço na tabela `faturas`.

### 5. Frontend Operacional (`frontend/index.html`)
Painel de controle visual em modo escuro (*Dark Mode*), estilizado com Tailwind CSS e JavaScript:
* **Feedback Imediato de Sessão:** Indicador luminoso de validação do token JWT.
* **Triagem Preventiva (*Fail-Early*):** Deteta itens zerados no almoxarifado diretamente no menu seletor, impedindo a abertura de OS sem cobertura de peças.
* **Monitor de Ordens e Almoxarifado:** Exibe o estado em tempo real de cada veículo em manutenção e cartões de inventário com ajuste rápido de saldo.
* **Modal de Pagamento e Quitação:** Interface para escolha do método de pagamento (PIX, Dinheiro, Cartão) e exibição do recibo detalhado com o desconto concedido.

### 6. Banco de Dados Relacional Gerenciado (GCP Cloud SQL)
Instância gerenciada de **PostgreSQL 17** em nuvem, garantindo:
* Isolamento de transações e durabilidade (ACID).
* Suporte nativo a bloqueios explícitos por linha (`FOR UPDATE`).
* Integridade referencial entre veículos, diagnósticos, peças e faturas.

  ---

## 🔄 Ciclo de Vida da Ordem de Serviço

```text
   [ Cliente / Operador ]
             │
             │ 1. Criação da OS (POST /api/v1/diagnosticos)
             ▼
   ┌───────────────────┐
   │    EM ANÁLISE     │ ◄─── Registo gravado na base de dados; veículo sob vistoria.
   └─────────┬─────────┘
             │
             │ 2. Faturação / Pagamento (PUT /api/v1/diagnosticos/{id}/concluir)
             ▼
   ┌───────────────────┐
   │  Bloqueio Linha   │ ◄─── SELECT ... FOR UPDATE (Exclusão mútua no PostgreSQL)
   └─────────┬─────────┘
             ├─────────────────────────────────────────┐
             │ Status == 'EM_ANALISE'                  │ Status == 'CONCLUIDO'
             ▼                                         ▼
   ┌───────────────────┐                     ┌───────────────────┐
   │ Baixa no Estoque  │                     │   HTTP 400 Bad    │
   │ (CatalogService)  │                     │     Request       │
   └─────────┬─────────┘                     │  (OS Já Liquidada)│
             │                               └───────────────────┘
             ▼
   ┌───────────────────┐
   │ Emissão de Fatura │
   │ (BillingService)  │
   └─────────┬─────────┘
             │
             ▼
   ┌───────────────────┐
   │     CONCLUÍDO     │ ◄─── OS liquidada, peça debitada e fatura emitida.
   └───────────────────┘
```

---

## 🛡️ controle de Concorrência e Resiliência Transacional

Em sistemas distribuídos sem coordenação, requisições paralelas podem incorrer em condições de corrida (*Race Conditions*) do tipo **Time-of-Check to Time-of-Use (TOCTOU)**: múltiplos processos leem simultaneamente que um registo está aberto e disparam efeitos colaterais de forma redundante.

O AutoDiag neutraliza esse risco através de três camadas defensivas:

### 1. Prevenção Antecipada (*Fail-Early*)
O frontend e o Gateway realizam a verificação do saldo de peças antes de submeter requisições à malha interna. Peças com 0 unidades em inventário são sinalizadas e bloqueadas preventivamente, reduzindo tráfego desnecessário na rede gRPC.

### 2. Bloqueio Pessimista de Linha (`SELECT ... FOR UPDATE`)
A liquidação das ordens utiliza **bloqueio pessimista de linha (`SELECT ... FOR NO KEY UPDATE`)** no PostgreSQL:
```sql
SELECT id, peca_id, status FROM diagnosticos WHERE id = %s FOR NO KEY UPDATE;
```
* protege os campos da ordem contra alterações simultâneas sem impedir a validação referencial da fatura.
* Fila de Execução Serializada: A primeira transação obtém o bloqueio exclusivo de escrita na linha. Requisições concorrentes paralelas aguardam a conclusão da transação ativa.
* Transição Atômica de Estado: Assim que a primeira transação realiza a baixa no catálogo, liquida o faturamento e comuta o status para CONCLUIDO via COMMIT, as requisições em espera são liberadas sequencialmente, encontram a ordem já finalizada e são rejeitadas de forma controlada pela regra de negócio.

### 3. Idempotência Transacional
A transição de estado da ordem é unívoca e atómica. Uma vez concluída, chamadas repetidas retornam erro amigável sem provocar novos débitos ou emissão duplicada de faturas.

---

---

## 🔌 Endpoints da API REST (Gateway)

Todas as rotas de negócio requerem cabeçalho de autorização HTTP com token Bearer (`Authorization: Bearer <TOKEN_JWT>`), com exceção da autenticação inicial:

| Método | Rota | Protegida por JWT | Descrição da Operação |
| :---: | :--- | :---: | :--- |
| `POST` | `/auth/login` | Não | Autentica as credenciais do operador e retorna o Bearer Token JWT. |
| `GET` | `/api/v1/veiculos` | Sim | Consulta o catálogo de veículos automotivos registados. |
| `GET` | `/api/v1/pecas` | Sim | Consulta a listagem de peças com os saldos físicos em armazém. |
| `POST` | `/api/v1/pecas/{id}/ajustar-estoque` | Sim | Adiciona ou deduz unidades de uma peça no inventário. |
| `GET` | `/api/v1/diagnosticos` | Sim | Retorna o histórico de todas as Ordens de Serviço registadas. |
| `POST` | `/api/v1/diagnosticos` | Sim | Abre uma nova OS associando cliente, veículo e sintoma reportado. |
| `PUT` | `/api/v1/diagnosticos/{id}/concluir` | Sim | Dispara o fluxo transacional de liquidação, baixa e faturação da OS. |

---

## 📜 Contratos de Interface (Protocol Buffers)

A comunicação entre o API Gateway e os serviços de retaguarda é regida por esquemas estritos definidos no diretório `protos/`:

* **`catalog.proto`:** Mensagens `Peca`, `Veiculo`, `BaixarEstoqueRequest`, `AjustarEstoqueRequest` e o serviço `CatalogService` com os métodos `ListarPecas`, `ListarVeiculos`, `ObterPecaPorId`, `BaixarEstoque` e `AjustarEstoque`.
* **`diagnostic.proto`:** Mensagens `CriarDiagnosticoRequest`, `Diagnostico`, `ConcluirDiagnosticoRequest` e o serviço `DiagnosticService` com os métodos `CriarDiagnostico`, `ListarDiagnosticos` e `ConcluirDiagnostico`.
* **`billing.proto`:** Mensagens `GerarFaturaRequest`, `Fatura` e o serviço `BillingService` com o método `GerarFatura`.

---

## 🧪 Teste de Concorrência e Validação Distribuída

Para validar a integridade transacional perante a banca avaliadora, o script `client/cliente_concorrencia.py` recorre ao módulo `concurrent.futures.ThreadPoolExecutor` para submeter rajadas de requisições paralelas através da rede pública[, 4].

### Cenário de Teste Executado
* **Nó Emissor:** VM `autodiag-client` (instância remota).
* **Alvo:** Rota `PUT /api/v1/diagnosticos/{id}/concluir` na VM `autodiag-server`.
* **Carga Simultânea:** 5 requisições de quitação disparadas no mesmo milissegundo sobre a mesma OS em estado `EM ANÁLISE`.

### Resultado Obtido no Terminal

```text
============================================================
                    RESULTADOS DO TESTE                     
============================================================
Thread   | Status HTTP    | Latência   | Resultado da Transação
------------------------------------------------------------
Req #1   | HTTP 200       | 275.4ms    | ✔ SUCESSO (Fatura gerada e estoque debitado)
Req #2   | HTTP 400       | 278.1ms    | 🛡️ BLOQUEADO (Esta ordem já foi concluída)
Req #3   | HTTP 400       | 281.0ms    | 🛡️ BLOQUEADO (Esta ordem já foi concluída)
Req #4   | HTTP 400       | 283.5ms    | 🛡️ BLOQUEADO (Esta ordem já foi concluída)
Req #5   | HTTP 400       | 285.2ms    | 🛡️ BLOQUEADO (Esta ordem já foi concluída)

[Conclusão Distribuída]
 • Transações Efetivadas: 1 (estoque debitado estritamente em 1 unidade)
 • Transações Bloqueadas: 4 (exclusão mútua garantida via FOR UPDATE)
============================================================
```

O ensaio comprova que, mesmo sob carga concorrente originada externamente, o mecanismo de bloqueio pessimista assegura consistência estrita e preserva o inventário contra débitos duplicados.
