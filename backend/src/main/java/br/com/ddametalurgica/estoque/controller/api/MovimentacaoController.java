package br.com.ddametalurgica.estoque.controller.api;

import br.com.ddametalurgica.estoque.dto.MovimentacaoRequest;
import br.com.ddametalurgica.estoque.dto.MovimentacaoResponse;
import br.com.ddametalurgica.estoque.service.MovimentacaoService;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.Parameter;
import io.swagger.v3.oas.annotations.headers.Header;
import io.swagger.v3.oas.annotations.media.Content;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.responses.ApiResponse;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.validation.Valid;
import java.net.URI;
import java.time.LocalDate;
import org.springdoc.core.annotations.ParameterObject;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.web.PageableDefault;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

// Endpoints de entrada, saida e historico de movimentacoes
@RestController
@RequestMapping("/api/v1/movimentacoes")
@Tag(name = "Movimentações", description = "Entradas, saídas e histórico do estoque")
public class MovimentacaoController {

    private final MovimentacaoService service;

    public MovimentacaoController(MovimentacaoService service) {
        this.service = service;
    }

    @PostMapping
    @ApiResponse(responseCode = "201", description = "Movimentação registrada",
            headers = @Header(name = "Location", description = "Endereço do registro criado"),
            content = @Content(schema = @Schema(implementation = MovimentacaoResponse.class)))
    @ApiResponse(responseCode = "404", description = "Pastilha não encontrada", content = @Content(mediaType = "application/problem+json", schema = @Schema(ref = "#/components/schemas/ProblemDetail")))
    @ApiResponse(responseCode = "422", description = "Saldo insuficiente ou pastilha inativa", content = @Content(mediaType = "application/problem+json", schema = @Schema(ref = "#/components/schemas/ProblemDetail")))
    @Operation(summary = "Registra uma entrada ou saída",
            description = "tipo ENTRADA soma a quantidade no saldo da pastilha; SAIDA subtrai e, "
                    + "se não houver estoque suficiente, devolve erro.")
    public ResponseEntity<MovimentacaoResponse> registrar(@RequestBody @Valid MovimentacaoRequest dados) {
        MovimentacaoResponse criada = service.registrar(dados);
        return ResponseEntity.created(URI.create("/api/v1/movimentacoes/" + criada.id())).body(criada);
    }

    @GetMapping("/{id}")
    @Operation(summary = "Busca uma movimentação pelo id",
            description = "É o endereço devolvido no cabeçalho Location ao registrar entrada ou saída.")
    public MovimentacaoResponse buscarPorId(@PathVariable Long id) {
        return service.buscarPorId(id);
    }

    @GetMapping
    @Operation(summary = "Consulta o histórico",
            description = "Filtra por pastilha e por período, do mais novo para o mais antigo.")
    public Page<MovimentacaoResponse> historico(
            @Parameter(description = "Filtra por pastilha; ausente traz todas") @RequestParam(required = false) Long pastilhaId,
            @Parameter(description = "Data inicial (aaaa-mm-dd)")
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate de,
            @Parameter(description = "Data final (aaaa-mm-dd)")
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate ate,
            @ParameterObject @PageableDefault(size = 20) Pageable pageable) {

        return service.historico(pastilhaId, de, ate, pageable);
    }
}
