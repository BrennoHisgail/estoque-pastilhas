"""Gera a collection do Postman (estoque-pastilhas.postman_collection.json).

A collection e gerada por este script, e nao escrita a mao, para o JSON sair
sempre valido. Uso:  python aws/testes/gerar-postman.py

No Postman: Import > selecione o .json > na aba Variables da collection,
preencha baseUrl e as senhas (coluna "Current value") > Run collection.
"""
import json
import os

ADMIN = {"type": "basic", "basic": [
    {"key": "username", "value": "{{adminEmail}}", "type": "string"},
    {"key": "password", "value": "{{adminSenha}}", "type": "string"}]}
OPERADOR = {"type": "basic", "basic": [
    {"key": "username", "value": "{{operadorEmail}}", "type": "string"},
    {"key": "password", "value": "{{operadorSenha}}", "type": "string"}]}
SEM_AUTH = {"type": "noauth"}


def pastilha(codigo, descricao):
    return {
        "codigo": codigo,
        "descricao": descricao,
        "categoria": "Torneamento",
        "unidadeMedida": "UN",
        "nivelMinimo": 10,
        "custoUnitario": 39.90,
        "leadTimeDias": 7,
        "estoqueSeguranca": 5,
    }


def item(nome, metodo, caminho, auth, status, testes="", corpo=None, pre=""):
    url_bruta = "{{baseUrl}}" + caminho
    caminho_sem_query, _, query = caminho.partition("?")
    url = {"raw": url_bruta, "host": ["{{baseUrl}}"],
           "path": [p for p in caminho_sem_query.split("/") if p]}
    if query:
        url["query"] = [{"key": k, "value": v} for k, v in (q.split("=", 1) for q in query.split("&"))]

    requisicao = {"method": metodo, "auth": auth, "url": url,
                  "header": [{"key": "Accept", "value": "application/json"}]}
    if corpo is not None:
        requisicao["header"].append({"key": "Content-Type", "value": "application/json"})
        requisicao["body"] = {"mode": "raw", "raw": json.dumps(corpo, indent=2, ensure_ascii=False),
                              "options": {"raw": {"language": "json"}}}

    script = [
        f'pm.test("HTTP {status}", () => pm.response.to.have.status({status}));',
        'pm.test("Resposta em JSON", () => pm.expect(pm.response.headers.get("Content-Type")).to.include("json"));',
    ] + [linha for linha in testes.strip().splitlines() if linha.strip()]

    eventos = [{"listen": "test", "script": {"type": "text/javascript", "exec": script}}]
    if pre:
        eventos.append({"listen": "prerequest", "script": {"type": "text/javascript", "exec": pre.strip().splitlines()}})
    return {"name": nome, "event": eventos, "request": requisicao}


