#!/bin/bash
#
# Instala e configura o PostgreSQL 16 no EC2 dedicado ao banco de dados
# (Amazon Linux 2023). Pode ser rodado mais de uma vez sem estragar nada.
#
# Duas formas de usar:
#
#  1) No "User data" ao criar a instancia (roda sozinho no primeiro boot):
#     cole este arquivo inteiro e troque a senha na linha DB_PASSWORD abaixo.
#
#  2) Pelo SSH / EC2 Instance Connect, depois de criada:
#        sudo DB_PASSWORD='senha-forte' bash instalar-postgres.sh
#
# Quem cria as tabelas NAO e este script: e o Flyway, quando a aplicacao
# sobe pela primeira vez no Elastic Beanstalk. Aqui so nasce o banco vazio
# e o usuario que a aplicacao usa.

set -euo pipefail

DB_NAME="${DB_NAME:-estoque}"
DB_USER="${DB_USER:-estoque}"
DB_PASSWORD="${DB_PASSWORD:-TROQUE-ESTA-SENHA}"
# Faixa da VPC padrao da AWS. O pg_hba.conf so aceita conexoes vindas dela;
# o Security Group restringe ainda mais (so as instancias do Beanstalk).
REDE_PERMITIDA="${REDE_PERMITIDA:-172.31.0.0/16}"

if [ "$DB_PASSWORD" = "TROQUE-ESTA-SENHA" ]; then
    echo "ERRO: defina a senha do banco (DB_PASSWORD) antes de rodar." >&2
    exit 1
fi

PGDATA=/var/lib/pgsql/data

echo "==> Instalando o PostgreSQL 16"
dnf install -y postgresql16-server postgresql16

if [ ! -f "$PGDATA/PG_VERSION" ]; then
    echo "==> Criando o diretorio de dados"
    postgresql-setup --initdb
fi

echo "==> Configurando o acesso pela rede"
# Escuta em todas as interfaces da instancia (o acesso de fato e
# controlado pelo Security Group e pelo pg_hba.conf)
sed -i "s/^#\?listen_addresses\s*=.*/listen_addresses = '*'/" "$PGDATA/postgresql.conf"
sed -i "s/^#\?password_encryption\s*=.*/password_encryption = scram-sha-256/" "$PGDATA/postgresql.conf"

# Quem pode entrar e como:
#  - local (dentro da propria instancia): usuario do sistema = usuario do banco
#  - pela rede: so o usuario da aplicacao, so no banco dela, so da VPC, com senha
cat > "$PGDATA/pg_hba.conf" <<EOF
# TIPO  BANCO       USUARIO     ENDERECO            METODO
local   all         all                             peer
host    all         all         127.0.0.1/32        scram-sha-256
host    $DB_NAME    $DB_USER    $REDE_PERMITIDA     scram-sha-256
EOF
chown postgres:postgres "$PGDATA/pg_hba.conf"
chmod 600 "$PGDATA/pg_hba.conf"

echo "==> Iniciando o servico (e ligando no boot)"
systemctl enable postgresql
systemctl restart postgresql

echo "==> Criando o usuario e o banco da aplicacao"
# As variaveis entram pelo -v do psql e o format() com %I/%L coloca as aspas
# certas, entao a senha nao quebra o SQL mesmo com caracteres especiais.
cd /tmp
sudo -u postgres psql -v ON_ERROR_STOP=1 \
    -v usuario="$DB_USER" -v senha="$DB_PASSWORD" -v banco="$DB_NAME" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN', :'usuario')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'usuario') \gexec
SELECT format('ALTER ROLE %I PASSWORD %L', :'usuario', :'senha') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'banco', :'usuario')
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'banco') \gexec
SQL

echo "==> Pronto. PostgreSQL ouvindo na porta 5432:"
ss -ltnp | grep 5432 || true
echo "    IP privado desta instancia (vai no DB_HOST do Beanstalk):"
hostname -I | awk '{print "    " $1}'
