# Implantação na AWS: Elastic Beanstalk + PostgreSQL em EC2 dedicado

Computação em Nuvem, UniSENAI, 2026. Equipe 7: Brenno Meurer, Vinícius Barcellos,
Pedro Ptelzi, Pedro Luis e João Ferrari.

Este guia mostra como publicar o back-end do controle de estoque de pastilhas no
AWS Academy Learner Lab. A aplicação roda no **AWS Elastic Beanstalk** e o banco
PostgreSQL roda num **EC2 dedicado**, instalado e administrado pela equipe.

Nenhum arquivo desta pasta contém senha ou chave. As senhas são definidas no
momento da implantação, direto no console.

## Arquitetura

```
                         Internet
                            |
                 Postman / navegador (HTTP 80)
                            |
   +------------------------|----------------- VPC padrão (172.31.0.0/16) ---+
   |                        v                                                |
   |      Application Load Balancer  (SG criado pelo Beanstalk: 80 aberta)   |
   |              |                         |                                |
   |              v                         v                                |
   |   EC2 app (zona A)          EC2 app (zona B, quando escala)             |
   |   NGINX :80 -> Java :5000   NGINX :80 -> Java :5000                     |
   |   SG: estoque-app-sg        SG: estoque-app-sg                          |
   |   (Auto Scaling 1 a 2 instâncias, gerenciado pelo Elastic Beanstalk)    |
   |              |                         |                                |
   |              +------------+------------+                                |
   |                           | 5432 (IP privado)                           |
   |                           v                                             |
   |          EC2 banco: PostgreSQL 16 em disco EBS                          |
   |          SG: estoque-banco-sg (5432 só de estoque-app-sg, 22 restrito)  |
   +-------------------------------------------------------------------------+
```

O cliente nunca fala com o banco. O banco só aceita conexões vindas das instâncias
da aplicação, e isso é garantido em duas camadas: o Security Group (rede da AWS) e
o `pg_hba.conf` (dentro do PostgreSQL).

## Arquivos

```
aws/
  implantar.sh                  cria e publica tudo pela AWS CLI (recomendado)
  evidencias.sh                 salva a configuração implantada num .txt para o relatório
  destruir.sh                   apaga tudo depois da apresentação
  comum.sh                      nomes e funções usados pelos scripts acima
  beanstalk/
    Procfile                    comando que inicia a aplicação
    .ebextensions/01-ambiente.config
                                variáveis, health check, auto scaling e deploy
    empacotar.sh                compila e gera aws/dist/estoque-pastilhas-eb.zip
  banco-ec2/
    instalar-postgres.sh        instala e configura o PostgreSQL 16 no EC2
    backup.sh                   backup diário com pg_dump
    consultas-evidencia.sql     consultas para mostrar os dados gravados pela API
    consultar.sh                roda as consultas no banco por SSH
  testes/
    testar-api.sh               roteiro de testes com curl (13 passos)
    demonstrar-persistencia.sh  reinicia o banco e troca a instância da aplicação,
                                conferindo os dados antes e depois
    estoque-pastilhas.postman_collection.json
                                a mesma sequência no Postman, com asserções
    gerar-postman.py            gera a collection acima
```

## Implantação pelo script (recomendado)

O `aws/implantar.sh` faz pela AWS CLI tudo o que os passos 2 a 4 abaixo fazem no
console. Ele cria os Security Groups, sobe o EC2 do banco já com o PostgreSQL, envia o
pacote para o S3 e cria o ambiente do Beanstalk. Pode ser rodado de novo sem duplicar
nada, e rodar depois de mudar o código publica uma versão nova.

**Uma vez só:** instale a [AWS CLI v2](https://aws.amazon.com/cli/) (no Windows,
`winget install Amazon.AWSCLI`). No Windows, use o Git Bash.

**A cada sessão do Learner Lab:**