itens = [
    item("01 GET sem autenticação (401)", "GET", "/api/v1/pastilhas", SEM_AUTH, 401, """
pm.test("Erro no formato ProblemDetail", () => pm.expect(pm.response.json().title).to.eql("Não autenticado"));
"""),
    item("02 GET lista pastilhas (OPERADOR)", "GET", "/api/v1/pastilhas?size=5", OPERADOR, 200, """
pm.test("Traz a página de pastilhas", () => pm.expect(pm.response.json().content).to.be.an("array"));
"""),
    item("03 POST cadastra pastilha (ADMIN)", "POST", "/api/v1/pastilhas", ADMIN, 201, """
const p = pm.response.json();
pm.test("Banco gerou o id", () => pm.expect(p.id).to.be.a("number"));
pm.test("Saldo nasce zerado", () => pm.expect(Number(p.saldoAtual)).to.eql(0));
pm.collectionVariables.set("pastilhaId", p.id);
""", corpo=pastilha("{{codigo}}", "Pastilha cadastrada pela API no Elastic Beanstalk"), pre="""
// Codigo novo a cada execucao, para nao repetir (409)
pm.collectionVariables.set("codigo", "AWS-" + Date.now());
"""),
    item("04 GET busca a pastilha criada", "GET", "/api/v1/pastilhas/{{pastilhaId}}", OPERADOR, 200, """
pm.test("É a pastilha cadastrada", () => pm.expect(pm.response.json().codigo).to.eql(pm.collectionVariables.get("codigo")));
"""),
    item("05 POST entrada de 30 (OPERADOR)", "POST", "/api/v1/movimentacoes", OPERADOR, 201, """
pm.test("Saldo após a entrada = 30", () => pm.expect(Number(pm.response.json().saldoApos)).to.eql(30));
""", corpo={"tipo": "ENTRADA", "pastilhaId": "{{pastilhaId}}", "quantidade": 30,
            "documento": "NF 1001", "origemDestino": "Fornecedor"}),
    item("06 POST saída de 12 (OPERADOR)", "POST", "/api/v1/movimentacoes", OPERADOR, 201, """
pm.test("Saldo após a saída = 18", () => pm.expect(Number(pm.response.json().saldoApos)).to.eql(18));
""", corpo={"tipo": "SAIDA", "pastilhaId": "{{pastilhaId}}", "quantidade": 12, "origemDestino": "Torno CNC 2"}),
    item("07 GET confere o saldo (18)", "GET", "/api/v1/pastilhas/{{pastilhaId}}", OPERADOR, 200, """
pm.test("Saldo gravado no banco = 18", () => pm.expect(Number(pm.response.json().saldoAtual)).to.eql(18));
"""),
    item("08 GET histórico da pastilha", "GET", "/api/v1/movimentacoes?pastilhaId={{pastilhaId}}", OPERADOR, 200, """
pm.test("Duas movimentações", () => pm.expect(pm.response.json().content.length).to.eql(2));
"""),
    item("09 POST saída maior que o saldo (422)", "POST", "/api/v1/movimentacoes", OPERADOR, 422, "",
         corpo={"tipo": "SAIDA", "pastilhaId": "{{pastilhaId}}", "quantidade": 999}),
    item("10 POST dados inválidos (400)", "POST", "/api/v1/pastilhas", ADMIN, 400, """
pm.test("Diz o erro de cada campo", () => pm.expect(pm.response.json().erros).to.have.property("codigo"));
""", corpo={"codigo": ""}),
    item("11 POST OPERADOR não cadastra pastilha (403)", "POST", "/api/v1/pastilhas", OPERADOR, 403, "",
         corpo=pastilha("X-{{codigo}}", "Tentativa sem permissão")),
    item("12 POST código repetido (409)", "POST", "/api/v1/pastilhas", ADMIN, 409, "",
         corpo=pastilha("{{codigo}}", "Mesmo código de novo")),
]

# Numeros que viraram texto por causa das variaveis {{...}}: no corpo JSON o
# Postman substitui o texto, entao tiramos as aspas de "{{pastilhaId}}".
for it in itens:
    corpo = it["request"].get("body")
    if corpo:
        corpo["raw"] = corpo["raw"].replace('"{{pastilhaId}}"', "{{pastilhaId}}")

collection = {
    "info": {
        "name": "Estoque de Pastilhas - AWS Elastic Beanstalk",
        "description": "Demonstração da API REST publicada no Elastic Beanstalk, com o banco "
                       "PostgreSQL num EC2 dedicado. Preencha baseUrl e as senhas na aba Variables "
                       "e rode a collection inteira (Run).",
        "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
    },
    "item": itens,
    "variable": [
        {"key": "baseUrl", "value": "http://SEU-AMBIENTE.us-east-1.elasticbeanstalk.com"},
        {"key": "adminEmail", "value": "admin@dda.com.br"},
        {"key": "adminSenha", "value": ""},
        {"key": "operadorEmail", "value": "operador@dda.com.br"},
        {"key": "operadorSenha", "value": ""},
        {"key": "codigo", "value": ""},
        {"key": "pastilhaId", "value": ""},
    ],
}

destino = os.path.join(os.path.dirname(os.path.abspath(__file__)), "estoque-pastilhas.postman_collection.json")
with open(destino, "w", encoding="utf-8") as f:
    json.dump(collection, f, indent=2, ensure_ascii=False)
    f.write("\n")
print("Gerado:", destino)
