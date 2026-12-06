package br.com.ddametalurgica.estoque.config;

import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.net.URI;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.http.ProblemDetail;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.AuthenticationEntryPoint;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.csrf.CsrfException;
import org.springframework.security.web.util.matcher.AntPathRequestMatcher;

// Configuracao do login e das permissoes (ADMIN e OPERADOR).
// As telas entram por formulario e guardam a sessao em cookie, por isso o CSRF
// fica ligado. Clientes HTTP (Postman, curl) usam HTTP Basic, sem sessao.
@Configuration
public class SecurityConfig {

    // BCrypt: gera o hash no cadastro e valida a senha no login
    @Bean
    public PasswordEncoder passwordEncoder() {
        return new BCryptPasswordEncoder();
    }

    @Bean
    public SecurityFilterChain filterChain(HttpSecurity http, ObjectMapper mapper) throws Exception {
        AntPathRequestMatcher apiMatcher = new AntPathRequestMatcher("/api/**");

        // 401 da API em JSON. Usado quando falta login e quando o usuario/senha
        // enviados por HTTP Basic estao errados.
        AuthenticationEntryPoint naoAutenticado = (requisicao, resposta, excecao) ->
                escreverProblema(mapper, requisicao, resposta, HttpStatus.UNAUTHORIZED,
                        "Não autenticado", "Faça login para acessar este recurso.");

        http
                .authorizeHttpRequests(auth -> auth
                        .requestMatchers("/login", "/css/**", "/js/**", "/favicon.svg",
                                "/swagger-ui/**", "/swagger-ui.html", "/v3/api-docs", "/v3/api-docs/**", "/v3/api-docs.yaml", "/error").permitAll()

                        // Pastilhas: qualquer um que esteja logado consulta;
                        // so ADMIN cadastra, edita, inativa ou muda o nivel minimo
                        .requestMatchers(HttpMethod.GET, "/api/v1/pastilhas/**").authenticated()
                        .requestMatchers("/api/v1/pastilhas/**").hasRole("ADMIN")

                        // Movimentacao, painel, indicadores e relatorios: OPERADOR tambem usa no dia a dia
                        .requestMatchers("/api/v1/movimentacoes/**").authenticated()
                        .requestMatchers(HttpMethod.GET, "/api/v1/dashboard/**", "/api/v1/alertas/**",
                                "/api/v1/indicadores/**", "/api/v1/relatorios/**").authenticated()

                        // Gestao de usuarios: so ADMIN
                        .requestMatchers("/api/v1/usuarios/**").hasRole("ADMIN")

                        // Telas: cadastro/edicao de pastilha e gestao de usuario sao so do ADMIN
                        .requestMatchers("/pastilhas/nova", "/pastilhas/*/editar").hasRole("ADMIN")
                        .requestMatchers("/usuarios/**").hasRole("ADMIN")
                        .requestMatchers("/", "/pastilhas", "/movimentacoes", "/indicadores").authenticated()

                        // Rotas nao listadas exigem login (fechado por padrao)
                        .anyRequest().authenticated())

                .formLogin(form -> form
                        .loginPage("/login")
                        .defaultSuccessUrl("/", false)
                        .failureUrl("/login?erro=true"))

                .logout(logout -> logout
                        .logoutUrl("/logout")
                        .logoutSuccessUrl("/login?saiu=true")
                        .deleteCookies("JSESSIONID"))

                // Na API: 401/403 em ProblemDetail (application/problem+json), no mesmo
                // formato do ApiExceptionHandler, em vez de redirecionar para o login.
                // O api.js usa o 401 para detectar a sessao expirada.
                .exceptionHandling(ex -> ex
                        .defaultAuthenticationEntryPointFor(naoAutenticado, apiMatcher)
                        .defaultAccessDeniedHandlerFor((requisicao, resposta, excecao) -> {
                            // O token CSRF fica guardado na sessao: se ela expirou, o filtro de
                            // CSRF barra o POST antes da autenticacao. Para o cliente, isso e
                            // sessao expirada (401), nao falta de permissao (403).
                            if (excecao instanceof CsrfException && sessaoExpirada(requisicao)) {
                                escreverProblema(mapper, requisicao, resposta, HttpStatus.UNAUTHORIZED,
                                        "Não autenticado", "Sua sessão expirou. Faça login novamente.");
                                return;
                            }
                            escreverProblema(mapper, requisicao, resposta, HttpStatus.FORBIDDEN,
                                    "Acesso negado", excecao instanceof CsrfException
                                            ? "Token CSRF ausente ou inválido. Recarregue a página e tente de novo."
                                            : "Você não tem permissão para esta ação.");
                        }, apiMatcher))

                // Clientes HTTP como Postman, Insomnia e curl: usuario e senha no cabecalho
                // Authorization (HTTP Basic), sem formulario nem cookie. Cada requisicao se
                // autentica sozinha e nao cria sessao. O entry point proprio evita o
                // cabecalho WWW-Authenticate, que faria o navegador abrir a janela de senha.
                .httpBasic(basic -> basic.authenticationEntryPoint(naoAutenticado))

                // CSRF continua ligado para as telas (login por cookie). Quem manda o
                // Authorization: Basic nao depende de cookie, entao nao precisa do token:
                // um site de terceiros nao consegue colocar esse cabecalho na requisicao.
                .csrf(csrf -> csrf.ignoringRequestMatchers(SecurityConfig::autenticacaoBasic));

        return http.build();
    }

    // A requisicao traz usuario e senha no cabecalho (HTTP Basic)?
    static boolean autenticacaoBasic(HttpServletRequest requisicao) {
        String cabecalho = requisicao.getHeader(HttpHeaders.AUTHORIZATION);
        return cabecalho != null && cabecalho.regionMatches(true, 0, "Basic ", 0, 6);
    }

    // O navegador mandou um cookie de sessao, mas ela nao existe mais no servidor
    private static boolean sessaoExpirada(HttpServletRequest requisicao) {
        return requisicao.getRequestedSessionId() != null && !requisicao.isRequestedSessionIdValid();
    }

    // Grava o erro de seguranca como ProblemDetail (RFC 7807). Usa o ObjectMapper
    // do Spring, que ja sabe serializar ProblemDetail igual aos demais erros da API.
    private static void escreverProblema(ObjectMapper mapper, HttpServletRequest requisicao,
                                         HttpServletResponse resposta, HttpStatus status,
                                         String titulo, String mensagem) throws IOException {
        ProblemDetail detalhe = ProblemDetail.forStatusAndDetail(status, mensagem);
        detalhe.setTitle(titulo);
        detalhe.setInstance(URI.create(requisicao.getRequestURI()));
        resposta.setStatus(status.value());
        resposta.setContentType(MediaType.APPLICATION_PROBLEM_JSON_VALUE);
        resposta.setCharacterEncoding("UTF-8");
        mapper.writeValue(resposta.getWriter(), detalhe);
    }
}
