#!/usr/bin/env bash
# Demonstração interativa da Parte 2 (Modelagem e CRUD NoSQL - MongoDB Atlas)
# Uso:
#   ./scripts/demo_parte2.sh [--auto]
# Variáveis opcionais:
#   API_URL  (padrão: http://34.202.236.95:3001)
#   EC2_HOST (padrão: 34.202.236.95)
#   SSH_KEY  (padrão: $HOME/Downloads/archlinux.pem)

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

EC2_HOST="${EC2_HOST:-34.202.236.95}"
API_URL="${API_URL:-http://${EC2_HOST}:3001}"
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

# Executa consulta direta no MongoDB Atlas (localmente na EC2 ou via SSH) sem expor URI/senha
mongo_eval() {
  local js_code="$1"
  echo -e "\n${MAGENTA}>>> EFEITO NO MONGODB ATLAS:${RESET}"
  if [[ -f "/home/ubuntu/.config/projeto-bd/parte2.env" && -x "/opt/node-v22.23.5/bin/node" ]]; then
    (
      set -a
      # shellcheck disable=SC1091
      source /home/ubuntu/.config/projeto-bd/parte2.env
      set +a
      /opt/node-v22.23.5/bin/node -e "$js_code"
    )
  else
    ssh -i "$SSH_KEY" -o BatchMode=yes "ubuntu@${EC2_HOST}" "
      set -a
      source /home/ubuntu/.config/projeto-bd/parte2.env
      set +a
      /opt/node-v22.23.5/bin/node -
    " <<< "$js_code"
  fi
}

mongo_find() {
  local coll="$1"
  local filter_json="$2"
  mongo_eval "
const { MongoClient } = require('/home/ubuntu/projeto-bd/parte2/node_modules/mongodb');
(async () => {
  const c = new MongoClient(process.env.MONGODB_URI);
  await c.connect();
  const db = c.db(process.env.MONGODB_DATABASE);
  const docs = await db.collection('${coll}').find(${filter_json}, { projection: { _id: 0, senha: 0 } }).toArray();
  console.log('Coleção ${coll} ->', docs.length, 'documento(s):');
  console.log(JSON.stringify(docs, null, 2));
  await c.close();
})();
"
}

TEST_CPF="88811122233"
TEST_MAT="E999901"
CURSO_ID=""
VINCULO_ID=""

cleanup() {
  if [[ -n "${VINCULO_ID:-}" ]]; then
    curl -sS -X DELETE "${API_URL}/vinculos/${VINCULO_ID}" >/dev/null 2>&1 || true
  fi
  if [[ -n "${CURSO_ID:-}" ]]; then
    curl -sS -X DELETE "${API_URL}/cursos/${CURSO_ID}" >/dev/null 2>&1 || true
  fi
  curl -sS -X DELETE "${API_URL}/estudantes/${TEST_MAT}" >/dev/null 2>&1 || true
  curl -sS -X DELETE "${API_URL}/usuarios/${TEST_CPF}" >/dev/null 2>&1 || true
}
trap cleanup EXIT

clear 2>/dev/null || true
section "PARTE 2 — MODELAGEM E CRUD NoSQL (MongoDB Atlas + Fastify na EC2)"
echo "API: ${API_URL}"
mongo_eval "
const { MongoClient } = require('/home/ubuntu/projeto-bd/parte2/node_modules/mongodb');
(async () => {
  const c = new MongoClient(process.env.MONGODB_URI);
  await c.connect();
  const db = c.db(process.env.MONGODB_DATABASE);
  const cols = (await db.listCollections().toArray()).filter(x => x.name !== 'universityState').sort((a,b) => a.name.localeCompare(b.name));
  console.log('Coleções mapeadas do esquema universidade:', cols.length);
  for (const col of cols) {
    const n = await db.collection(col.name).countDocuments();
    const v = Boolean(col.options?.validator?.['\$jsonSchema']);
    const idx = (await db.collection(col.name).indexes()).length;
    console.log('  ' + col.name.padEnd(14) + ' docs=' + String(n).padStart(3) + '  \$jsonSchema=' + v + '  indexes=' + idx);
  }
  await c.close();
})();
"
pause

