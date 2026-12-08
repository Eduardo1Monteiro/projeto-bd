#!/usr/bin/env bash
# Demonstração interativa da Parte 1 (CRUD Relacional - PostgreSQL/RDS)
# Uso:
#   ./scripts/demo_parte1.sh [--auto]
# Variáveis opcionais:
#   API_URL   (padrão: http://34.202.236.95:3000)

set -euo pipefail

AUTO=false
PACE_SEC=0
CLEAR_SECTIONS=false
for arg in "$@"; do
  case "$arg" in
    --auto) AUTO=true ;;
    --pace=*) AUTO=true; PACE_SEC="${arg#--pace=}"; CLEAR_SECTIONS=true ;;
    --clear) CLEAR_SECTIONS=true ;;
  esac
done

API_URL="${API_URL:-http://34.202.236.95:3000}"

# Carrega credenciais de leitura no RDS sem imprimir senhas
load_pg_env() {
  if [[ -n "${PGHOST:-}" && -n "${PGUSER:-}" && -n "${PGPASSWORD:-}" ]]; then
    return
  fi
  if [[ -f "$HOME/.config/projeto-bd/parte1.env" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$HOME/.config/projeto-bd/parte1.env"
    set +a
  elif [[ -f "$HOME/.config/projeto-bd/parte1.fish" ]]; then
    eval "$(python3 - <<'PY'
import os, shlex
with open(os.path.expanduser("~/.config/projeto-bd/parte1.fish")) as f:
    for line in f:
        line = line.strip()
        if not line.startswith("set -gx "):
            continue
        parts = shlex.split(line)
        if len(parts) >= 4 and parts[2] != "PATH":
            print(f"export {parts[2]}={shlex.quote(parts[3])}")
PY
)"
  else
    echo "Erro: configure PGHOST/PGUSER/PGPASSWORD ou ~/.config/projeto-bd/parte1.{env,fish}." >&2
    exit 1
  fi
}

load_pg_env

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
  elif [[ "$PACE_SEC" != "0" ]]; then
    sleep "$PACE_SEC"
  else
    echo ""
  fi
}

section() {
  if [[ "$CLEAR_SECTIONS" == true ]]; then
    clear 2>/dev/null || true
  fi
  echo -e "\n${CYAN}====================================================================${RESET}"
  echo -e "${BOLD}${CYAN}  $1${RESET}"
  echo -e "${CYAN}====================================================================${RESET}"
}

api_call() {
  local method="$1"
  local path="$2"
  local body="${3:-}"
  echo -e "${GREEN}>>> API ${method} ${API_URL}${path}${RESET}"
  if [[ -n "$body" ]]; then
    echo "$body" | python3 -m json.tool
  fi
  local resp http_code json_body
  if [[ -n "$body" ]]; then
    resp=$(curl -sS -w "\n%{http_code}" -X "$method" "${API_URL}${path}" \
      -H "Content-Type: application/json" -d "$body")
  else
    resp=$(curl -sS -w "\n%{http_code}" -X "$method" "${API_URL}${path}")
  fi
  http_code=$(echo "$resp" | tail -n 1)
  json_body=$(echo "$resp" | sed '$d')
  echo -e "${BOLD}HTTP ${http_code}:${RESET}"
  if [[ -n "$json_body" ]]; then
    echo "$json_body" | python3 -m json.tool 2>/dev/null || echo "$json_body"
  fi
  LAST_HTTP="$http_code"
  LAST_BODY="$json_body"
}

db_query() {
  local sql="$1"
  echo -e "\n${MAGENTA}>>> EFEITO NO POSTGRESQL (Amazon RDS):${RESET}"
  psql -X -v ON_ERROR_STOP=1 -c "$sql"
}

TEST_CPF="99911122233"
TEST_MAT="D999901"
TURMA_ID=""

