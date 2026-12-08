#!/usr/bin/env bash
# Demonstração interativa da Parte 3 (Integração de Dados - Apache Hop + Esquema Estrela)
# Fluxo pensado para gravação/apresentação:
#   1) Insere um novo professor e uma nova turma via CRUD da Parte 1
#   2) Esvazia o esquema estrela (simulando o cenário da avaliação)
#   3) Executa integrar-universidade.hwf no Apache Hop 2.20 na EC2
#   4) Executa verify.sql e mostra a nova turma do CRUD integrada com origens = {postgres}
#   5) Limpa os dados de teste do CRUD e recarrega o DW limpo (opcional no modo interativo)
#
# Uso:
#   ./scripts/demo_parte3.sh [--auto]

set -euo pipefail

AUTO=false
if [[ "${1:-}" == "--auto" ]]; then
  AUTO=true
fi

EC2_HOST="${EC2_HOST:-34.202.236.95}"
API_P1="${API_P1:-http://${EC2_HOST}:3000}"
SSH_KEY="${SSH_KEY:-$HOME/Downloads/archlinux.pem}"

BOLD='\033[1m'
CYAN='\033[1;36m'
GREEN='\033[1;32m'
YELLOW='\033[1;33m'
MAGENTA='\033[1;35m'
RESET='\033[0m'

pause() {
  if [[ "$AUTO" == false ]]; then
    echo -e "\n${YELLOW}[Pressione ENTER para continuar...]${RESET}"
    read -r
  else
    echo ""
  fi
}

section() {
  echo -e "\n${CYAN}====================================================================${RESET}"
  echo -e "${BOLD}${CYAN}  $1${RESET}"
  echo -e "${CYAN}====================================================================${RESET}"
}

ec2_run() {
  local cmd="$1"
  if [[ -f "/home/ubuntu/.config/projeto-bd/parte3-hop.env" && -x "/opt/hop/hop-run.sh" ]]; then
    bash -ceu "$cmd"
  else
    ssh -i "$SSH_KEY" -o BatchMode=yes "ubuntu@${EC2_HOST}" "$cmd"
  fi
}

dw_query() {
  local sql="$1"
  ec2_run "
    set -euo pipefail
    source /home/ubuntu/.config/projeto-bd/parte3-hop.env
    export PGHOST=\"\$ETL_DW_PGHOST\" PGPORT=\"\$ETL_DW_PGPORT\" PGDATABASE=\"\$ETL_DW_PGDATABASE\"
    export PGUSER=\"\$ETL_DW_PGUSER\" PGPASSWORD=\"\$ETL_DW_PGPASSWORD\"
    export PGSSLMODE=\"verify-full\" PGSSLROOTCERT=\"/home/ubuntu/.config/projeto-bd/global-bundle.pem\"
    psql -X -v ON_ERROR_STOP=1 -c \"$sql\"
  "
}

TEST_CPF="77711122233"
TEST_MAT="P999901"
TURMA_ID=""

cleanup_crud() {
  if [[ -n "${TURMA_ID:-}" ]]; then
    curl -sS -X DELETE "${API_P1}/leciona/${TURMA_ID}/${TEST_MAT}" >/dev/null 2>&1 || true
    curl -sS -X DELETE "${API_P1}/turmas/${TURMA_ID}" >/dev/null 2>&1 || true
    TURMA_ID=""
  fi
  curl -sS -X DELETE "${API_P1}/professores/${TEST_MAT}" >/dev/null 2>&1 || true
  curl -sS -X DELETE "${API_P1}/usuarios/${TEST_CPF}" >/dev/null 2>&1 || true
}
trap cleanup_crud EXIT

clear 2>/dev/null || true
section "PARTE 3 — INTEGRACAO DE DADOS (Apache Hop 2.20 -> RDS universidade_dw)"
echo "Fontes integradas:"
echo "  1. PostgreSQL RDS (universidade — Parte 1 + registros novos via CRUD)"
echo "  2. MongoDB Atlas  (universidade — Parte 2)"
echo "  3. 10 CSVs Ensino da UFS (Unidades, Docentes, Componentes, Turmas 2020–2026)"
pause

section "1. INSERINDO NOVO PROFESSOR E NOVA TURMA VIA CRUD DA PARTE 1"
echo -e "${GREEN}>>> Criando usuario, professor, turma e leciona em ${API_P1}${RESET}"
curl -sS -X POST "${API_P1}/usuarios" -H "Content-Type: application/json" \
  -d "{\"cpf\":\"${TEST_CPF}\",\"nome\":\"Prof Demo Integracao\"}" | python3 -m json.tool
curl -sS -X POST "${API_P1}/professores" -H "Content-Type: application/json" \
  -d "{\"matProfessor\":\"${TEST_MAT}\",\"cpf\":\"${TEST_CPF}\",\"departamento\":\"DCOMP\",\"formacao\":\"Doutorado\",\"tipoJornadaTrabalho\":\"DE\"}" | python3 -m json.tool
