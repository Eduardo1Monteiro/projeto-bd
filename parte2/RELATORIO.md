# Parte 2 — Relatório Técnico: Modelagem e CRUD NoSQL (MongoDB)

## 1. Pesquisa e Estudo de SGBDs NoSQL

Bancos de dados NoSQL surgiram para atender demandas de flexibilidade de esquema, escalabilidade horizontal e diferentes padrões de acesso que nem sempre se ajustam ao modelo relacional tabular. Na literatura, classificam-se em quatro famílias principais:

| Família NoSQL | Representação dos dados | Exemplos | Casos de uso típicos |
| --- | --- | --- | --- |
| **Chave-Valor (Key-Value)** | Pares opacos `chave -> valor` indexados apenas pela chave | Redis, Amazon DynamoDB | Cache distribuído, sessões, contadores |
| **Colunas Largas (Wide-Column)** | Famílias de colunas esparsas organizadas por chave de linha e partição | Apache Cassandra, HBase | Séries temporais, alta taxa de escrita |
| **Grafos (Graph)** | Nós (entidades), arestas (relacionamentos) e propriedades | Neo4j, Amazon Neptune | Redes sociais, recomendações, caminhos |
| **Orientado a Documentos (Document)** | Documentos semiestruturados (JSON/BSON) agrupados em coleções | **MongoDB**, CouchDB | Aplicações web, catálogos, modelos de domínio ricos |

### Escolha do SGBD: MongoDB

O **MongoDB** (família orientada a documentos, hospedado via MongoDB Atlas em infraestrutura AWS `us-east-1`) foi adotado por atender integralmente aos requisitos do trabalho:

- Representa naturalmente atributos multivalorados do esquema `universidade` (como `email` e `telefone` em `usuario`) como arrays nativos em BSON, sem necessidade de tabelas auxiliares.
- Oferece **validação de esquema no próprio banco** via `$jsonSchema`, permitindo impor tipos, faixas, enums e campos obrigatórios (`NOT NULL`).
- Suporta **índices únicos** (simples, compostos e parciais com `partialFilterExpression`) para garantir chaves primárias e candidatas.
- Suporta **transações ACID multi-documento** em replica sets/Atlas (`readConcern: snapshot`, `writeConcern: majority`), viabilizando checagem atômica de integridade referencial e ações em cascata entre coleções.

---

## 2. Métodos de Mapeamento Relacional para NoSQL (Documentos)

Na conversão de um projeto lógico relacional para bancos orientados a documentos existem duas estratégias clássicas (e seu uso híbrido):

1. **Embutimento (Embedding / Desnormalização):** incorporar entidades filhas como subdocumentos ou arrays dentro do documento pai. É vantajoso para relações 1:1 ou 1:N fortemente acopladas e sem compartilhamento, reduzindo `JOIN`s, mas gera duplicação e anomalias de atualização quando a entidade filha é referenciada por múltiplas coleções ou possui ciclo de vida próprio.
2. **Referenciamento (Normalized / Coleções separadas):** mapear cada tabela relacional para uma coleção própria, preservando chaves de referência entre documentos. É indicado quando há relacionamentos N:M, múltiplos caminhos de referência entre entidades e necessidade de manter consistência estrita em atualizações e exclusões.

### Estratégia adotada para o esquema `universidade`

No esquema `universidade`, entidades centrais participam de múltiplas relações cruzadas — por exemplo, `usuario` é referenciado por `professor` e `estudante`; `professor` é referenciado por `departamento` (chefe), `plano` e `leciona`; `turma` é referenciada por `leciona`, `alocacao` e `cursa`; `disciplina` possui autorrelacionamento (`pre_req`).

Por isso, adotou-se o **mapeamento por referenciamento (1 tabela -> 1 coleção)** para todas as **16 entidades** do script `universidade.sql`, aliado a:
- **Embutimento nativo de atributos multivalorados** (`email` e `telefone` como arrays de strings em `usuario`);
- **Coleção auxiliar de controle `universityState`** para manter sequências numéricas auto-incrementais (`idCurso`, `idVinculo`, `idSala`, `idHorario`, `idTurma`) e uma revisão monotônica usada para serializar transações de validação referencial.

---

## 3. Mapeamento das 16 Tabelas de `universidade.sql`

Todas as 16 tabelas do esquema relacional foram mapeadas em [`parte2/src/model.ts`](./src/model.ts) e populadas a partir de [`parte2/data/universidade.json`](./data/universidade.json) via `npm run setup`:

