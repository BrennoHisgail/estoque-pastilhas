package br.com.ddametalurgica.estoque.controller.api;

import br.com.ddametalurgica.estoque.service.RelatorioService;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.Parameter;
import io.swagger.v3.oas.annotations.media.Content;
import io.swagger.v3.oas.annotations.media.Schema;
import io.swagger.v3.oas.annotations.responses.ApiResponse;
import io.swagger.v3.oas.annotations.tags.Tag;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.http.ContentDisposition;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

// Exportacao em CSV (RF14). O Content-Disposition: attachment faz o navegador baixar o arquivo.
@RestController
@RequestMapping("/api/v1/relatorios")
@Tag(name = "Relatórios", description = "Exportação do estoque e das movimentações em CSV")
public class RelatorioController {

    private static final MediaType CSV = new MediaType("text", "csv", StandardCharsets.UTF_8);

    private final RelatorioService service;

    public RelatorioController(RelatorioService service) {
        this.service = service;
    }

    @GetMapping("/estoque.csv")
    @ApiResponse(responseCode = "200", description = "Arquivo CSV (separador ;)",
            content = @Content(mediaType = "text/csv", schema = @Schema(type = "string", format = "binary")))
    @Operation(summary = "Posição do estoque em CSV", description = "Todas as pastilhas ativas com saldo e valor.")
    public ResponseEntity<byte[]> estoque() {
        return arquivo("estoque-" + LocalDate.now() + ".csv", service.estoque());
    }

    @GetMapping("/movimentacoes.csv")
    @ApiResponse(responseCode = "200", description = "Arquivo CSV (separador ;)",
            content = @Content(mediaType = "text/csv", schema = @Schema(type = "string", format = "binary")))
    @Operation(summary = "Movimentações em CSV", description = "Mesmos filtros do histórico, sem paginação.")
    public ResponseEntity<byte[]> movimentacoes(
            @Parameter(description = "Filtra por pastilha; ausente traz todas") @RequestParam(required = false) Long pastilhaId,
            @Parameter(description = "Data inicial (aaaa-mm-dd)")
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate de,
            @Parameter(description = "Data final (aaaa-mm-dd)")
            @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate ate) {
        return arquivo("movimentacoes-" + LocalDate.now() + ".csv", service.movimentacoes(pastilhaId, de, ate));
    }

    private ResponseEntity<byte[]> arquivo(String nome, byte[] conteudo) {
        return ResponseEntity.ok()
                .contentType(CSV)
                .header(HttpHeaders.CONTENT_DISPOSITION,
                        ContentDisposition.attachment().filename(nome).build().toString())
                .body(conteudo);
    }
}
