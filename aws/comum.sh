# Funcoes e nomes usados pelos scripts da pasta aws/. Nao e para rodar sozinho:
# os outros scripts carregam este arquivo com "source".

export AWS_DEFAULT_REGION="${AWS_REGION:-us-east-1}"
export AWS_PAGER=""

# Nomes dos recursos criados na AWS
APP="estoque-pastilhas"
AMBIENTE="estoque-pastilhas-env"
SG_APP="estoque-app-sg"
SG_BANCO="estoque-banco-sg"
EC2_BANCO="estoque-banco"
TIPO_BANCO="t3.micro"
TIPO_APP="t3.small"
CHAVE_EC2="vockey"                 # par de chaves que ja existe no Learner Lab
PERFIL_EC2="LabInstanceProfile"    # perfil das instancias no Learner Lab
PAPEL_SERVICO="LabRole"            # papel de servico do Beanstalk no Learner Lab
FAIXA_INSTANCE_CONNECT="18.206.107.24/29"   # EC2 Instance Connect na us-east-1

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$RAIZ/aws/dist"
PACOTE="$DIST/estoque-pastilhas-eb.zip"

# AWS CLI: no PATH ou no lugar padrao da instalacao no Windows
if command -v aws >/dev/null 2>&1; then
    AWS_CLI="aws"
elif [ -x "/c/Program Files/Amazon/AWSCLIV2/aws.exe" ]; then
    AWS_CLI="/c/Program Files/Amazon/AWSCLIV2/aws.exe"
else
    echo "ERRO: AWS CLI nao encontrada. Instale: https://aws.amazon.com/cli/" >&2
    exit 1
fi

# Chama a AWS CLI. O "tr" tira o \r que a versao Windows poe no fim das linhas.
# MSYS_NO_PATHCONV: no Git Bash, nao converter argumentos como "/dev/xvda" em
# caminhos do Windows (os caminhos de arquivo sao convertidos por caminho()).
# Vale so para a AWS CLI: o curl, por exemplo, precisa da conversao do /dev/null.
aws_cli() { MSYS_NO_PATHCONV=1 "$AWS_CLI" "$@"; }
awsc() { aws_cli "$@" | tr -d '\r'; }

# Caminho no formato que a aws.exe entende (C:/...). No Linux fica igual.
caminho() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }

# No Windows, "python3" pode ser so um atalho para a Microsoft Store: testa antes
PYTHON=""
for candidato in python3 python; do
    if command -v "$candidato" >/dev/null 2>&1 && "$candidato" -c "" >/dev/null 2>&1; then
        PYTHON="$candidato"; break
    fi
done

etapa() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
info()  { printf '    %s\n' "$*"; }
erro()  { printf '\033[1;31mERRO: %s\033[0m\n' "$*" >&2; exit 1; }

conferir_credenciais() {
    local conta
    conta="$(awsc sts get-caller-identity --query Account --output text 2>/dev/null)" || erro \
"sem credenciais validas da AWS. No Learner Lab: Start Lab > AWS Details > AWS CLI: Show.
       Copie o bloco [default] inteiro para o arquivo ~/.aws/credentials (C:\\Users\\SEU-USUARIO\\.aws\\credentials).
       As credenciais vencem quando a sessao do lab termina: copie de novo a cada sessao."
    CONTA="$conta"
    info "Conta $CONTA, regiao $AWS_DEFAULT_REGION"
}

# Id do Security Group pelo nome, na VPC padrao ("None" se nao existir)
id_sg() {
    awsc ec2 describe-security-groups \
        --filters "Name=group-name,Values=$1" "Name=vpc-id,Values=$VPC" \
        --query 'SecurityGroups[0].GroupId' --output text
}

vpc_padrao() {
    VPC="$(awsc ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)"
    [ "$VPC" != "None" ] || erro "a conta nao tem VPC padrao"
}

# Id da instancia do banco que nao esteja terminada (vazio se nao existir)
id_ec2_banco() {
    awsc ec2 describe-instances \
        --filters "Name=tag:Name,Values=$EC2_BANCO" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
        --query 'Reservations[].Instances[].InstanceId' --output text | awk '{print $1}'
}

url_ambiente() {
    awsc elasticbeanstalk describe-environments --application-name "$APP" --environment-names "$AMBIENTE" \
        --no-include-deleted --query 'Environments[0].CNAME' --output text
}
