#!/usr/bin/env bash
#
# Implanta a solucao inteira no AWS Academy Learner Lab pela AWS CLI:
#
#   1. Security Groups (aplicacao e banco)
#   2. EC2 dedicado com o PostgreSQL 16 (instalado pelo instalar-postgres.sh)
#   3. Pacote da aplicacao no S3 e versao no Elastic Beanstalk
#   4. Ambiente do Elastic Beanstalk com load balancer e auto scaling
#
# Pode ser rodado mais de uma vez: o que ja existe e reaproveitado. Rodar de
# novo depois de mudar o codigo publica uma versao nova no mesmo ambiente.
#
# Antes de rodar:
#   - Learner Lab iniciado e credenciais copiadas para ~/.aws/credentials
#     (AWS Details > AWS CLI: Show)
#   - Bash (Git Bash no Windows), AWS CLI v2, Python e Docker ou JDK 21
#
# Uso, na raiz do repositorio:
#   bash aws/implantar.sh
#
# A senha do banco e pedida no terminal (ou vem da variavel DB_PASSWORD).
# Ela vai para o User data do EC2 do banco e para as propriedades do ambiente
# do Beanstalk; nao e gravada em nenhum arquivo do repositorio.

set -euo pipefail
source "$(dirname "$0")/comum.sh"

TEMP_USER_DATA="$DIST/.user-data-banco.sh"
TEMP_OPCOES="$DIST/.opcoes-ambiente.json"
trap 'rm -f "$TEMP_USER_DATA" "$TEMP_OPCOES"' EXIT

[ -n "$PYTHON" ] || erro "Python nao encontrado"

etapa "Conferindo as credenciais da AWS"
conferir_credenciais

if [ -z "${DB_PASSWORD:-}" ]; then
    read -rsp "    Senha do banco (minimo 8 caracteres): " DB_PASSWORD; echo
    read -rsp "    Repita a senha: " CONFIRMA; echo
    [ "$DB_PASSWORD" = "$CONFIRMA" ] || erro "as senhas nao conferem"
fi
[ "${#DB_PASSWORD}" -ge 8 ] || erro "a senha do banco precisa ter pelo menos 8 caracteres"

# ---------------------------------------------------------------------------
etapa "Gerando o pacote da aplicacao"
if [ -f "$PACOTE" ] && [ "${REEMPACOTAR:-nao}" = "nao" ]; then
    info "Usando o pacote existente: $PACOTE"
    info "(para compilar de novo: REEMPACOTAR=sim bash aws/implantar.sh)"
else
    bash "$RAIZ/aws/beanstalk/empacotar.sh"
fi

# ---------------------------------------------------------------------------
etapa "Rede: VPC padrao e subnets"
vpc_padrao
CIDR="$(awsc ec2 describe-vpcs --vpc-ids "$VPC" --query 'Vpcs[0].CidrBlock' --output text)"
info "VPC $VPC ($CIDR)"

# So as zonas que oferecem o tipo de instancia da aplicacao (a us-east-1e,
# por exemplo, nao tem t3)
ZONAS="$(awsc ec2 describe-instance-type-offerings --location-type availability-zone \
    --filters "Name=instance-type,Values=$TIPO_APP" --query 'InstanceTypeOfferings[].Location' --output text)"
SUBNETS=()
while read -r subnet zona; do
    [ -n "$subnet" ] || continue
    # shellcheck disable=SC2086  (ZONAS e uma lista separada por espacos/tabs)
    if printf '%s\n' $ZONAS | grep -qx "$zona"; then SUBNETS+=("$subnet"); fi