cleanup() {
  if [[ -n "${TURMA_ID:-}" ]]; then
    curl -sS -X DELETE "${API_URL}/leciona/${TURMA_ID}/${TEST_MAT}" >/dev/null 2>&1 || true
    curl -sS -X DELETE "${API_URL}/turmas/${TURMA_ID}" >/dev/null 2>&1 || true
  fi
  curl -sS -X DELETE "${API_URL}/professores/${TEST_MAT}" >/dev/null 2>&1 || true
  curl -sS -X DELETE "${API_URL}/usuarios/${TEST_CPF}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

clear 2>/dev/null || true
section "PARTE 1 — CRUD RELACIONAL (PostgreSQL no Amazon RDS + Fastify na EC2)"
echo "API: ${API_URL}"
echo "Banco: ${PGDATABASE} @ ${PGHOST} (TLS: ${PGSSLMODE:-verify-full})"
db_query "SELECT count(*) AS total_tabelas_universidade FROM information_schema.tables WHERE table_schema = 'universidade';"
db_query "SELECT table_name FROM information_schema.tables WHERE table_schema = 'universidade' ORDER BY table_name;"
pause

section "1. USUARIO — CREATE (POST /usuarios)"
api_call POST "/usuarios" "{\"cpf\":\"${TEST_CPF}\",\"nome\":\"Maria Demo RDS\",\"dataNascimento\":\"1990-08-15\",\"email\":[\"maria.demo@ufs.br\"],\"telefone\":[\"79999990001\"],\"login\":\"maria_demo_p1\",\"senha\":\"senha_secreta\"}"
db_query "SELECT cpf, nome, data_nascimento, email, login FROM universidade.usuario WHERE cpf = ${TEST_CPF};"
pause

section "2. USUARIO — READ (GET /usuarios/:cpf) e UPDATE (PATCH /usuarios/:cpf)"
api_call GET "/usuarios/${TEST_CPF}"
api_call PATCH "/usuarios/${TEST_CPF}" "{\"nome\":\"Maria Demo Atualizada\",\"email\":[\"maria.nova@ufs.br\"]}"
db_query "SELECT cpf, nome, email, login FROM universidade.usuario WHERE cpf = ${TEST_CPF};"
pause

section "3. RESTRICOES — Chave duplicada (409) e NOT NULL (400)"
api_call POST "/usuarios" "{\"cpf\":\"${TEST_CPF}\",\"nome\":\"Duplicada\"}"
api_call POST "/usuarios" "{\"cpf\":\"99911122234\"}"
pause

section "4. PROFESSOR — CREATE (POST) e UPDATE (PATCH)"
api_call POST "/professores" "{\"matProfessor\":\"${TEST_MAT}\",\"cpf\":\"${TEST_CPF}\",\"departamento\":\"DCOMP\",\"formacao\":\"Doutorado\",\"dataAdmissao\":\"2024-02-01\",\"tipoJornadaTrabalho\":\"DE\",\"salario\":14000}"
db_query "SELECT mat_professor, cpf, departamento, formacao, tipo_jornada_trabalho, salario FROM universidade.professor WHERE mat_professor = '${TEST_MAT}';"
pause
api_call PATCH "/professores/${TEST_MAT}" "{\"tipoJornadaTrabalho\":\"40h\",\"salario\":14500}"
db_query "SELECT mat_professor, departamento, tipo_jornada_trabalho, salario FROM universidade.professor WHERE mat_professor = '${TEST_MAT}';"
pause

section "5. TURMA — CREATE (POST) e UPDATE (PATCH)"
api_call POST "/turmas" "{\"codDisc\":\"COMP0311\",\"numero\":90,\"ano\":2019,\"semestre\":1}"
TURMA_ID=$(echo "$LAST_BODY" | python3 -c "import sys, json; print(json.load(sys.stdin)['idTurma'])")
db_query "SELECT id_turma, cod_disc, numero, ano, semestre FROM universidade.turma WHERE id_turma = ${TURMA_ID};"
pause
api_call PATCH "/turmas/${TURMA_ID}" "{\"numero\":91}"
db_query "SELECT id_turma, cod_disc, numero, ano, semestre FROM universidade.turma WHERE id_turma = ${TURMA_ID};"
pause

section "6. LECIONA — CREATE (POST), READ (GET) e UPDATE (PATCH)"
api_call POST "/leciona" "{\"idTurma\":${TURMA_ID},\"matProfessor\":\"${TEST_MAT}\"}"
db_query "SELECT id_turma, mat_professor FROM universidade.leciona WHERE id_turma = ${TURMA_ID};"
pause
api_call GET "/leciona/${TURMA_ID}/${TEST_MAT}"
api_call PATCH "/leciona/${TURMA_ID}/${TEST_MAT}" "{\"idTurma\":${TURMA_ID},\"matProfessor\":\"${TEST_MAT}\"}"
pause

section "7. DELETE — Removendo em ordem (leciona -> turma -> professor -> usuario)"
api_call DELETE "/leciona/${TURMA_ID}/${TEST_MAT}"
api_call DELETE "/turmas/${TURMA_ID}"
api_call DELETE "/professores/${TEST_MAT}"
api_call DELETE "/usuarios/${TEST_CPF}"
TURMA_ID=""
db_query "SELECT 'usuario' AS tabela, count(*) FROM universidade.usuario WHERE cpf = ${TEST_CPF}
UNION ALL SELECT 'professor', count(*) FROM universidade.professor WHERE mat_professor = '${TEST_MAT}';"

section "FIM DA DEMONSTRACAO — PARTE 1 CONCLUIDA COM SUCESSO!"
