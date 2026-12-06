#!/usr/bin/env bash
#
# Roteiro de testes da API publicada no Elastic Beanstalk, com curl.
# Faz o mesmo caminho da demonstracao no Postman e para no primeiro erro.
#
# Uso:
#   BASE_URL=http://estoque-pastilhas.us-east-1.elasticbeanstalk.com \
#   ADMIN_SENHA='...' OPERADOR_SENHA='...' \
#   bash aws/testes/testar-api.sh
#
# Precisa de: curl e python (para ler o JSON das respostas).

set -euo pipefail

BASE_URL="${BASE_URL:?defina BASE_URL com o endereco do ambiente do Beanstalk}"
BASE_URL="${BASE_URL%/}"
ADMIN="${ADMIN:-admin@dda.com.br}"
ADMIN_SENHA="${ADMIN_SENHA:?defina ADMIN_SENHA}"
OPERADOR="${OPERADOR:-operador@dda.com.br}"
OPERADOR_SENHA="${OPERADOR_SENHA:?defina OPERADOR_SENHA}"
# No Windows, "python3" pode ser so um atalho para a Microsoft Store: testa antes
PYTHON=""
for candidato in python3 python; do
    if command -v "$candidato" >/dev/null 2>&1 && "$candidato" -c "" >/dev/null 2>&1; then
        PYTHON="$candidato"; break
    fi
done
[ -n "$PYTHON" ] || { echo "ERRO: Python nao encontrado" >&2; exit 1; }

# Codigo unico a cada execucao, para o POST nao esbarrar no codigo repetido (409)
CODIGO="AWS-$(date +%Y%m%d%H%M%S)"
RESPOSTA="$(mktemp)"
trap 'rm -f "$RESPOSTA"' EXIT

passo() { printf '\n\033[1m== %s\033[0m\n' "$1"; }

# requisicao STATUS_ESPERADO METODO CAMINHO [curl args...]
requisicao() {
    local esperado="$1" metodo="$2" caminho="$3"; shift 3
    local status
    status="$(curl -sS -o "$RESPOSTA" -w '%{http_code}' -X "$metodo" "$BASE_URL$caminho" "$@")"
    echo "$metodo $caminho -> HTTP $status"
    "$PYTHON" -m json.tool "$RESPOSTA" 2>/dev/null | head -30 || head -c 600 "$RESPOSTA"
    if [ "$status" != "$esperado" ]; then
        echo "FALHOU: esperava HTTP $esperado" >&2
        exit 1
    fi
}

campo() { "$PYTHON" -c "import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])" "$RESPOSTA" "$1"; }

JSON=(-H 'Content-Type: application/json' -H 'Accept: application/json')

passo "1. Health check: a aplicacao esta no ar (pagina publica)"
status="$(curl -sS -o /dev/null -w '%{http_code}' "$BASE_URL/login")"
echo "GET /login -> HTTP $status"; [ "$status" = 200 ] || exit 1

passo "2. GET sem autenticacao: deve ser barrado com 401 em JSON"
requisicao 401 GET /api/v1/pastilhas "${JSON[@]}"

passo "3. GET: lista as pastilhas (OPERADOR)"
requisicao 200 GET '/api/v1/pastilhas?size=3' "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA"

passo "4. POST: cadastra a pastilha $CODIGO (ADMIN)"
requisicao 201 POST /api/v1/pastilhas "${JSON[@]}" -u "$ADMIN:$ADMIN_SENHA" -d @- <<EOF
{
  "codigo": "$CODIGO",
  "descricao": "Pastilha cadastrada pela API no Elastic Beanstalk",
  "categoria": "Torneamento",
  "unidadeMedida": "UN",
  "nivelMinimo": 10,
  "custoUnitario": 39.90,
  "leadTimeDias": 7,
  "estoqueSeguranca": 5
}
EOF
ID="$(campo id)"
echo "-> id gerado pelo banco: $ID"

passo "5. GET: busca a pastilha recem-criada pelo id"
requisicao 200 GET "/api/v1/pastilhas/$ID" "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA"

passo "6. POST: entrada de 30 unidades (OPERADOR)"
requisicao 201 POST /api/v1/movimentacoes "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA" \
    -d "{\"tipo\":\"ENTRADA\",\"pastilhaId\":$ID,\"quantidade\":30,\"documento\":\"NF 1001\",\"origemDestino\":\"Fornecedor\"}"

passo "7. POST: saida de 12 unidades (OPERADOR)"
requisicao 201 POST /api/v1/movimentacoes "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA" \
    -d "{\"tipo\":\"SAIDA\",\"pastilhaId\":$ID,\"quantidade\":12,\"origemDestino\":\"Torno CNC 2\"}"

passo "8. GET: saldo deve ser 18"
requisicao 200 GET "/api/v1/pastilhas/$ID" "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA"
SALDO="$(campo saldoAtual)"
"$PYTHON" -c "import sys; sys.exit(0 if float(sys.argv[1]) == 18 else 1)" "$SALDO" \
    || { echo "FALHOU: saldo $SALDO, esperado 18" >&2; exit 1; }

passo "9. GET: historico de movimentacoes da pastilha"
requisicao 200 GET "/api/v1/movimentacoes?pastilhaId=$ID" "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA"

passo "10. Regras: saida maior que o saldo (422)"
requisicao 422 POST /api/v1/movimentacoes "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA" \
    -d "{\"tipo\":\"SAIDA\",\"pastilhaId\":$ID,\"quantidade\":999}"

passo "11. Regras: dados invalidos (400 com a mensagem de cada campo)"
requisicao 400 POST /api/v1/pastilhas "${JSON[@]}" -u "$ADMIN:$ADMIN_SENHA" -d '{"codigo":""}'

passo "12. Regras: OPERADOR nao pode cadastrar pastilha (403)"
requisicao 403 POST /api/v1/pastilhas "${JSON[@]}" -u "$OPERADOR:$OPERADOR_SENHA" \
    -d "{\"codigo\":\"X-$CODIGO\",\"descricao\":\"x\",\"categoria\":\"x\",\"unidadeMedida\":\"UN\",\"nivelMinimo\":0,\"custoUnitario\":0,\"leadTimeDias\":0,\"estoqueSeguranca\":0}"

passo "13. Regras: codigo repetido (409)"
requisicao 409 POST /api/v1/pastilhas "${JSON[@]}" -u "$ADMIN:$ADMIN_SENHA" \
    -d "{\"codigo\":\"$CODIGO\",\"descricao\":\"x\",\"categoria\":\"x\",\"unidadeMedida\":\"UN\",\"nivelMinimo\":0,\"custoUnitario\":0,\"leadTimeDias\":0,\"estoqueSeguranca\":0}"

printf '\n\033[1;32mTodos os testes passaram.\033[0m Pastilha criada: %s (id %s)\n' "$CODIGO" "$ID"
echo "Para conferir no banco: SELECT * FROM pastilha WHERE codigo = '$CODIGO';"
