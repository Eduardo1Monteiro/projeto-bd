# Parte 3 — Integração de dados

O projeto do Apache Hop lê o PostgreSQL da Parte 1, o MongoDB da Parte 2 e os CSVs
de Ensino da UFS. O destino é um banco separado no mesmo servidor Amazon RDS
usado para a Parte 1. O workflow lê os bancos ativos, incluindo os registros
inseridos pelos CRUDs até a extração.

## Banco de destino

Crie um banco vazio, por exemplo `universidade_dw`. No `psql`, com o administrador
do PostgreSQL, crie o login de integração e defina a senha interativamente.

```sql
CREATE ROLE universidade_etl LOGIN;
\password universidade_etl
CREATE DATABASE universidade_dw;
GRANT CONNECT, TEMPORARY ON DATABASE universidade_dw TO universidade_etl;
```

Use uma conexão de administrador com **esse banco de destino** para instalar o
esquema, a rotina de publicação e as permissões do login de integração.

```bash
psql -X -v ON_ERROR_STOP=1 -d universidade_dw \
  -f parte3/sql/schema.sql -f parte3/sql/publish.sql -f parte3/sql/permissions.sql
```

O login do destino pode carregar os esquemas `etl` e `estrela`. No PostgreSQL
de origem, conceda ao login de extração `USAGE` no esquema `universidade` e
`SELECT` nas tabelas. No MongoDB, use um login com permissão de leitura no banco
da Parte 2.

## CSVs da UFS

Baixe os dez arquivos antes da apresentação. O script usa os CSVs do [grupo
Ensino da UFS](https://dados.ufs.br/group/ensino) e confere o cabeçalho de cada
arquivo com a definição do pipeline. Os arquivos ficam em `parte3/data/ufs`.

```bash
python3 parte3/download_ufs.py
```

Você também pode copiar os arquivos do portal para um diretório local com os
nomes originais e definir `ETL_UFS_DIR` como o caminho absoluto desse diretório.

## Projeto do Apache Hop

Use Apache Hop 2.20 com Java 21. O projeto usa a transformação **MongoDB Input**,
disponível na distribuição validada. Se a instalação do laboratório não a tiver,
instale `hop-tech-mongodb` pelo marketplace do Hop. [Apache Hop](https://hop.apache.org/download/)

Defina as variáveis no terminal que abrirá o Hop, ou na configuração de
ambiente do projeto. No Hop 2.20, use `export HOP_IMPORT_ENVIRONMENT_VARIABLES=Y`
se for passar as variáveis pelo terminal. Guarde as senhas fora do
repositório. [Variáveis no Hop](https://hop.apache.org/manual/latest/variables.html)

| Variáveis | Conteúdo |
| --- | --- |
| `ETL_SOURCE_PGHOST`, `ETL_SOURCE_PGPORT`, `ETL_SOURCE_PGDATABASE`, `ETL_SOURCE_PGUSER`, `ETL_SOURCE_PGPASSWORD` | Dados da conexão com o banco da Parte 1 |
| `ETL_DW_PGHOST`, `ETL_DW_PGPORT`, `ETL_DW_PGDATABASE`, `ETL_DW_PGUSER`, `ETL_DW_PGPASSWORD` | Dados da conexão com o banco de destino e o login de integração |
| `ETL_SOURCE_JDBC_OPTIONS`, `ETL_DW_JDBC_OPTIONS` | Para RDS, use `sslmode=verify-full&sslrootcert=/caminho/global-bundle.pem`. Para um servidor local sem TLS, use `sslmode=disable`. |
| `ETL_MONGO_CONNECTION` | `mongodb-atlas` para Atlas ou `mongodb-local` para um MongoDB local sem autenticação |
| `ETL_MONGO_HOST`, `ETL_MONGO_DATABASE` | Host, sem `mongodb+srv://`, e nome do banco da Parte 2 |
| `ETL_MONGO_USER`, `ETL_MONGO_PASSWORD` | Credenciais do usuário Atlas |
| `ETL_MONGO_PORT` | Porta do MongoDB na configuração local |
| `ETL_UFS_DIR` | Caminho absoluto da pasta com os CSVs |

No Hop GUI, registre `parte3` como diretório do projeto, usando
`project-config.json`. Abra `integrar-universidade.hwf` e execute com
a configuração `local`. O workflow gera seu próprio identificador de carga
e executa os pipelines na ordem necessária.

Pelo terminal, registre o projeto uma vez e execute o mesmo workflow.

```bash
"$HOP_HOME/hop-conf.sh" --project-create --project=universidade-etl \
  --project-home="$PWD/parte3" --project-config-file=project-config.json

"$HOP_HOME/hop-run.sh" --project=universidade-etl --runconfig=local \
  --file="$PWD/parte3/integrar-universidade.hwf"
```

## Modelo e conferência

- `fato_turma` tem uma linha por turma e aponta para disciplina, departamento
  responsável e semestre. `turma_professor` liga cada turma aos seus professores
  sem repetir as métricas de matrícula. `dim_professor` guarda nome, jornada,
  formação e departamento de lotação. `dim_disciplina` guarda código, nome,
  departamento responsável e créditos.
- PostgreSQL e MongoDB compartilham as chaves do dump da disciplina. Em caso de
  divergência para a mesma chave, a linha do PostgreSQL prevalece, e o MongoDB
  fornece chaves adicionais. O fato registra em `origens` todos os bancos em
  que sua turma foi encontrada. A UFS tem chaves próprias.
- A carga da UFS identifica a graduação pelo nível `G` do catálogo de componentes.
  Quando um código é usado por níveis diferentes, o nome do componente ajuda
  a resolver a diferença. Turmas sem nível identificável ficam contabilizadas
  em `estrela.carga`. Como o CSV não tem um identificador único da turma, a chave
  de origem combina os campos de identificação da oferta. Docentes sem cadastro no
  CSV atual mantêm o nome que consta na turma. Lotações com nome compartilhado
  por várias unidades mantêm a descrição sem presumir uma sigla.
- Nas fontes da disciplina, `cursa` fornece a quantidade de matriculados,
  a média das notas disponíveis e as contagens com nota `>= 5` e `< 5`. Para
  a UFS, usa-se `matriculados` do CSV e as métricas de notas ficam nulas.
- A publicação é atômica. As extrações usam um UUID por execução, a carga atualiza
  os fatos pela chave de origem e recria os vínculos de docência. Em caso de
  falha antes da publicação, o esquema estrela anterior permanece disponível.
  A área de integração da execução é removida após a publicação bem-sucedida.

Consulte o resultado no banco de destino.

```bash
psql -X -v ON_ERROR_STOP=1 -d universidade_dw -f parte3/sql/verify.sql
```