1. Clique em **Start Lab** e espere a bolinha ficar verde.
2. Em **AWS Details > AWS CLI: Show**, copie o bloco inteiro, do `[default]` até o
   `aws_session_token`, para o arquivo `~/.aws/credentials`
   (`C:\Users\SEU-USUARIO\.aws\credentials` no Windows). Crie a pasta e o arquivo se
   não existirem. As credenciais vencem quando a sessão acaba.
3. Para consultar o banco por SSH, baixe a chave em **AWS Details > Download PEM** e
   salve como `~/.ssh/labsuser.pem`.

**Implantar**, na raiz do repositório:

```bash
bash aws/implantar.sh                # pede a senha do banco (mínimo 8 caracteres)
```

Na primeira vez leva uns 15 minutos. No final aparece a URL da aplicação. Depois:

```bash
BASE_URL=http://URL-DO-AMBIENTE ADMIN_SENHA=admin123 OPERADOR_SENHA=operador123 \
    bash aws/testes/testar-api.sh    # testes da API (13 passos)
bash aws/banco-ec2/consultar.sh      # os mesmos dados, direto no PostgreSQL
bash aws/evidencias.sh               # configuração implantada, em texto, para o relatório
```

Depois de mudar o código, rode `REEMPACOTAR=sim bash aws/implantar.sh`. Depois da
apresentação, rode `bash aws/destruir.sh`.

## Implantação pelo console (alternativa)

Os passos abaixo fazem a mesma coisa pelo console da AWS, clicando. Servem para
entender o que o script faz e para tirar os prints das telas de configuração.

## Passo 0: gerar o pacote da aplicação

Na raiz do repositório (Linux, macOS ou Git Bash no Windows):

```bash
bash aws/beanstalk/empacotar.sh
```

O resultado é `aws/dist/estoque-pastilhas-eb.zip`, com o `app.jar`, o `Procfile` e a
pasta `.ebextensions`. Se a máquina não tiver o JDK 21, o script compila dentro de
um container Docker.

## Passo 1: abrir o Learner Lab

1. No AWS Academy, abra o curso, vá em **Modules > Launch AWS Academy Learner Lab** e
   clique em **Start Lab**. Espere a bolinha ao lado de "AWS" ficar verde.
2. Clique em **AWS** para abrir o console. Confira no canto superior direito que a
   região é **N. Virginia (us-east-1)**.
3. Defina agora uma senha forte para o banco e guarde fora do repositório. Ela vai ser
   usada no passo 3 e no passo 5.

## Passo 2: criar os Security Groups

Console **EC2 > Security Groups > Create security group**, na VPC padrão.

**estoque-app-sg** (vai nas instâncias da aplicação)
- Descrição: `Instancias da aplicacao no Elastic Beanstalk`
- Regras de entrada: nenhuma. O Beanstalk acrescenta sozinho o grupo dele, que libera
  a porta 80 só para o load balancer.

**estoque-banco-sg** (vai no EC2 do banco)
- Descrição: `PostgreSQL acessivel so pela aplicacao`
- Regras de entrada:
  - PostgreSQL, TCP 5432, origem: o Security Group **estoque-app-sg**.
  - SSH, TCP 22, origem: **My IP** (para entrar com a chave `labsuser.pem`).
  - Para usar o **EC2 Instance Connect** pelo navegador, acrescente SSH, TCP 22, origem
    `18.206.107.24/29`, que é a faixa de IPs do serviço na us-east-1.
- Regras de saída: deixe o padrão (tudo liberado), porque o EC2 precisa baixar os pacotes.

## Passo 3: criar o EC2 do banco

Console **EC2 > Launch instances**:

- Nome: `estoque-banco`
- AMI: **Amazon Linux 2023** (x86_64)
- Tipo: **t3.micro**. O PostgreSQL sozinho cabe com folga em 1 GB.
- Key pair: **vockey**
- Rede: VPC padrão, qualquer subnet, **Auto-assign public IP: Enable**. Sem IP público,
  a instância não consegue baixar os pacotes, porque a VPC padrão não tem NAT. O
  Security Group continua bloqueando a porta 5432 para a internet.
