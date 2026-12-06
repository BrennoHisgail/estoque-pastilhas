#!/bin/bash
#
# Backup do banco no EC2 dedicado. Como o banco e administrado por nos (e nao
# pelo RDS), o backup tambem e responsabilidade nossa.
#
# Gera um arquivo por execucao em /var/backups/estoque e apaga os de mais de
# 7 dias. Uso manual:
#     sudo bash backup.sh
#
# Para rodar todo dia as 3h (Amazon Linux 2023 nao vem com cron):
#     sudo dnf install -y cronie && sudo systemctl enable --now crond
#     echo '0 3 * * * root bash /home/ec2-user/backup.sh' | sudo tee /etc/cron.d/backup-estoque
#
# Para restaurar um backup:
#     sudo -u postgres pg_restore --clean --if-exists -d estoque /var/backups/estoque/ARQUIVO.dump

set -euo pipefail

DB_NAME="${DB_NAME:-estoque}"
DESTINO=/var/backups/estoque
ARQUIVO="$DESTINO/$DB_NAME-$(date +%Y%m%d-%H%M).dump"

mkdir -p "$DESTINO"
chown postgres:postgres "$DESTINO"
chmod 700 "$DESTINO"

cd /tmp
sudo -u postgres pg_dump -Fc -d "$DB_NAME" -f "$ARQUIVO"
find "$DESTINO" -name '*.dump' -mtime +7 -delete

echo "Backup gravado em $ARQUIVO ($(du -h "$ARQUIVO" | cut -f1))"