TURMA_JSON=$(curl -sS -X POST "${API_P1}/turmas" -H "Content-Type: application/json" \
  -d "{\"codDisc\":\"COMP0311\",\"numero\":88,\"ano\":2019,\"semestre\":1}")
echo "$TURMA_JSON" | python3 -m json.tool
TURMA_ID=$(echo "$TURMA_JSON" | python3 -c "import sys, json; print(json.load(sys.stdin)['idTurma'])")
curl -sS -X POST "${API_P1}/leciona" -H "Content-Type: application/json" \
  -d "{\"idTurma\":${TURMA_ID},\"matProfessor\":\"${TEST_MAT}\"}" | python3 -m json.tool
pause

section "2. ESVAZIANDO O ESQUEMA ESTRELA (CENARIO DA AVALIACAO)"
dw_query "
DELETE FROM estrela.turma_professor;
DELETE FROM estrela.fato_turma;
DELETE FROM estrela.dim_professor;
DELETE FROM estrela.dim_disciplina;
DELETE FROM estrela.dim_departamento;
DELETE FROM estrela.dim_semestre;
DELETE FROM estrela.carga;
" >/dev/null
echo -e "${MAGENTA}>>> Contagem atual das tabelas em estrela.* (todas vazias):${RESET}"
dw_query "
SELECT 'dim_departamento' AS tabela, count(*) FROM estrela.dim_departamento
UNION ALL SELECT 'dim_disciplina', count(*) FROM estrela.dim_disciplina
UNION ALL SELECT 'dim_professor', count(*) FROM estrela.dim_professor
UNION ALL SELECT 'dim_semestre', count(*) FROM estrela.dim_semestre
UNION ALL SELECT 'fato_turma', count(*) FROM estrela.fato_turma
UNION ALL SELECT 'turma_professor', count(*) FROM estrela.turma_professor
UNION ALL SELECT 'carga', count(*) FROM estrela.carga;
"
pause

section "3. EXECUTANDO WORKFLOW integrar-universidade.hwf NO APACHE HOP 2.20"
ec2_run "
  set -euo pipefail
  source /home/ubuntu/.config/projeto-bd/parte3-hop.env
  cd /home/ubuntu/projeto-bd
  /opt/hop/hop-run.sh \
    --project=universidade-etl \
    --runconfig=local \
    --file=\"\$PWD/parte3/integrar-universidade.hwf\" \
    2>&1 | grep -E 'Starting workflow|Starting action|Finished action|Pipeline duration|Workflow duration|Finished processing|ERROR'
"
pause

section "4. VALIDANDO ESQUEMA ESTRELA POPULADO (parte3/sql/verify.sql)"
ec2_run "
  set -euo pipefail
  source /home/ubuntu/.config/projeto-bd/parte3-hop.env
  export PGHOST=\"\$ETL_DW_PGHOST\" PGPORT=\"\$ETL_DW_PGPORT\" PGDATABASE=\"\$ETL_DW_PGDATABASE\"
  export PGUSER=\"\$ETL_DW_PGUSER\" PGPASSWORD=\"\$ETL_DW_PGPASSWORD\"
  export PGSSLMODE=\"verify-full\" PGSSLROOTCERT=\"/home/ubuntu/.config/projeto-bd/global-bundle.pem\"
  psql -X -v ON_ERROR_STOP=1 -f /home/ubuntu/projeto-bd/parte3/sql/verify.sql
"
pause

section "5. COMPROVANDO A NOVA TURMA DO CRUD NO ESQUEMA ESTRELA"
dw_query "
SELECT f.codigo_origem AS id_turma, d.codigo AS disciplina, d.nome, f.codigo_turma,
       s.ano, s.periodo, f.origens,
       ARRAY(SELECT p.nome FROM estrela.turma_professor tp
             JOIN estrela.dim_professor p USING (professor_id)
             WHERE tp.turma_id = f.turma_id) AS professores
FROM estrela.fato_turma f
JOIN estrela.dim_disciplina d USING (disciplina_id)
JOIN estrela.dim_semestre s USING (semestre_id)
WHERE f.origens = ARRAY['postgres'];
"
pause

section "6. LIMPEZA DOS DADOS DE DEMONSTRACAO E RECARGA LIMPA DO DW"
cleanup_crud
echo "Registros de demonstracao removidos da Parte 1. Reexecutando Hop para restaurar DW limpo..."
ec2_run "
  set -euo pipefail
  source /home/ubuntu/.config/projeto-bd/parte3-hop.env
  cd /home/ubuntu/projeto-bd
  /opt/hop/hop-run.sh --project=universidade-etl --runconfig=local \
    --file=\"\$PWD/parte3/integrar-universidade.hwf\" >/dev/null 2>&1
"
dw_query "SELECT run_id, linhas_postgres, linhas_mongodb, turmas_ufs_lidas, fatos_publicados FROM estrela.carga ORDER BY concluida_em DESC LIMIT 1;"

section "FIM DA DEMONSTRACAO — PARTE 3 CONCLUIDA COM SUCESSO!"
