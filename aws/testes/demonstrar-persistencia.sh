#!/usr/bin/env bash
#
# Demonstra que os dados nao dependem das maquinas que estao rodando:
#
#   A) reinicia o EC2 do banco: os dados ficam no disco EBS e voltam com ele
#   B) encerra a instancia da aplicacao: o Auto Scaling do Beanstalk sobe
#      outra no lugar, e ela le os mesmos dados do EC2 do banco
#
# Antes e depois de cada parte, a mesma pastilha e consultada pela API.
# Cada evento sai com horario, para servir de evidencia no relatorio.
#
# Uso (leva uns 10 minutos):
#   ADMIN_SENHA=... bash aws/testes/demonstrar-persistencia.sh
#
# Durante as duas partes a API fica fora do ar por alguns instantes, porque
# ha um banco so e, com o minimo de 1 instancia, uma aplicacao so. O log
# mostra quanto tempo; com o minimo de 2 instancias a parte B nao pararia.

set -euo pipefail
source "$(dirname "$0")/../comum.sh"

ADMIN="${ADMIN:-admin@dda.com.br}"
ADMIN_SENHA="${ADMIN_SENHA:?defina ADMIN_SENHA}"

conferir_credenciais >/dev/null
URL="http://$(url_ambiente)"
JSON=(-H 'Content-Type: application/json' -H 'Accept: application/json' -u "$ADMIN:$ADMIN_SENHA")

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }

# Resumo da pastilha: "codigo saldo" (ou o codigo HTTP se falhar)
consultar() {
    local corpo status
    corpo="$(curl -s --max-time 8 -w '\n%{http_code}' "$URL/api/v1/pastilhas/$ID" "${JSON[@]}" || true)"
    status="$(echo "$corpo" | tail -1)"
    if [ "$status" = "200" ]; then
        echo "$corpo" | sed '$d' | "$PYTHON" -c "import json,sys; p=json.load(sys.stdin); print(f\"codigo={p['codigo']} saldo={p['saldoAtual']} atualizado={p['atualizadoEm']}\")"
    else
        echo "HTTP $status"
    fi
}

# Consulta a API a cada 5 s ate ela responder 200 de novo; registra cada mudanca
acompanhar_ate_voltar() {
    local inicio anterior="" atual saiu_do_ar=0
    inicio="$(date +%s)"
    for _ in $(seq 1 120); do
        atual="$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "$URL/api/v1/pastilhas/$ID" "${JSON[@]}" || true)"; atual="${atual:0:3}"
        if [ "$atual" != "$anterior" ]; then
            log "    API respondeu HTTP $atual ($(( $(date +%s) - inicio )) s)"
            anterior="$atual"
        fi
        [ "$atual" != "200" ] && saiu_do_ar=1
        if [ "$atual" = "200" ] && [ "$saiu_do_ar" = "1" ]; then
            log "    API de volta depois de $(( $(date +%s) - inicio )) s"
            return 0
        fi
        # Se nunca saiu do ar em 90 s, a parte terminou sem interrupcao
        if [ "$saiu_do_ar" = "0" ] && [ $(( $(date +%s) - inicio )) -ge "${1:-90}" ]; then
            log "    API respondeu 200 o tempo todo"
            return 0
        fi
        sleep 5
    done
    erro "a API nao voltou em 10 minutos"
}

conferir_igual() {   # rotulo
    local agora
    agora="$(consultar)"
    log "$1: $agora"
    if [ "$agora" = "$ANTES" ]; then
        log "    OK: mesmos dados de antes"
    else
        erro "os dados mudaram (antes: $ANTES)"
    fi
}

echo "Demonstracao de persistencia - $(date '+%d/%m/%Y') - $URL"
echo

# ---------------------------------------------------------------------------
log "Preparacao: cadastrando uma pastilha pela API"
CODIGO="PERSIST-$(date +%H%M%S)"
ID="$(curl -s "$URL/api/v1/pastilhas" "${JSON[@]}" -d "{\"codigo\":\"$CODIGO\",\"descricao\":\"Teste de persistencia\",\"categoria\":\"Torneamento\",\"unidadeMedida\":\"UN\",\"nivelMinimo\":5,\"custoUnitario\":10,\"leadTimeDias\":5,\"estoqueSeguranca\":2}" \
    | "$PYTHON" -c "import json,sys; print(json.load(sys.stdin)['id'])")"
curl -s -o /dev/null "$URL/api/v1/movimentacoes" "${JSON[@]}" -d "{\"tipo\":\"ENTRADA\",\"pastilhaId\":$ID,\"quantidade\":50}"
ANTES="$(consultar)"
log "Pastilha id $ID: $ANTES"

# ---------------------------------------------------------------------------
echo
log "PARTE A: reiniciando o EC2 do banco de dados"
ID_BANCO="$(id_ec2_banco)"
awsc ec2 reboot-instances --instance-ids "$ID_BANCO"
log "    reboot-instances enviado para $ID_BANCO"
acompanhar_ate_voltar 90
conferir_igual "Depois do reinicio do banco"

# ---------------------------------------------------------------------------
echo
log "PARTE B: encerrando a instancia da aplicacao (o Auto Scaling cria outra)"
INSTANCIA_ANTIGA="$(awsc elasticbeanstalk describe-environment-resources --environment-name "$AMBIENTE" \
    --query 'EnvironmentResources.Instances[0].Id' --output text)"
log "    instancia atual: $INSTANCIA_ANTIGA"
awsc autoscaling terminate-instance-in-auto-scaling-group --instance-id "$INSTANCIA_ANTIGA" \
    --no-should-decrement-desired-capacity >/dev/null
log "    instancia $INSTANCIA_ANTIGA encerrada"
acompanhar_ate_voltar 900

INSTANCIA_NOVA="$(awsc elasticbeanstalk describe-environment-resources --environment-name "$AMBIENTE" \
    --query 'EnvironmentResources.Instances[0].Id' --output text)"
log "    instancia nova: $INSTANCIA_NOVA"
[ "$INSTANCIA_NOVA" != "$INSTANCIA_ANTIGA" ] || erro "a instancia nao foi trocada"
conferir_igual "Depois da troca da instancia da aplicacao"

echo
log "Resultado: a pastilha $CODIGO (id $ID) sobreviveu ao reinicio do banco e a troca da aplicacao."
