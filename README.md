# Sistema de Controle de Estoque de Pastilhas Industriais

Sistema web para controlar o estoque de pastilhas industriais da **DDA Metalúrgica**.

**Projeto Aplicado III** — ADS 4ª fase — UniSENAI
Orientador: Prof. Fernando R. Lengler, Dr.
Equipe: Brenno Meurer, Vinícius Barcellos, Pedro Ptelzi, Pedro Luis e João Ferrari

---

## Tecnologias usadas

| Camada | Tecnologia |
|---|---|
| Linguagem | Java 21 |
| Framework | Spring Boot 3.5.3 |
| Banco de dados | Spring Data JPA + PostgreSQL 16 |
| Migrations | Flyway |
| Segurança | Spring Security (login por sessão, perfis ADMIN e OPERADOR, senha em BCrypt) |
| Telas | Thymeleaf + CSS próprio |
| Documentação da API | springdoc-openapi (Swagger UI) |
| API Gateway | NGINX (load balance e failover entre duas instâncias) |
| Sessão compartilhada | Spring Session JDBC (o login fica no PostgreSQL) |
| Publicação | Docker Compose numa AWS EC2, ou AWS Elastic Beanstalk com o PostgreSQL num EC2 dedicado ([aws/README.md](aws/README.md)) |

## Como executar

Você precisa ter instalado: **JDK 21** e **PostgreSQL 16**. O Maven não precisa
ser instalado: o projeto tem o `mvnw` (Maven Wrapper), que baixa a versão certa sozinho.

Primeiro crie o banco no PostgreSQL:

```sql
CREATE DATABASE estoque;
CREATE USER estoque WITH PASSWORD 'estoque';
GRANT ALL PRIVILEGES ON DATABASE estoque TO estoque;
```

Depois rode o projeto:

```bash
cd backend
./mvnw spring-boot:run       # no Windows: mvnw.cmd spring-boot:run
```

Na primeira execução o Flyway cria as tabelas e já insere algumas pastilhas
de exemplo e dois usuários, então o sistema abre com dados.

Abra http://localhost:8080 e entre com um dos usuários de demonstração:

| Perfil | E-mail | Senha | O que pode fazer |
|---|---|---|---|
| Administrador | `admin@dda.com.br` | `admin123` | tudo, inclusive cadastro de pastilhas e de usuários |
| Operador | `operador@dda.com.br` | `operador123` | lançar entradas e saídas, consultar e exportar |

A documentação da API (Swagger) fica em http://localhost:8080/swagger-ui.html e
abre sem login. Para testar as rotas por ela, entre no sistema antes na mesma
janela do navegador, ou use o botão **Authorize** com o esquema `basic`.

### Testar a API pelo Postman, Insomnia ou curl

Fora do navegador, a API aceita **HTTP Basic**: o e-mail e a senha vão no cabeçalho
`Authorization` de cada requisição. Assim não é preciso fazer login por formulário,
guardar cookie nem mandar o token CSRF.

```bash
curl -u operador@dda.com.br:operador123 http://localhost:8080/api/v1/pastilhas
```

Senha errada ou ausente devolve 401 em JSON, e o perfil continua valendo (um OPERADOR
recebe 403 ao tentar cadastrar pastilha). A collection do Postman com o roteiro
completo está em [aws/testes/](aws/testes/).

### Contrato da API (OpenAPI)

O documento OpenAPI é gerado a partir do código (abordagem *code-first*, com o
springdoc) e fica disponível em `/v3/api-docs` (JSON) e `/v3/api-docs.yaml` (YAML).

O contrato é versionado em [`docs/openapi.yaml`](docs/openapi.yaml). O teste
`ContratoOpenApiTest` falha se o código gerar um documento diferente desse arquivo,
então qualquer mudança na API precisa atualizar o contrato no mesmo PR, onde ela
fica visível para revisão. Depois de uma mudança intencional, regrave o arquivo
(dentro de `backend/`):

```bash
./mvnw test -Dtest=ContratoOpenApiTest -Dcontrato.atualizar=true
```

O `OpenApiDocumentacaoTest` confere ainda que o documento descreve o comportamento
real: o perfil de cada rota é testado com uma requisição como OPERADOR.

