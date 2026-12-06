package br.com.ddametalurgica.estoque;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.httpBasic;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import br.com.ddametalurgica.estoque.domain.PerfilUsuario;
import br.com.ddametalurgica.estoque.domain.Usuario;
import br.com.ddametalurgica.estoque.repository.MovimentacaoRepository;
import br.com.ddametalurgica.estoque.repository.PastilhaRepository;
import br.com.ddametalurgica.estoque.repository.UsuarioRepository;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;

// Clientes HTTP como o Postman mandam usuario e senha em cada requisicao
// (HTTP Basic), sem passar pela tela de login. E assim que a API e
// demonstrada no ambiente da AWS.
@SpringBootTest
@AutoConfigureMockMvc
@DisplayName("Autenticação HTTP Basic (Postman, curl)")
class AutenticacaoBasicTest {

    private static final String ADMIN = "basic-admin@dda.com.br";
    private static final String OPERADOR = "basic-operador@dda.com.br";
    private static final String SENHA = "senha-de-teste";

    @Autowired
    private MockMvc mvc;

    @Autowired
    private ObjectMapper json;

    @Autowired
    private UsuarioRepository usuarioRepository;

    @Autowired
    private PastilhaRepository pastilhaRepository;

    @Autowired
    private MovimentacaoRepository movimentacaoRepository;

    @Autowired
    private PasswordEncoder passwordEncoder;

    @BeforeEach
    void preparar() {
        movimentacaoRepository.deleteAll();
        pastilhaRepository.deleteAll();
        criarUsuario(ADMIN, PerfilUsuario.ADMIN);
        criarUsuario(OPERADOR, PerfilUsuario.OPERADOR);
    }

    private void criarUsuario(String email, PerfilUsuario perfil) {
        if (usuarioRepository.findByEmailIgnoreCase(email).isEmpty()) {
            Usuario usuario = Fabrica.usuario(email, perfil);
            usuario.definirSenha(passwordEncoder.encode(SENHA));
            usuarioRepository.save(usuario);
        }
    }

    @Test
    @DisplayName("POST cadastra sem token CSRF e o GET devolve o que foi gravado no banco")
    void cadastraEConsulta() throws Exception {
        MvcResult criado = mvc.perform(post("/api/v1/pastilhas").with(httpBasic(ADMIN, SENHA))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Fabrica.requisicao("BASIC-001"))))
                .andExpect(status().isCreated())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.codigo").value("BASIC-001"))
                .andReturn();

        long id = json.readTree(criado.getResponse().getContentAsString()).get("id").asLong();
        assertThat(pastilhaRepository.findById(id)).isPresent();

        mvc.perform(get("/api/v1/pastilhas/{id}", id).with(httpBasic(OPERADOR, SENHA)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.id").value(id))
                .andExpect(jsonPath("$.codigo").value("BASIC-001"));
    }

    @Test
    @DisplayName("não cria sessão: cada requisição se autentica sozinha")
    void naoCriaSessao() throws Exception {
        MvcResult resultado = mvc.perform(get("/api/v1/pastilhas").with(httpBasic(OPERADOR, SENHA)))
                .andExpect(status().isOk())
                .andReturn();

        assertThat(resultado.getResponse().getCookie("JSESSIONID")).isNull();
    }

    @Test
    @DisplayName("senha errada devolve 401 em JSON, sem pedir senha ao navegador")
    void senhaErradaDevolve401() throws Exception {
        mvc.perform(get("/api/v1/pastilhas").with(httpBasic(ADMIN, "senha-errada")))
                .andExpect(status().isUnauthorized())
                .andExpect(header().doesNotExist("WWW-Authenticate"))
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Não autenticado"));
    }

    @Test
    @DisplayName("o perfil continua valendo: OPERADOR não cadastra pastilha")
    void operadorNaoCadastra() throws Exception {
        mvc.perform(post("/api/v1/pastilhas").with(httpBasic(OPERADOR, SENHA))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(Fabrica.requisicao("BASIC-002"))))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.detail").value("Você não tem permissão para esta ação."));

        assertThat(pastilhaRepository.findAll()).isEmpty();
    }
}