done < <(awsc ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC" "Name=default-for-az,Values=true" \
            --query 'sort_by(Subnets,&AvailabilityZone)[].[SubnetId,AvailabilityZone]' --output text)
[ "${#SUBNETS[@]}" -ge 2 ] || erro "preciso de pelo menos 2 subnets em zonas com $TIPO_APP"
# Tres zonas bastam para o load balancer e o auto scaling
SUBNETS=("${SUBNETS[@]:0:3}")
LISTA_SUBNETS="$(IFS=,; echo "${SUBNETS[*]}")"
info "Subnets: $LISTA_SUBNETS"

# ---------------------------------------------------------------------------
etapa "Security Groups"

garantir_sg() {   # nome descricao
    local id
    id="$(id_sg "$1")"
    if [ "$id" = "None" ]; then
        id="$(awsc ec2 create-security-group --group-name "$1" --description "$2" --vpc-id "$VPC" \
            --tag-specifications "ResourceType=security-group,Tags=[{Key=Name,Value=$1},{Key=Projeto,Value=$APP}]" \
            --query GroupId --output text)"
        info "Criado $1 ($id)" >&2
    else
        info "Ja existe $1 ($id)" >&2
    fi
    echo "$id"
}

# Libera uma regra de entrada; se ja existir, segue em frente
liberar() {   # sg-id descricao args...
    local sg="$1" desc="$2"; shift 2
    local saida
    if saida="$("$AWS_CLI" ec2 authorize-security-group-ingress --group-id "$sg" "$@" 2>&1)"; then
        info "Regra criada: $desc"
    elif echo "$saida" | grep -q "InvalidPermission.Duplicate"; then
        info "Regra ja existe: $desc"
    else
        erro "$saida"
    fi
}

SG_APP_ID="$(garantir_sg "$SG_APP" "Instancias da aplicacao no Elastic Beanstalk")"
SG_BANCO_ID="$(garantir_sg "$SG_BANCO" "PostgreSQL acessivel so pela aplicacao")"

MEU_IP="$(curl -s --max-time 10 https://checkip.amazonaws.com | tr -d '\r\n' || true)"
liberar "$SG_BANCO_ID" "5432 a partir de $SG_APP" --protocol tcp --port 5432 --source-group "$SG_APP_ID"
if [ -n "$MEU_IP" ]; then
    liberar "$SG_BANCO_ID" "22 a partir do seu IP ($MEU_IP)" --protocol tcp --port 22 --cidr "$MEU_IP/32"
fi
liberar "$SG_BANCO_ID" "22 a partir do EC2 Instance Connect" --protocol tcp --port 22 --cidr "$FAIXA_INSTANCE_CONNECT"

# ---------------------------------------------------------------------------
etapa "EC2 dedicado do banco de dados"

ARGS_CHAVE=()
if awsc ec2 describe-key-pairs --key-names "$CHAVE_EC2" >/dev/null 2>&1; then
    ARGS_CHAVE=(--key-name "$CHAVE_EC2")
else
    info "Par de chaves $CHAVE_EC2 nao encontrado: a instancia fica sem chave SSH"
fi

ID_BANCO="$(id_ec2_banco)"
if [ -n "$ID_BANCO" ]; then
    ESTADO="$(awsc ec2 describe-instances --instance-ids "$ID_BANCO" --query 'Reservations[0].Instances[0].State.Name' --output text)"
    info "Ja existe $EC2_BANCO ($ID_BANCO), estado: $ESTADO"
    info "(o script de instalacao so roda na criacao; a senha do banco nao e alterada aqui)"
    if [ "$ESTADO" = "stopped" ]; then
        awsc ec2 start-instances --instance-ids "$ID_BANCO" >/dev/null
        info "Ligando a instancia"
    fi
else
    AMI="$(awsc ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
        --query Parameter.Value --output text 2>/dev/null || true)"
    if [ -z "$AMI" ] || [ "$AMI" = "None" ]; then
        AMI="$(awsc ec2 describe-images --owners amazon \
            --filters 'Name=name,Values=al2023-ami-2023*-kernel-*-x86_64' 'Name=state,Values=available' \
            --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)"
    fi
    info "AMI Amazon Linux 2023: $AMI"

    # User data = script de instalacao com a senha definida no topo.
    # O arquivo temporario fica em aws/dist (fora do git) e e apagado no fim.
    # printf %q escapa a senha para o bash, com qualquer caractere especial.
    mkdir -p "$DIST"
    {
        echo '#!/bin/bash'
        printf 'export DB_PASSWORD=%q\n' "$DB_PASSWORD"
        printf 'export REDE_PERMITIDA=%q\n' "$CIDR"
        tail -n +2 "$RAIZ/aws/banco-ec2/instalar-postgres.sh"
    } > "$TEMP_USER_DATA"

    ID_BANCO="$(awsc ec2 run-instances \
        --image-id "$AMI" --instance-type "$TIPO_BANCO" "${ARGS_CHAVE[@]}" \
        --iam-instance-profile "Name=$PERFIL_EC2" \
        --network-interfaces "DeviceIndex=0,SubnetId=${SUBNETS[0]},Groups=$SG_BANCO_ID,AssociatePublicIpAddress=true" \
        --block-device-mappings 'DeviceName=/dev/xvda,Ebs={VolumeSize=20,VolumeType=gp3,DeleteOnTermination=true}' \
        --metadata-options 'HttpTokens=required,HttpEndpoint=enabled' \
        --user-data "file://$(caminho "$TEMP_USER_DATA")" \
        --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=$EC2_BANCO},{Key=Projeto,Value=$APP}]" \
                             "ResourceType=volume,Tags=[{Key=Name,Value=$EC2_BANCO-disco},{Key=Projeto,Value=$APP}]" \
        --query 'Instances[0].InstanceId' --output text)"
    rm -f "$TEMP_USER_DATA"
    info "Criada $EC2_BANCO ($ID_BANCO)"
