#!/usr/bin/env bash
#
# Apaga tudo o que o implantar.sh criou, para nao gastar o credito do
# Learner Lab depois da apresentacao. APAGA OS DADOS DO BANCO.
#
# Uso:  bash aws/destruir.sh

set -euo pipefail
source "$(dirname "$0")/comum.sh"

conferir_credenciais
vpc_padrao

cat <<EOF

    Isto vai apagar:
      - o ambiente $AMBIENTE e a aplicacao $APP do Elastic Beanstalk
        (load balancer, instancias e auto scaling)
      - a instancia $EC2_BANCO e o disco dela, COM TODOS OS DADOS
      - os Security Groups $SG_APP e $SG_BANCO

EOF
read -rp "    Digite APAGAR para confirmar: " RESPOSTA
[ "$RESPOSTA" = "APAGAR" ] || { echo "Cancelado."; exit 0; }

etapa "Elastic Beanstalk"
if [ "$(awsc elasticbeanstalk describe-environments --application-name "$APP" --environment-names "$AMBIENTE" \
        --no-include-deleted --query 'length(Environments)' --output text 2>/dev/null || echo 0)" != "0" ]; then
    awsc elasticbeanstalk terminate-environment --environment-name "$AMBIENTE" >/dev/null
    info "Encerrando o ambiente (alguns minutos)..."
    awsc elasticbeanstalk wait environment-terminated --application-name "$APP" --environment-names "$AMBIENTE"
    info "Ambiente encerrado"
fi
if [ "$(awsc elasticbeanstalk describe-applications --application-names "$APP" --query 'length(Applications)' --output text)" != "0" ]; then
    awsc elasticbeanstalk delete-application --application-name "$APP" --terminate-env-by-force
    info "Aplicacao apagada"
fi

etapa "EC2 do banco"
ID_BANCO="$(id_ec2_banco)"
if [ -n "$ID_BANCO" ]; then
    awsc ec2 terminate-instances --instance-ids "$ID_BANCO" >/dev/null
    info "Encerrando $ID_BANCO..."
    awsc ec2 wait instance-terminated --instance-ids "$ID_BANCO"
    info "Instancia encerrada"
fi

etapa "Security Groups"
# O do banco primeiro: ele referencia o da aplicacao
for nome in "$SG_BANCO" "$SG_APP"; do
    id="$(id_sg "$nome")"
    if [ "$id" != "None" ]; then
        awsc ec2 delete-security-group --group-id "$id" && info "Apagado $nome ($id)"
    fi
done

printf '\n\033[1;32mTudo apagado.\033[0m\n'