- Security group: **estoque-banco-sg**
- Disco: **20 GiB gp3**
- Advanced details:
  - IAM instance profile: **LabInstanceProfile**
  - User data: cole o conteúdo inteiro de `aws/banco-ec2/instalar-postgres.sh` e troque
    `TROQUE-ESTA-SENHA` pela senha do banco. **Não salve essa alteração no repositório.**

Depois de criada, anote o **Private IPv4 address** da instância (algo como `172.31.x.x`).
Ele vai no `DB_HOST` do Beanstalk. O IP privado não muda quando a instância é parada
e ligada de novo, diferente do IP público.

Para conferir a instalação, entre na instância (EC2 Instance Connect ou
`ssh -i labsuser.pem ec2-user@IP-PUBLICO`) e rode:

```bash
sudo tail -20 /var/log/cloud-init-output.log   # deve terminar com "Pronto"
sudo systemctl status postgresql --no-pager
sudo -u postgres psql -c '\l'                  # o banco "estoque" aparece na lista
```

Se preferir não usar o User data, crie a instância sem ele, copie o script para a
instância e rode `sudo DB_PASSWORD='senha' bash instalar-postgres.sh`.

## Passo 4: criar o ambiente no Elastic Beanstalk

Console **Elastic Beanstalk > Create application**:

1. **Configure environment**
   - Environment tier: **Web server environment**
   - Application name: `estoque-pastilhas`
   - Environment name: `estoque-pastilhas-env`. O domínio pode ficar vazio ou ser
     `estoque-pastilhas`, se estiver livre.
   - Platform: **Java**, branch **Corretto 21 running on 64bit Amazon Linux 2023**
   - Application code: **Upload your code**, version label `v1`, arquivo
     `aws/dist/estoque-pastilhas-eb.zip`
   - Presets: **High availability** (cria o load balancer e o Auto Scaling)
2. **Configure service access**
   - Service role: **Use an existing service role > LabRole**
   - EC2 key pair: **vockey**
   - EC2 instance profile: **LabInstanceProfile**
3. **Set up networking, database, and tags**
   - VPC: a padrão
   - Instance settings: marque **Public IP address: Activated** e selecione pelo menos
     duas subnets (zonas diferentes)
   - Load balancer subnets: as mesmas
   - Database: **não habilitar**. O banco é o EC2 do passo 3, não o RDS.
4. **Configure instance traffic and scaling**
   - EC2 security groups: marque **estoque-app-sg**
   - Capacity: Load balanced, **Min 1, Max 2**, instance types: deixe só **t3.small**
     (a JVM precisa de mais de 1 GB). O restante do auto scaling vem do `.ebextensions`.
   - Load balancer: **Application load balancer**, público, listener HTTP 80
5. **Configure updates, monitoring, and logging**
   - Health reporting: **Enhanced**
   - Environment properties: acrescente
     - `DB_HOST` = IP privado do EC2 do banco (passo 3)
     - `DB_PASSWORD` = senha do banco

     `PORT`, `DB_PORT`, `DB_NAME` e `DB_USER` já vêm do `.ebextensions`.
6. **Review > Submit**. A criação leva de 5 a 10 minutos.

Quando terminar, a saúde do ambiente deve ficar **Ok** (verde) e aparece a URL,
algo como `http://estoque-pastilhas-env.eba-xxxx.us-east-1.elasticbeanstalk.com`.
Na primeira subida, o Flyway cria as tabelas e os dados de exemplo no banco.

Se a saúde ficar vermelha, veja em **Logs > Request logs > Last 100 lines**. Os erros
mais comuns são:
- `Connection refused` ou timeout para o banco: o Security Group do banco não libera
  o estoque-app-sg, ou o `DB_HOST` está errado.
- `password authentication failed`: a senha do `DB_PASSWORD` é diferente da usada no
  script.

## Passo 5: testar

**Postman.** Importe `aws/testes/estoque-pastilhas.postman_collection.json`. Na aba
**Variables** da collection, preencha `baseUrl` com a URL do ambiente (sem barra no
final) e as senhas dos usuários. Depois clique em **Run collection**: são 12
requisições com asserções. As requisições usam **Basic Auth** (e-mail e senha), sem
precisar de cookie nem de token CSRF.