fi

info "Aguardando a instancia ficar running..."
awsc ec2 wait instance-running --instance-ids "$ID_BANCO"
DB_HOST="$(awsc ec2 describe-instances --instance-ids "$ID_BANCO" --query 'Reservations[0].Instances[0].PrivateIpAddress' --output text)"
IP_PUBLICO_BANCO="$(awsc ec2 describe-instances --instance-ids "$ID_BANCO" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)"
info "IP privado (DB_HOST): $DB_HOST   IP publico (so SSH): $IP_PUBLICO_BANCO"
info "Aguardando as checagens de status (o PostgreSQL e instalado nesse meio tempo, 2 a 4 minutos)..."
awsc ec2 wait instance-status-ok --instance-ids "$ID_BANCO"
info "Instancia do banco pronta"

# ---------------------------------------------------------------------------
etapa "Versao da aplicacao no Elastic Beanstalk"

if [ "$(awsc elasticbeanstalk describe-applications --application-names "$APP" --query 'length(Applications)' --output text)" = "0" ]; then
    awsc elasticbeanstalk create-application --application-name "$APP" \
        --description "Controle de estoque de pastilhas industriais (API REST)" >/dev/null
    info "Aplicacao $APP criada"
else
    info "Aplicacao $APP ja existe"
fi

BUCKET="$(awsc elasticbeanstalk create-storage-location --query S3Bucket --output text)"
VERSAO="v$(date +%Y%m%d-%H%M%S)"
CHAVE_S3="$APP/$VERSAO.zip"
info "Enviando o pacote para s3://$BUCKET/$CHAVE_S3"
awsc s3 cp "$(caminho "$PACOTE")" "s3://$BUCKET/$CHAVE_S3" --only-show-errors

awsc elasticbeanstalk create-application-version --application-name "$APP" --version-label "$VERSAO" \
    --description "Publicado pelo aws/implantar.sh" \
    --source-bundle "S3Bucket=$BUCKET,S3Key=$CHAVE_S3" --process >/dev/null