section "1. USUARIO — CREATE (POST), READ (GET) e UPDATE (PATCH)"
api_call POST "/usuarios" "{\"cpf\":\"${TEST_CPF}\",\"nome\":\"Joao Demo Atlas\",\"dataNascimento\":\"2002-05-10\",\"email\":[\"joao.demo@ufs.br\"],\"telefone\":[\"79988880001\"],\"login\":\"joao_demo_p2\",\"senha\":\"senha_secreta\"}"
mongo_find "usuario" "{\"cpf\":\"${TEST_CPF}\"}"
pause
api_call GET "/usuarios/${TEST_CPF}"
api_call PATCH "/usuarios/${TEST_CPF}" "{\"nome\":\"Joao Demo Atualizado\"}"
mongo_find "usuario" "{\"cpf\":\"${TEST_CPF}\"}"
pause

section "2. RESTRICOES — Chave (409), NOT NULL (400), Dominio (400) e FK (409)"
api_call POST "/usuarios" "{\"cpf\":\"${TEST_CPF}\",\"nome\":\"Duplicado\"}"
api_call POST "/usuarios" "{\"cpf\":\"88811122234\"}"
api_call POST "/cursos" "{\"nome\":\"Curso Teste\",\"turno\":\"Madrugada\"}"
api_call POST "/estudantes" "{\"matEstudante\":\"${TEST_MAT}\",\"cpf\":\"11100022233\"}"
pause

section "3. ESTUDANTE — CREATE (POST) e UPDATE (PATCH)"
api_call POST "/estudantes" "{\"matEstudante\":\"${TEST_MAT}\",\"cpf\":\"${TEST_CPF}\",\"mc\":8,\"anoIngresso\":2024}"
mongo_find "estudante" "{\"matEstudante\":\"${TEST_MAT}\"}"
pause
api_call PATCH "/estudantes/${TEST_MAT}" "{\"mc\":9}"
mongo_find "estudante" "{\"matEstudante\":\"${TEST_MAT}\"}"
pause

section "4. CURSO — CREATE (POST) e UPDATE (PATCH)"
api_call POST "/cursos" "{\"nome\":\"Engenharia de Dados Demo\",\"grau\":\"Bacharelado\",\"turno\":\"Noturno\",\"campus\":\"São Cristóvão\",\"nivel\":\"Graduação\"}"
CURSO_ID=$(echo "$LAST_BODY" | python3 -c "import sys, json; print(json.load(sys.stdin)['idCurso'])")
mongo_find "curso" "{\"idCurso\":${CURSO_ID}}"
pause
api_call PATCH "/cursos/${CURSO_ID}" "{\"turno\":\"Vespertino\"}"
mongo_find "curso" "{\"idCurso\":${CURSO_ID}}"
pause

section "5. VINCULO — CREATE (POST) e UPDATE (PATCH)"
api_call POST "/vinculos" "{\"matEstudante\":\"${TEST_MAT}\",\"curso\":${CURSO_ID},\"dataEntrada\":\"2024-03-01\",\"status\":\"Ativo\"}"
VINCULO_ID=$(echo "$LAST_BODY" | python3 -c "import sys, json; print(json.load(sys.stdin)['idVinculo'])")
mongo_find "vinculo" "{\"idVinculo\":${VINCULO_ID}}"
pause
api_call PATCH "/vinculos/${VINCULO_ID}" "{\"status\":\"Formando\"}"
mongo_find "vinculo" "{\"idVinculo\":${VINCULO_ID}}"
pause

section "6. INTEGRIDADE REFERENCIAL — DELETE /cursos/:id dispara ON DELETE SET NULL em vinculo"
api_call DELETE "/cursos/${CURSO_ID}"
CURSO_ID=""
mongo_find "vinculo" "{\"idVinculo\":${VINCULO_ID}}"
pause

section "7. DELETE — Removendo vinculo, estudante e usuario"
api_call DELETE "/vinculos/${VINCULO_ID}"
VINCULO_ID=""
api_call DELETE "/estudantes/${TEST_MAT}"
api_call DELETE "/usuarios/${TEST_CPF}"
mongo_find "usuario" "{\"cpf\":\"${TEST_CPF}\"}"
mongo_find "estudante" "{\"matEstudante\":\"${TEST_MAT}\"}"

section "FIM DA DEMONSTRACAO — PARTE 2 CONCLUIDA COM SUCESSO!"