**curl.**

```bash
BASE_URL=http://SEU-AMBIENTE.us-east-1.elasticbeanstalk.com \
ADMIN_SENHA='...' OPERADOR_SENHA='...' \
bash aws/testes/testar-api.sh
```

**Conferir no banco.** No EC2 do banco:

```bash
sudo -u postgres psql -d estoque -f consultas-evidencia.sql
# ou só a pastilha criada:
sudo -u postgres psql -d estoque -c "SELECT * FROM pastilha ORDER BY id DESC LIMIT 3;"
```

A última consulta do arquivo mostra os IPs das instâncias do Beanstalk conectadas ao
banco, o que comprova a integração entre os dois serviços.

## Passo 6: demonstrar persistência, disponibilidade e escalabilidade

Os itens 1 e 2 abaixo estão automatizados em um script, que registra cada evento com
o horário:

```bash
ADMIN_SENHA=admin123 bash aws/testes/demonstrar-persistencia.sh
```

1. **Os dados não dependem da aplicação.** Cadastre pela API e depois, no Beanstalk,
   use **Actions > Rebuild environment** (recria as instâncias) ou termine a instância
   da aplicação no console do EC2. O Auto Scaling sobe outra e o GET devolve os mesmos
   dados, porque eles estão no EC2 do banco.
2. **Os dados sobrevivem ao reinício do banco.** Reinicie o EC2 do banco
   (**Instance state > Reboot**). O PostgreSQL volta sozinho (`systemctl enable`) e os
   dados continuam lá, porque ficam no volume EBS.
3. **Escalabilidade.** Em **Configuration > Capacity**, mude o mínimo para 2. O
   Beanstalk cria a segunda instância em outra zona e o load balancer passa a dividir as
   requisições. A sessão de login fica no banco, então qualquer instância atende.
4. **Deploy sem parar o sistema.** Gere um pacote novo e envie em **Upload and deploy**.
   Com `RollingWithAdditionalBatch`, o Beanstalk sobe a versão nova antes de desligar a
   antiga.

## Backup do banco

Como o banco não é gerenciado pelo RDS, o backup é responsabilidade da equipe. O
`aws/banco-ec2/backup.sh` gera um `pg_dump` por dia e guarda 7 dias; as instruções de
agendamento estão no começo do arquivo. Outra opção é tirar um **snapshot do volume
EBS** pelo console.

## Cuidados com o Learner Lab

- Quando a sessão do lab termina, as instâncias são paradas e voltam quando o lab é
  iniciado de novo. O IP privado do banco não muda, então o `DB_HOST` continua valendo.
  A URL do Beanstalk também não muda.
- O lab tem orçamento limitado. O load balancer e as instâncias consomem crédito
  enquanto existem. Depois da apresentação, termine o ambiente do Beanstalk e a
  instância do banco.
- Não é possível criar roles do IAM no lab. Por isso o Beanstalk usa a `LabRole` e as
  instâncias usam o `LabInstanceProfile`.

## Limitações conhecidas

- **Sem HTTPS.** O load balancer escuta só na porta 80. Com HTTP Basic, o e-mail e a
  senha trafegam sem criptografia. Em produção, o caminho é um domínio próprio com
  certificado do AWS Certificate Manager no load balancer, o que o Learner Lab não
  permite configurar com domínio próprio.
- **O banco é um ponto único de falha.** Há uma instância só, numa zona só. Réplica,
  failover automático e backup gerenciado são justamente o que o RDS Multi-AZ oferece
  pronto.
- **A senha do banco fica no User data** da instância, que continua visível no console
  para quem tem acesso à conta. Para evitar isso, rode o script por SSH em vez do User
  data (passo 3).
- **O EC2 do banco tem IP público** para baixar pacotes. A porta 5432 não fica exposta,
  mas o ideal seria uma subnet privada com NAT Gateway, que tem custo por hora.