Se o seu PostgreSQL estiver em outro endereço ou com outra senha, dá para mudar
sem mexer no código, usando as variáveis de ambiente `DB_HOST`, `DB_PORT`,
`DB_NAME`, `DB_USER` e `DB_PASSWORD`.

## Testes

Os testes **não precisam de banco instalado**: eles sobem um H2 em memória, que
nasce vazio a cada execução e some no fim.

```bash
cd backend
./mvnw test                  # no Windows: mvnw.cmd test
```

São 201 testes divididos em quatro níveis:

| Nível | O que cobre | Onde fica |
|---|---|---|
| Entidade | Regras que ficam na `Pastilha`, na `Movimentacao` e no `Usuario`: soma e subtração do saldo, nível mínimo, valor em estoque | `domain/` |
| Serviço | Regras de negócio com os repositórios simulados (Mockito): código duplicado, saldo insuficiente, pastilha inativa, período invertido, último administrador, cálculo dos indicadores e do CSV | `service/` |
| Repositório | As consultas escritas à mão, rodando contra um banco de verdade (`@DataJpaTest`) | `repository/` |
| API | Os códigos HTTP e o JSON de cada endpoint (`@WebMvcTest`), e quem pode chamar cada um (401 sem login, 403 para o perfil errado) | `controller/` |

Além desses, dois testes sobem a aplicação inteira:

- `FluxoDeEstoqueTest` — faz o caminho completo por HTTP, logado como administrador
  (cadastra, dá entrada, dá saída, confere o saldo, o histórico, o painel, os
  indicadores e o CSV). É o teste que confere se o saldo fecha.
- `MigracaoFlywayTest` — sobe do jeito que sobe em produção, com o Flyway criando
  as tabelas e o Hibernate conferindo (`ddl-auto: validate`). Se alguém mexer numa
  entidade e esquecer a migration, quebra aqui e não na hora de publicar.
- `SessaoNoBancoTest` — faz login e confere que a sessão foi gravada no banco e que
  só o cookie basta para continuar logado. É o que garante o failover sem perder o login.
- `AutenticacaoBasicTest` — cadastra e consulta com usuário e senha no cabeçalho
  (HTTP Basic), como o Postman faz, e confere que isso não cria sessão, que a senha
  errada dá 401 sem abrir a janela de senha do navegador e que o perfil continua valendo.

## Publicar na AWS EC2