for _ in $(seq 1 30); do
    STATUS_VERSAO="$(awsc elasticbeanstalk describe-application-versions --application-name "$APP" \
        --version-labels "$VERSAO" --query 'ApplicationVersions[0].Status' --output text)"
    [ "$STATUS_VERSAO" = "PROCESSED" ] && break
    [ "$STATUS_VERSAO" = "FAILED" ] && erro "o Beanstalk recusou o pacote (veja Application versions no console)"
    sleep 5
done
info "Versao $VERSAO pronta"

# ---------------------------------------------------------------------------
etapa "Ambiente do Elastic Beanstalk"

# Opcoes montadas pelo Python para a senha entrar no JSON com o escape certo.
# DisableIMDSv1 e RootVolumeType fazem o Beanstalk usar launch template, que e
# o que as contas novas da AWS aceitam (launch configuration foi descontinuado).
STATUS_AMBIENTE="$(awsc elasticbeanstalk describe-environments --application-name "$APP" \
    --environment-names "$AMBIENTE" --no-include-deleted --query 'Environments[0].Status' --output text)"
MODO="criar"; [ "$STATUS_AMBIENTE" = "None" ] || MODO="atualizar"

DB_HOST="$DB_HOST" DB_PASSWORD="$DB_PASSWORD" "$PYTHON" - "$(caminho "$TEMP_OPCOES")" "$MODO" \
    "$VPC" "$LISTA_SUBNETS" "$SG_APP_ID" "$TIPO_APP" "$PERFIL_EC2" "$PAPEL_SERVICO" "${ARGS_CHAVE[1]:-}" <<'PY'
import json, os, sys
destino, modo, vpc, subnets, sg, tipo, perfil, papel, chave = sys.argv[1:10]
def o(ns, nome, valor):
    return {"Namespace": ns, "OptionName": nome, "Value": valor}
opcoes = [
    o("aws:elasticbeanstalk:environment", "EnvironmentType", "LoadBalanced"),
    o("aws:elasticbeanstalk:environment", "LoadBalancerType", "application"),
    o("aws:elasticbeanstalk:environment", "ServiceRole", papel),
    o("aws:autoscaling:launchconfiguration", "IamInstanceProfile", perfil),
    o("aws:autoscaling:launchconfiguration", "SecurityGroups", sg),
    o("aws:autoscaling:launchconfiguration", "DisableIMDSv1", "true"),
    o("aws:autoscaling:launchconfiguration", "RootVolumeType", "gp3"),
    o("aws:ec2:instances", "InstanceTypes", tipo),
    o("aws:ec2:vpc", "VPCId", vpc),
    o("aws:ec2:vpc", "Subnets", subnets),
    o("aws:ec2:vpc", "ELBSubnets", subnets),
    o("aws:ec2:vpc", "AssociatePublicIpAddress", "true"),
    o("aws:ec2:vpc", "ELBScheme", "public"),
    o("aws:elasticbeanstalk:healthreporting:system", "SystemType", "enhanced"),
    o("aws:elasticbeanstalk:application:environment", "DB_HOST", os.environ["DB_HOST"]),
    o("aws:elasticbeanstalk:application:environment", "DB_PASSWORD", os.environ["DB_PASSWORD"]),
]
if chave:
    opcoes.append(o("aws:autoscaling:launchconfiguration", "EC2KeyName", chave))
if modo == "atualizar":
    # Rede, tipo de load balancer e papeis nao mudam depois de criados:
    # na atualizacao so vao as variaveis (o DB_HOST pode ter mudado)
    opcoes = [x for x in opcoes if x["Namespace"] == "aws:elasticbeanstalk:application:environment"]
with open(destino, "w", encoding="utf-8") as f:
    json.dump(opcoes, f)
PY

