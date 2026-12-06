#!/usr/bin/env bash
#
# Mostra, direto no PostgreSQL do EC2 do banco, os dados gravados pela API.
# Entra por SSH com a chave do Learner Lab (AWS Details > Download PEM).
#
# Uso:
#   bash aws/banco-ec2/consultar.sh                       # roda consultas-evidencia.sql
#   bash aws/banco-ec2/consultar.sh "SELECT count(*) FROM pastilha;"
#
# A chave e procurada em ~/.ssh/labsuser.pem e ~/Downloads/labsuser.pem.
# Outro lugar: CHAVE_SSH=/caminho/labsuser.pem bash aws/banco-ec2/consultar.sh

set -euo pipefail
source "$(dirname "$0")/../comum.sh"

CHAVE_SSH="${CHAVE_SSH:-}"
if [ -z "$CHAVE_SSH" ]; then
    for c in "$HOME/.ssh/labsuser.pem" "$HOME/Downloads/labsuser.pem"; do
        [ -f "$c" ] && CHAVE_SSH="$c" && break
    done
fi
[ -n "$CHAVE_SSH" ] && [ -f "$CHAVE_SSH" ] || erro "chave labsuser.pem nao encontrada (defina CHAVE_SSH)"
chmod 600 "$CHAVE_SSH" 2>/dev/null || true

ID_BANCO="$(id_ec2_banco)"
[ -n "$ID_BANCO" ] || erro "EC2 do banco ($EC2_BANCO) nao encontrado"
IP="$(awsc ec2 describe-instances --instance-ids "$ID_BANCO" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)"
[ "$IP" != "None" ] || erro "a instancia do banco esta sem IP publico (esta ligada?)"

SSH=(ssh -i "$CHAVE_SSH" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=15 "ec2-user@$IP")

if [ $# -gt 0 ]; then
    "${SSH[@]}" "cd /tmp && sudo -u postgres psql -d estoque" <<< "$1"
else
    "${SSH[@]}" "cd /tmp && sudo -u postgres psql -d estoque" < "$(dirname "$0")/consultas-evidencia.sql"
fi