O projeto tem o `Dockerfile` (compila com o Maven e copia só o `.jar` para uma
imagem menor) e o `docker-compose.yml`, que sobe o NGINX (gateway), duas instâncias
da aplicação e o PostgreSQL (veja [API Gateway e failover](#api-gateway-e-failover)).
No servidor não precisa instalar Java nem banco, só o Docker.

1. Na AWS, crie uma instância EC2 com **Amazon Linux 2023**. Use a `t3.small` (2 GB):
   são duas JVMs, o PostgreSQL e o NGINX na mesma máquina. A `t2.micro`/`t3.micro` do
   nível gratuito (1 GB) só funciona com o swap abaixo, e fica lenta.
2. No grupo de segurança, libere a porta **22** (SSH, só para o seu IP) e a porta
   **80** (HTTP, para todos).
3. Entre no servidor por SSH e instale o Docker e o Git:

   ```bash
   sudo dnf install -y docker git
   sudo systemctl enable --now docker
   sudo usermod -aG docker ec2-user      # depois disso, saia e entre de novo no SSH
   sudo mkdir -p /usr/local/lib/docker/cli-plugins
   sudo curl -SL https://github.com/docker/compose/releases/download/v2.29.7/docker-compose-linux-x86_64 \
        -o /usr/local/lib/docker/cli-plugins/docker-compose
   sudo chmod +x /usr/local/lib/docker/cli-plugins/docker-compose
   ```

   Se a instância tiver só 1 GB (`t2.micro`/`t3.micro`), crie 2 GB de swap antes do
   build, senão o Maven pode ser encerrado por falta de memória:

   ```bash
   sudo dd if=/dev/zero of=/swapfile bs=1M count=2048
   sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
   echo '/swapfile swap swap defaults 0 0' | sudo tee -a /etc/fstab
   ```

4. Baixe o projeto, defina a senha do banco e suba:

   ```bash
   git clone https://github.com/BrennoHisgail/app_pastilhas.git
   cd app_pastilhas/backend
   cp .env.example .env
   nano .env                 # troque a senha antes do primeiro "up"
   docker compose up -d --build
   ```

5. Depois de uns minutos o sistema abre em `http://IP-PUBLICO-DA-INSTANCIA/`.
   Para acompanhar a subida: `docker compose logs -f app1 app2`.

Para atualizar depois de um `git push`: `git pull && docker compose up -d --build`.
Os dados do banco ficam num volume do Docker e não se perdem na atualização.

**Antes de apresentar:** entre como `admin@dda.com.br` e troque a senha dos dois
usuários de demonstração na tela **Usuários**, porque elas estão escritas neste README.

## API Gateway e failover

O sistema roda com **duas instâncias** da aplicação atrás de um **NGINX**, que faz o
papel de API Gateway:

```
                          +--> app1 (:8080) --+
navegador --> nginx:80 ---|                   +--> banco (PostgreSQL)
             (gateway)    +--> app2 (:8080) --+
```

- **Gateway:** o NGINX é a única porta aberta para fora (80). As instâncias ficam só
  na rede interna do Docker. A configuração está em `backend/nginx/nginx.conf`.
- **Load balance:** o `upstream` alterna as requisições entre `app1` e `app2`
  (round-robin). O cabeçalho de resposta `X-Servidor` mostra qual instância atendeu
  (F12 > Rede no navegador), e `docker compose logs -f nginx` mostra o mesmo no log.
- **Failover:** com `max_fails=2 fail_timeout=10s`, a instância que falha sai da lista
  por 10 segundos; com `proxy_next_upstream`, a requisição que falhou é repetida na
  outra. Um `POST` que já chegou à instância não é repetido, para não lançar a mesma
  movimentação duas vezes.
- **Sessão no banco:** o login fica no PostgreSQL (Spring Session JDBC, tabelas da
  migration V6), não na memória da instância. Por isso o usuário continua logado
  quando a outra instância assume.

Para demonstrar (no servidor, dentro de `backend/`):

```bash
docker compose stop app1     # o sistema continua funcionando, e logado, pela app2
docker compose stop app2     # sem nenhuma instância: o NGINX responde 502
docker compose start app1 app2
```

O que esta arquitetura **não** cobre: o banco e o próprio NGINX continuam sendo
pontos únicos de falha, e as duas instâncias estão na mesma máquina (protege contra
a queda da aplicação, não do servidor). Para isso seria preciso réplica do
PostgreSQL, um balanceador gerenciado (ELB da AWS) e instâncias em outras máquinas,
o que fica fora do escopo do MVP.

## Organização das pastas

```
backend/src/main/java/br/com/ddametalurgica/estoque/
├── config/          configurações do Spring Security e do Swagger
├── controller/api/  os @RestController, que são a API REST (rotas em /api/v1)
├── controller/web/  devolve as páginas HTML e coloca o usuário logado no menu
├── security/        liga o Usuario do banco ao login do Spring Security
├── service/         as regras de negócio
├── repository/      interfaces do Spring Data JPA
├── domain/          entidades do banco e enums
├── dto/             records usados para entrada e saída da API
└── exception/       tratamento de erro da API

backend/nginx/nginx.conf                   configuração do API Gateway
backend/src/main/resources/db/migration/   scripts do Flyway
backend/src/main/resources/templates/      telas em Thymeleaf
backend/src/main/resources/static/         CSS e JavaScript
backend/src/test/java/...                  testes, espelhando os pacotes acima
```

## DTOs: o que são e como usamos

DTO (*Data Transfer Object*) é uma classe que serve só para carregar dados de um
lado para o outro. No projeto, é o formato dos dados que entram e saem da API, separado
das entidades que representam as tabelas do banco (`Pastilha`, `Movimentacao`,
`Usuario`). O controller nunca recebe nem devolve uma entidade: recebe um DTO de
entrada e devolve um DTO de saída.

Fizemos assim por três motivos:

- **Controlar o que entra.** O cliente só consegue mandar os campos que existem no DTO.
  O `PastilhaRequest`, por exemplo, não tem campo de saldo, então não tem como alterar o
  saldo pelo cadastro, mesmo chamando a API direto. O `UsuarioUpdateRequest` não tem
  e-mail nem senha, que só mudam pelos caminhos próprios.
- **Controlar o que sai.** O `UsuarioResponse` não tem o hash da senha, então ele nunca
  aparece numa resposta. E a entidade pode mudar sem mudar o formato da API.
- **Juntar dados de mais de um lugar.** O `MovimentacaoResponse` já traz o código e a
  descrição da pastilha e o nome de quem lançou, e o `IndicadoresResponse` junta numa
  resposta só tudo o que o painel inicial precisa.

Como fizemos:

- **Os DTOs ficam no pacote `dto/` e são `record`** do Java, que já geram construtor,
  getters, `equals` e `toString`, e não deixam o valor ser alterado depois de criado.
- **Os de entrada terminam em `Request`** (`PastilhaRequest`, `MovimentacaoRequest`,
  `NivelMinimoRequest`, `UsuarioCreateRequest`, `UsuarioUpdateRequest`,
  `AlterarSenhaRequest`). Neles ficam as validações do Bean Validation, como
  `@NotBlank`, `@Size` e `@Positive`, com a mensagem de erro em português. O controller
  recebe o DTO com `@Valid`, e se algum campo estiver errado a requisição nem chega ao
  service: o `ApiExceptionHandler` devolve 400 com a lista de campos e mensagens.
- **Os de saída terminam em `Response`** (`PastilhaResponse`, `MovimentacaoResponse`,
  `UsuarioResponse` e os de indicadores). Cada um tem um método `de(...)` que recebe a
  entidade e monta o DTO, como em `PastilhaResponse.de(pastilha)`.
- **A conversão acontece no service.** O service recebe o DTO de entrada, copia os
  campos para a entidade, aplica as regras de negócio, salva pelo repository e devolve o
  DTO de saída. Assim a entidade não sai da camada de serviço.
- **As anotações `@Schema`** nos DTOs de entrada dão a descrição e o exemplo de cada campo
  que aparecem no Swagger.

O caminho de um cadastro de pastilha fica assim:

```
JSON --> PastilhaRequest (validado com @Valid) --> PastilhaService --> Pastilha (entidade)
     --> PastilhaRepository (banco) --> PastilhaResponse.de(...) --> JSON
```

## Decisões que tomamos

**O saldo fica guardado na própria pastilha.** Pensamos em calcular o saldo somando
todas as movimentações, mas isso ia ficar lento conforme o histórico crescesse. Então
cada pastilha guarda o `saldo_atual`, e cada movimentação guarda o `saldo_apos` para
conseguirmos conferir depois se está tudo certo.

**O saldo não pode ser editado no cadastro.** A tela de cadastro não tem campo de saldo,
e a classe `Pastilha` não tem `setSaldoAtual`. A única forma de mudar o saldo é registrando
uma entrada ou uma saída, inclusive quando a pastilha é nova.

**Quem cria as tabelas é o Flyway, não o Hibernate.** Deixamos o `ddl-auto` como `validate`,
assim o Hibernate só confere se as classes batem com as tabelas. As tabelas ficam nos
scripts SQL, que ficam versionados junto com o código.

**Duas travas contra saldo negativo.** A primeira é no service, que verifica o saldo antes
de registrar a saída. A segunda é um `CHECK (saldo_atual >= 0)` no banco, caso algo passe
pela primeira.

**Inativar em vez de apagar.** O `DELETE /api/v1/pastilhas/{id}` não apaga nada, só marca a
pastilha como inativa. Se apagasse, as movimentações antigas ficariam apontando para uma
pastilha que não existe mais.

**Categoria é um campo de texto, não uma tabela.** Criar uma tabela de categorias daria
mais uma entidade, mais um repositório e mais um CRUD, e por enquanto só precisamos filtrar
por ela. Se depois virar necessidade, dá para criar a tabela numa migration nova.

**Os testes rodam sem banco instalado.** Em produção é PostgreSQL, mas nos testes
usamos um H2 em memória, senão ninguém conseguiria rodar `mvnw test` sem antes subir
um banco. Como os scripts do Flyway são escritos em dialeto PostgreSQL, na maioria dos
testes quem cria as tabelas é o Hibernate; o `MigracaoFlywayTest` é a exceção, e roda
os scripts de verdade para conferir que eles batem com as entidades.

**A saída trava a linha da pastilha no banco.** Duas saídas da mesma pastilha ao mesmo
tempo poderiam ler o mesmo saldo e as duas passarem na conferência, zerando o estoque.
Por isso a movimentação lê a pastilha com `SELECT ... FOR UPDATE`: a segunda espera a
primeira terminar e enxerga o saldo já atualizado.

**O tratador de erro vale só para `/api`.** Ele está limitado ao pacote
`controller.api`, senão um erro numa tela devolveria JSON no navegador em vez da
página de erro.

**Não usamos Lombok.** Os DTOs são `record`, que já não precisam de get e set. Só as duas
entidades têm getters e setters escritos na mão.

**Login por sessão, não por token.** As telas são Thymeleaf servidas pelo próprio
backend, então o login clássico do Spring Security (formulário + cookie de sessão) é o
caminho mais simples. Como cookie de sessão é vulnerável a CSRF, a proteção de CSRF
fica ligada: o layout coloca o token numa `<meta>` e o `api.js` manda ele em toda
chamada que altera dados.

**A sessão de login fica no banco.** Com duas instâncias, a sessão guardada na memória
de uma não existiria na outra, e o usuário cairia no login a cada troca. Avaliamos
três saídas: *sticky session* no NGINX (cada usuário preso a uma instância, mas perde
o login se ela cair), token JWT (exigiria refazer o login das telas e o CSRF) e
guardar a sessão no PostgreSQL com o Spring Session JDBC. Ficamos com a última, que
não mudou nenhuma tela nem regra: só uma dependência, uma migration e o `Usuario`
passando a ser `Serializable`, porque a sessão é gravada em bytes.

**HTTP Basic para clientes fora do navegador.** Para demonstrar a API no Postman,
o login por formulário com cookie e token CSRF dava trabalho em toda requisição. A API
passou a aceitar também o e-mail e a senha no cabeçalho `Authorization`. Quem manda esse
cabeçalho não precisa do token CSRF, porque um site de terceiros não consegue incluí-lo
numa requisição. A resposta de erro não manda o cabeçalho `WWW-Authenticate`, para o
navegador não abrir a janela de senha quando a sessão das telas expira. O ponto fraco é
que, sem HTTPS, a senha trafega sem criptografia.

**A permissão é conferida no backend, não só na tela.** O operador não vê os botões de
cadastro, mas mesmo que chame a API direto recebe 403. As regras ficam todas juntas
no `SecurityConfig`.

**Cada movimentação guarda quem lançou.** A `Movimentacao` aponta para o `Usuario`
logado, e o histórico e o CSV mostram o responsável.

**Os indicadores são calculados na hora.** Ponto de Pedido, Giro, Cobertura e Curva ABC
saem das movimentações do período escolhido (30 a 365 dias), sem tabela nova. O banco
só soma as entradas e saídas por pastilha; as contas ficam no `IndicadorService`.

**O CSV abre direto no Excel.** Separador `;`, decimal com vírgula e o BOM do UTF-8 no
começo do arquivo, que é o que o Excel em português espera.

**As telas não acessam o banco.** O `PaginaController` só devolve o HTML, e os dados são
buscados pelo JavaScript chamando a API. Assim existe um caminho de dados só, que é a API,
e ela é a mesma coisa que o Swagger documenta.

## Endpoints da API

| Método | Rota | Requisito |
|---|---|---|
| GET | `/api/v1/pastilhas` | RF02 — busca, filtros e paginação |
| GET | `/api/v1/pastilhas/categorias` | RF02 — filtro de categoria |
| GET | `/api/v1/pastilhas/{id}` | RF02 |
| POST | `/api/v1/pastilhas` | RF01 |
| PUT | `/api/v1/pastilhas/{id}` | RF03 |
| PATCH | `/api/v1/pastilhas/{id}/nivel-minimo` | RF08 |
| PATCH | `/api/v1/pastilhas/{id}/reativar` | RF04 |
| DELETE | `/api/v1/pastilhas/{id}` | RF04 — inativação |
| POST | `/api/v1/movimentacoes` (campo `tipo`: `ENTRADA` ou `SAIDA`) | RF05, RF06, RF07 |
| GET | `/api/v1/movimentacoes` | RF10 — histórico |
| GET | `/api/v1/dashboard/indicadores` | RF11 |
| GET | `/api/v1/indicadores/estoque?dias=90` | RF11 — PP, Giro, Cobertura e Curva ABC |
| GET | `/api/v1/alertas/reposicao` | RF09 |
| GET | `/api/v1/relatorios/estoque.csv` | RF14 |
| GET | `/api/v1/relatorios/movimentacoes.csv` | RF14 |
| GET · POST | `/api/v1/usuarios` | RF13 |
| GET · PUT · DELETE | `/api/v1/usuarios/{id}` | RF13 — inativação no DELETE |
| PATCH | `/api/v1/usuarios/{id}/senha` · `/api/v1/usuarios/{id}/reativar` | RF13 |
| POST | `/login` · `/logout` | RF12 |

Consultar, movimentar, ver indicadores e exportar: qualquer usuário logado.
Cadastrar, editar e inativar pastilhas, e tudo de `/api/v1/usuarios`: só ADMIN.

## Telas

| Rota | Tela | Arquivo |
|---|---|---|
| `/` | Painel | `painel.html` |
| `/pastilhas` | Lista de pastilhas | `pastilhas/lista.html` |
| `/pastilhas/nova` · `/pastilhas/{id}/editar` | Cadastro e edição | `pastilhas/form.html` |
| `/movimentacoes` | Entradas, saídas e histórico | `movimentacoes.html` |
| `/indicadores` | Ponto de Pedido, Giro, Cobertura e Curva ABC | `indicadores.html` |
| `/usuarios` | Lista de usuários (só ADMIN) | `usuarios/lista.html` |
| `/usuarios/novo` · `/usuarios/{id}/editar` | Cadastro, edição e troca de senha (só ADMIN) | `usuarios/form.html` |
| `/login` | Entrada no sistema | `login.html` |

## Situação das sprints

| Data | O que era para entregar | Situação |
|---|---|---|
| 18/09 | Setup, banco, CRUD de pastilhas e Swagger | **feito** |
| 23/09 | Entradas, saídas e saldo automático (RF05-RF07, RF10) | **feito** |
| 02/10 | Alertas e indicadores (RF09, RF11) | **feito** |
| 09/10 | Login, perfis de usuário e senha criptografada (RF12, RF13) | **feito** |
| 16/10 | Telas em Thymeleaf | **feito** |
| 30/10 | Testes e relatório em CSV (RF14) | **feito** — 201 testes |
| 13/11 | Publicar na AWS EC2 | **feito** — Docker Compose numa EC2 |

Adiantamos as telas, e junto com elas as movimentações, porque o painel e a tela de
movimentação não teriam o que mostrar sem esses endpoints prontos.

## Indicadores de estoque

Calculados pelo `IndicadorService` a partir das movimentações do período escolhido
na tela (30, 90, 180 ou 365 dias), usando o material da disciplina:

| Indicador | Fórmula |
|---|---|
| Consumo médio diário (d) | `saídas do período / dias do período` |
| Ponto de Pedido | `PP = (d × t) + Qs`, com t = `lead_time_dias` e Qs = `estoque_seguranca` |
| Cobertura | `saldo atual / d`: quantos dias o estoque aguenta |
| Giro de estoque | `saídas do período / estoque médio`, com estoque médio = (saldo no início + saldo atual) / 2 |
| Curva ABC | pastilhas ordenadas pelo valor consumido (saídas × custo): A até 80% do total, B até 95%, C o resto |

Pastilha sem consumo no período fica sem cobertura (o estoque não acaba) e na classe C.