if [ "$MODO" = "criar" ]; then
    PILHA="$(awsc elasticbeanstalk list-available-solution-stacks \
        --query "SolutionStacks[?contains(@, 'Amazon Linux 2023') && ends_with(@, 'running Corretto 21')] | [0]" --output text)"
    [ "$PILHA" != "None" ] || erro "plataforma Corretto 21 / Amazon Linux 2023 nao encontrada"
    info "Plataforma: $PILHA"

    # Endereco *.elasticbeanstalk.com: tenta o nome do projeto e, se ja estiver
    # em uso por outra conta, acrescenta o final do numero da conta
    PREFIXO="$APP"
    if [ "$(awsc elasticbeanstalk check-dns-availability --cname-prefix "$PREFIXO" --query Available --output text)" != "True" ]; then
        PREFIXO="$APP-${CONTA: -6}"
    fi

    awsc elasticbeanstalk create-environment \
        --application-name "$APP" --environment-name "$AMBIENTE" --cname-prefix "$PREFIXO" \
        --solution-stack-name "$PILHA" --version-label "$VERSAO" \
        --option-settings "file://$(caminho "$TEMP_OPCOES")" \
        --tags "Key=Projeto,Value=$APP" >/dev/null
    info "Criando o ambiente $AMBIENTE (leva de 5 a 10 minutos)"
else
    [ "$STATUS_AMBIENTE" = "Ready" ] || erro "o ambiente esta em '$STATUS_AMBIENTE'; espere ficar Ready e rode de novo"
    awsc elasticbeanstalk update-environment \
        --application-name "$APP" --environment-name "$AMBIENTE" --version-label "$VERSAO" \
        --option-settings "file://$(caminho "$TEMP_OPCOES")" >/dev/null
    info "Publicando a versao $VERSAO no ambiente existente"
fi
rm -f "$TEMP_OPCOES"

# Acompanha ate terminar (ate 25 minutos)
ANTERIOR=""
for _ in $(seq 1 100); do
    read -r STATUS SAUDE < <(awsc elasticbeanstalk describe-environments --application-name "$APP" \
        --environment-names "$AMBIENTE" --no-include-deleted \
        --query 'Environments[0].[Status,HealthStatus]' --output text)
    AGORA="$STATUS / $SAUDE"
    [ "$AGORA" != "$ANTERIOR" ] && info "$(date +%H:%M:%S)  $AGORA"
    ANTERIOR="$AGORA"
    if [ "$STATUS" = "Ready" ] && [ "$SAUDE" != "Pending" ] && [ "$SAUDE" != "Info" ]; then break; fi
    sleep 15
done

echo
info "Ultimos eventos do ambiente:"
awsc elasticbeanstalk describe-events --application-name "$APP" --environment-name "$AMBIENTE" \
    --max-records 8 --query 'Events[].[EventDate,Severity,Message]' --output text | sed 's/^/      /'

URL="http://$(url_ambiente)"
etapa "Conferindo a aplicacao em $URL"
CODIGO_HTTP="000"
for _ in $(seq 1 20); do
    CODIGO_HTTP="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$URL/login" || true)"
    [ "$CODIGO_HTTP" = "200" ] && break
    sleep 15
done

if [ "$CODIGO_HTTP" = "200" ]; then
    printf '\n\033[1;32mPronto! A API esta no ar.\033[0m\n'
else
    printf '\n\033[1;33mO ambiente foi criado, mas /login ainda responde HTTP %s.\033[0m\n' "$CODIGO_HTTP"
    info "Veja os logs: bash aws/evidencias.sh (ou Logs > Request logs no console)"
fi
cat <<EOF

    URL da aplicacao:  $URL
    Swagger:           $URL/swagger-ui.html
    EC2 do banco:      $ID_BANCO  (privado $DB_HOST, publico $IP_PUBLICO_BANCO)

    Proximos passos:
      Testes da API:       BASE_URL=$URL ADMIN_SENHA=... OPERADOR_SENHA=... bash aws/testes/testar-api.sh
      Dados no banco:      bash aws/banco-ec2/consultar.sh
      Evidencias (texto):  bash aws/evidencias.sh
EOF