| Coleção MongoDB | Chave Lógica (`primaryKey`) | Chaves Únicas Adicionais | Referências (FKs) e Ação em `DELETE` |
| --- | --- | --- | --- |
| `usuario` | `cpf` | `login` (parcial) | — |
| `professor` | `matProfessor` | `cpf` (parcial) | `cpf -> usuario.cpf` (`SET NULL`), `departamento -> departamento.codDepto` (`SET NULL`) |
| `departamento` | `codDepto` | — | `chefe -> professor.matProfessor` (`SET NULL`) |
| `curso` | `idCurso` (seq.) | `(nome, turno, campus, nivel)` | — |
| `estudante` | `matEstudante` | `cpf` (parcial) | `cpf -> usuario.cpf` (`SET NULL`) |
| `vinculo` | `idVinculo` (seq.) | — | `matEstudante -> estudante.matEstudante` (`SET NULL`), `curso -> curso.idCurso` (`SET NULL`) |
| `projeto` | `idProjeto` | — | — |
| `plano` | `(matEstudante, ano)` | — | `idProjeto -> projeto.idProjeto` (`CASCADE`), `matProfessor -> professor.matProfessor` (`SET NULL`), `matEstudante -> estudante.matEstudante` (`RESTRICT`) |
| `disciplina` | `codDisc` | — | `preReq -> disciplina.codDisc` (`SET NULL`), `deptoResponsavel -> departamento.codDepto` (`SET NULL`) |
| `semestre` | `(ano, semestre)` | — | — |
| `sala` | `idSala` (seq.) | — | — |
| `horario` | `idHorario` (seq.) | — | — |
| `turma` | `idTurma` (seq.) | `(codDisc, numero, semestre, ano)` | `codDisc -> disciplina.codDisc` (`CASCADE`), `(ano, semestre) -> semestre.(ano, semestre)` (`RESTRICT`) |
| `leciona` | `(idTurma, matProfessor)` | — | `idTurma -> turma.idTurma` (`CASCADE`), `matProfessor -> professor.matProfessor` (`CASCADE`) |
| `alocacao` | `(idTurma, idHorario)` | `(idHorario, idSala)` | — |
| `cursa` | `(matEstudante, idTurma)` | — | `idTurma -> turma.idTurma` (`CASCADE`), `matEstudante -> estudante.matEstudante` (`CASCADE`) |

---

## 4. Garantia das Restrições de Integridade

Como o MongoDB não oferece nativamente `FOREIGN KEY` com `ON DELETE/ON UPDATE`, as quatro categorias de restrições exigidas no enunciado foram garantidas em **duas camadas complementares** (camada do SGBD MongoDB + camada transacional da aplicação em [`database.ts`](./src/database.ts) e [`store.ts`](./src/store.ts)):

### 4.1 Restrição de Chave (Chave Primária e Chaves Únicas)
- **No MongoDB (`createSchema`):** toda coleção recebe um índice único chamado `primaryKey` sobre `model.key` (simples ou composto). Chaves candidatas definidas em `model.unique` (como `usuario.login`, `estudante.cpf`, `professor.cpf` e `(nome, turno, campus, nivel)` em `curso`) recebem índices únicos com `partialFilterExpression` filtrando valores não nulos — reproduzindo exatamente a semântica `UNIQUE` do PostgreSQL (que permite múltiplos `NULL`).
- **Sequências:** chaves geradas automaticamente (`idCurso`, `idVinculo`, etc.) são obtidas atomicamente com `findOneAndUpdate` + `$inc` na coleção `universityState` dentro da transação.
- **Erro na API:** violações de unicidade (código Mongo `11000`) retornam **HTTP `409 Conflict`**.

### 4.2 Restrição de `NOT NULL` (Obrigatoriedade)
- **No MongoDB (`$jsonSchema`):** os campos de chave primária e os campos em `model.required` (ex.: `usuario.nome`, `curso.nome`, `curso.turno`, `departamento.nome`, `disciplina.nome`) entram na lista `required` do validador `$jsonSchema` e têm `bsonType` estrito (sem `'null'`), enquanto campos opcionais aceitam `[tipo, 'null']`.
- **Na API (Fastify/Ajv):** a validação de corpo de entrada rejeita requisições sem campos obrigatórios com **HTTP `400 Bad Request`** antes mesmo de tocar no banco; caso uma escrita direta viole o `$jsonSchema` (código Mongo `121`), a API também retorna **HTTP `400`**.

