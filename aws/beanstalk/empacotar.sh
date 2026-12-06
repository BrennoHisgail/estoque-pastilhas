#!/usr/bin/env bash
#
# Gera o pacote enviado ao Elastic Beanstalk: aws/dist/estoque-pastilhas-eb.zip
#
#   app.jar                       a aplicacao compilada
#   Procfile                      como o Beanstalk inicia a aplicacao
#   .ebextensions/*.config        configuracao do ambiente
#
# Uso (na raiz do repositorio, no Linux, macOS ou Git Bash do Windows):
#   bash aws/beanstalk/empacotar.sh
#
# Compila com o JDK 21 da maquina, se existir. Se nao existir, compila dentro
# de um container Docker com Maven e JDK 21, sem instalar nada.

set -euo pipefail

RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
BACKEND="$RAIZ/backend"
BEANSTALK="$RAIZ/aws/beanstalk"
DIST="$RAIZ/aws/dist"
JAR="$BACKEND/target/controle-estoque-0.1.0.jar"

echo "==> Compilando o back-end (sem rodar os testes)"
if command -v java >/dev/null 2>&1 && java -version 2>&1 | grep -q '"21'; then
    (cd "$BACKEND" && ./mvnw -q -B clean package -DskipTests)
else
    echo "    JDK 21 nao encontrado: usando Docker (maven:3.9-eclipse-temurin-21)"
    # No Git Bash, "pwd -W" devolve o caminho no formato C:/... que o Docker entende
    ORIGEM="$(cd "$BACKEND" && (pwd -W 2>/dev/null || pwd))"
    MSYS_NO_PATHCONV=1 docker run --rm \
        -v "$ORIGEM:/app" -v estoque-m2:/root/.m2 -w /app \
        maven:3.9-eclipse-temurin-21 mvn -q -B clean package -DskipTests
fi

test -f "$JAR" || { echo "ERRO: $JAR nao foi gerado"; exit 1; }

echo "==> Montando o pacote"
mkdir -p "$DIST"
PACOTE="$DIST/estoque-pastilhas-eb.zip"
rm -f "$PACOTE"

# O zip e montado pelo Python porque o Compress-Archive do Windows grava os
# caminhos com "\", e o Beanstalk (Linux) nao acharia a pasta .ebextensions.
# No Windows, "python3" pode ser so um atalho para a Microsoft Store: testa antes
PYTHON=""
for candidato in python3 python; do
    if command -v "$candidato" >/dev/null 2>&1 && "$candidato" -c "" >/dev/null 2>&1; then
        PYTHON="$candidato"; break
    fi
done
[ -n "$PYTHON" ] || { echo "ERRO: Python nao encontrado" >&2; exit 1; }
# Caminhos no formato C:/... para o Python do Windows (no Linux ficam iguais)
win() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }
"$PYTHON" - "$(win "$PACOTE")" "$(win "$JAR")" "$(win "$BEANSTALK")" <<'PY'
import os, sys, zipfile

pacote, jar, beanstalk = sys.argv[1:4]
with zipfile.ZipFile(pacote, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(jar, "app.jar")
    z.write(os.path.join(beanstalk, "Procfile"), "Procfile")
    pasta = os.path.join(beanstalk, ".ebextensions")
    for nome in sorted(os.listdir(pasta)):
        if nome.endswith(".config"):
            z.write(os.path.join(pasta, nome), ".ebextensions/" + nome)
    for info in z.infolist():
        print(f"    {info.filename}  ({info.file_size // 1024} KB)")
PY

echo "==> Pronto: $PACOTE"
echo "    Envie esse arquivo no console do Elastic Beanstalk (Carregar e implantar)."
