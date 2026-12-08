# Trabalho Prático de Engenharia de Dados — `projeto-bd`

Projeto completo das três partes da disciplina de Engenharia de Dados (Prof. André Britto de Carvalho):

1. **Parte 1 — CRUD Relacional (`parte1/`):** API REST em TypeScript + Fastify conectada ao **PostgreSQL no Amazon RDS (AWS)**, contendo todas as 16 tabelas de `universidade.sql` e operações CRUD sobre `usuario`, `professor`, `turma` e `leciona`.
2. **Parte 2 — Modelagem e CRUD NoSQL (`parte2/`):** Mapeamento das 16 tabelas relacionais para coleções no **MongoDB Atlas (AWS)** com validadores `$jsonSchema`, índices únicos e integridade referencial transacional, além de API CRUD sobre `usuario`, `estudante`, `curso` e `vinculo`. Veja o relatório técnico completo em [`parte2/RELATORIO.md`](./parte2/RELATORIO.md).
3. **Parte 3 — Integração de Dados (`parte3/`):** Esquema estrela em um banco dedicado (`universidade_dw`) no Amazon RDS e workflow ETL no **Apache Hop 2.20** integrando o PostgreSQL (Parte 1), o MongoDB (Parte 2) e os 10 CSVs de Ensino da UFS (2020–2026). Veja o guia técnico em [`parte3/README.md`](./parte3/README.md).

---

## Estrutura do Repositório

```text
projeto-bd/
├── parte1/                  # API CRUD PostgreSQL (Fastify + pg + TypeScript)
│   ├── src/                 # app.ts, repository.ts, resources.ts, server.ts
│   └── universidade.sql     # Dump relacional completo (16 tabelas)
├── parte2/                  # Modelagem e API CRUD MongoDB (Fastify + mongodb)
│   ├── data/                # Seed JSON das 16 coleções mapeadas
│   ├── src/                 # app.ts, database.ts, model.ts, setup.ts, store.ts, server.ts
│   └── RELATORIO.md         # Pesquisa NoSQL, mapeamento e restrições de integridade
├── parte3/                  # Projeto Apache Hop 2.20 + SQL do Esquema Estrela
│   ├── integrar-universidade.hwf
│   ├── pipelines/           # 8 pipelines .hpl (extração PG, Mongo, UFS e publicação)
│   ├── metadata/            # Conexões e run configs do Apache Hop
│   ├── sql/                 # schema.sql, publish.sql, permissions.sql, verify.sql
│   ├── download_ufs.py      # Download e verificação dos 10 CSVs do dados.ufs.br
│   ├── .env.example         # Modelo de variáveis de ambiente (sem credenciais)
│   └── README.md            # Instruções detalhadas da Parte 3
└── scripts/                 # Scripts interativos de demonstração (CRUD + efeitos no banco)
    ├── demo_parte1.sh
    ├── demo_parte2.sh
    └── demo_parte3.sh
```

---

## Arquitetura de Execução na AWS

- **Amazon RDS (PostgreSQL 18, `us-east-1`, TLS `verify-full`):**
  - Database `universidade`: 16 tabelas relacionais da Parte 1 (usuário de aplicação `universidade_app`).
  - Database `universidade_dw`: esquemas `estrela` e `etl` da Parte 3 (usuário de integração `universidade_etl`, com leitura em `universidade` e carga em `universidade_dw`).
- **MongoDB Atlas (AWS `us-east-1`):**
  - Database `universidade` com as 16 coleções validadas por `$jsonSchema` e transações ACID multi-documento.
- **Amazon EC2 (Ubuntu Linux, Node.js v22, Java 21, Apache Hop 2.20):**
  - `parte1-api.service` (systemd): API da Parte 1 na porta `3000`.
  - `parte2-api.service` (systemd): API da Parte 2 na porta `3001`.
  - Apache Hop 2.20 (`/opt/hop`, com plugin `hop-tech-mongodb`): executa `integrar-universidade.hwf` integrando RDS + Atlas + CSVs UFS.

---

## Execução Rápida

### Parte 1 (requer Node.js >= 22)
```bash
cd parte1
npm ci && npm run build
# Defina PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD, PGSSLMODE, PGSSLROOTCERT, HOST, PORT
npm start
```
Endpoints: `/usuarios`, `/professores`, `/turmas`, `/leciona` (`GET`, `POST`, `PATCH`, `DELETE`).

### Parte 2 (requer Node.js >= 22)
```bash
cd parte2
npm ci && npm run build
# Defina MONGODB_URI, MONGODB_DATABASE, HOST, PORT
npm run setup
npm start
```
Endpoints: `/usuarios`, `/estudantes`, `/cursos`, `/vinculos` (`GET`, `POST`, `PATCH`, `DELETE`).

### Parte 3 (requer Java 21 e Apache Hop 2.20 + plugin `hop-tech-mongodb`)
```bash
python3 parte3/download_ufs.py
# Exporte as variáveis descritas em parte3/.env.example (com HOP_IMPORT_ENVIRONMENT_VARIABLES=Y)
"$HOP_HOME/hop-conf.sh" --project-create --project=universidade-etl \
  --project-home="$PWD/parte3" --project-config-file=project-config.json
"$HOP_HOME/hop-run.sh" --project=universidade-etl --runconfig=local \
  --file="$PWD/parte3/integrar-universidade.hwf"
psql -X -v ON_ERROR_STOP=1 -d universidade_dw -f parte3/sql/verify.sql
```

---

## Scripts de Demonstração (Apresentação / Vídeos)

Os scripts em `scripts/` executam cada operação HTTP passo a passo (com pausa `[Enter]` para narração — ou modo automático com `--auto`) e consultam diretamente o banco de dados logo após cada operação para comprovar o efeito real:

- `scripts/demo_parte1.sh` — CRUD completo + restrições da Parte 1 e consultas em tempo real no PostgreSQL RDS.
- `scripts/demo_parte2.sh` — CRUD completo + restrições (incluindo `ON DELETE SET NULL`) da Parte 2 e consultas em tempo real no MongoDB Atlas.
- `scripts/demo_parte3.sh` — Insere dado via CRUD da Parte 1, mostra o DW vazio, executa o workflow no Apache Hop e valida o esquema estrela com `verify.sql` (com limpeza opcional ao final).