### 4.3 Restrição de Domínio (Tipos, Enums, Tamanhos e Faixas)
- **No MongoDB (`$jsonSchema`) e na API (Ajv):** cada campo tem seu domínio explicitado em `model.ts` e traduzido para `$jsonSchema` via `bsonFieldSchema`:
  - **Enums fechados:** `curso.grau` (`Bacharelado`, `Licenciatura Plena`), `curso.turno` (`Matutino`, `Vespertino`, `Noturno`, `Turno Indefinido`), `curso.nivel` (`Graduação`, `Mestrado`, `Doutorado`, `Lato`), `vinculo.status` (`Ativo`, `Cancelada`, `Formando`, `Graduado`), `professor.formacao`, `professor.tipoJornadaTrabalho`.
  - **Faixas numéricas:** `estudante.mc` (`-99` a `99`), `disciplina.creditos` (`1` a `11`), `departamento.orcamento` (`> 0`, `exclusiveMinimum: true`), limites de `int32`/`smallInt`.
  - **Formato e tamanho:** `maxLength` equivalente aos `VARCHAR(n)` do PostgreSQL, padrão regex para `cpf` (1 a 13 dígitos normalizados), formato ISO `date` convertido para BSON `Date`, e `additionalProperties: false` para impedir campos fora do esquema.

### 4.4 Restrição de Integridade Referencial
- **Transações multi-documento serializadas (`writeTransaction`):** todas as operações de escrita (`POST`, `PATCH`, `DELETE`) executam dentro de uma transação MongoDB com `readConcern: 'snapshot'` e `writeConcern: 'majority'`, iniciando com um incremento atômico no documento `universityState` (`$inc: { revision: 1 }`) para serializar verificações concorrentes entre coleções.
- **Validação na criação e atualização (`validateReferences`):** antes de inserir ou atualizar um documento, a aplicação verifica na transação se todo valor não nulo de chave estrangeira existe na coleção alvo (ex.: `estudante.cpf` em `usuario`, `vinculo.matEstudante` em `estudante`, `vinculo.curso` em `curso`). Se não existir, lança `ReferenceConflict` (**HTTP `409 Conflict`**) e aborta a transação.
- **Propagação em `UPDATE` e `DELETE` (`applyIncomingReferences`):** ao atualizar uma chave referenciada ou remover um registro pai, a aplicação aplica automaticamente a política definida no esquema relacional:
  - `SET NULL` (ex.: remover `usuario` limpa `estudante.cpf`; remover `curso` ou `estudante` define `vinculo.curso = null` ou `vinculo.matEstudante = null`);
  - `CASCADE` (ex.: remover `estudante` ou `turma` remove linhas dependentes em `cursa`/`leciona`);
  - `RESTRICT` (ex.: impedir remoção de `estudante` se referenciado na chave primária composta de `plano`, retornando **HTTP `409`**).

---

## 5. CRUD Implementado (Endpoints e Efeitos no Banco)

A API Fastify ([`parte2/src/app.ts`](./src/app.ts)) expõe CRUD completo para as quatro entidades solicitadas, sem nunca retornar o campo `senha` nas respostas de `/usuarios`:

| Recurso | Coleção | `POST` (Insert) | `GET` (Read) | `PATCH` (Update) | `DELETE` (Delete) |
| --- | --- | --- | --- | --- | --- |
| Usuários | `usuario` | `POST /usuarios` | `GET /usuarios`, `GET /usuarios/:cpf` | `PATCH /usuarios/:cpf` | `DELETE /usuarios/:cpf` |
| Estudantes | `estudante` | `POST /estudantes` | `GET /estudantes`, `GET /estudantes/:matEstudante` | `PATCH /estudantes/:matEstudante` | `DELETE /estudantes/:matEstudante` |
| Cursos | `curso` | `POST /cursos` | `GET /cursos`, `GET /cursos/:idCurso` | `PATCH /cursos/:idCurso` | `DELETE /cursos/:idCurso` |
| Vínculos | `vinculo` | `POST /vinculos` | `GET /vinculos`, `GET /vinculos/:idVinculo` | `PATCH /vinculos/:idVinculo` | `DELETE /vinculos/:idVinculo` |

Para demonstrar cada operação e seu efeito imediato no MongoDB Atlas (incluindo as restrições de chave, domínio, `NOT NULL` e `ON DELETE SET NULL`), consulte o script interativo [`scripts/demo_parte2.sh`](../scripts/demo_parte2.sh).
