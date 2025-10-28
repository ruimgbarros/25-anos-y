# Extração de Texto dos PDFs do Y (Ípsilon)
# Stage 1: PDF Text Extraction & Quality Assessment

# Desativar proxy
Sys.unsetenv("http_proxy")
Sys.unsetenv("https_proxy")
Sys.unsetenv("HTTP_PROXY")
Sys.unsetenv("HTTPS_PROXY")

library(tidyverse)
library(pdftools)
library(glue)

# Configuração
pasta_pdfs <- "pdfs"
pasta_output <- "data"
dir.create(pasta_output, showWarnings = FALSE, recursive = TRUE)

# Função para extrair texto de um PDF
extrair_texto_pdf <- function(caminho_pdf) {
  resultado <- list(
    file_path = caminho_pdf,
    success = FALSE,
    pages = 0,
    total_chars = 0,
    avg_chars_per_page = 0,
    quality_score = 0,
    needs_ocr = FALSE,
    error_message = NA,
    text = NA
  )

  tryCatch({
    # Extrair informação do PDF
    info <- pdf_info(caminho_pdf)
    resultado$pages <- info$pages

    # Extrair texto
    texto <- pdf_text(caminho_pdf)
    resultado$text <- paste(texto, collapse = "\n\n")

    # Calcular métricas de qualidade
    chars_per_page <- sapply(texto, nchar)
    resultado$total_chars <- sum(chars_per_page)
    resultado$avg_chars_per_page <- mean(chars_per_page)

    # Quality score baseado em:
    # 1. Caracteres por página (digital-born tem >1000, scanned tem <500)
    # 2. Proporção de caracteres válidos vs garbled

    # Detectar se precisa OCR (texto muito curto ou garbled)
    if (resultado$avg_chars_per_page < 500) {
      resultado$needs_ocr <- TRUE
      resultado$quality_score <- resultado$avg_chars_per_page / 500 # 0-1 scale
    } else {
      # Boa qualidade
      resultado$quality_score <- min(1.0, resultado$avg_chars_per_page / 2000)
    }

    resultado$success <- TRUE

  }, error = function(e) {
    resultado$error_message <- e$message
    resultado$success <- FALSE
  })

  return(resultado)
}

# Função para extrair data do nome do ficheiro
extrair_data_ficheiro <- function(caminho) {
  # Formato: pdfs/YYYY/Y_YYYY_MM_DD.pdf
  filename <- basename(caminho)

  # Extrair partes da data
  parts <- str_match(filename, "Y_(\\d{4})_(\\d{2})_(\\d{2})\\.pdf")

  if (!is.na(parts[1])) {
    ano <- parts[2]
    mes <- parts[3]
    dia <- parts[4]
    return(as.Date(glue("{ano}-{mes}-{dia}")))
  }

  return(NA)
}

# Descobrir todos os PDFs
cat("=== DESCOBRINDO PDFs ===\n")
todos_pdfs <- list.files(
  pasta_pdfs,
  pattern = "\\.pdf$",
  full.names = TRUE,
  recursive = TRUE
)

cat(glue("Total de PDFs encontrados: {length(todos_pdfs)}\n\n"))

# Sample: testar 5 PDFs de cada ano para avaliar qualidade
cat("=== AMOSTRA: Testando PDFs de diferentes anos ===\n")
anos_teste <- c(2004, 2007, 2013, 2019, 2025)
pdfs_amostra <- c()

for (ano in anos_teste) {
  pdfs_ano <- todos_pdfs[str_detect(todos_pdfs, as.character(ano))]
  if (length(pdfs_ano) > 0) {
    # Pegar até 3 PDFs deste ano
    pdfs_amostra <- c(pdfs_amostra, head(pdfs_ano, 3))
  }
}

cat(glue("PDFs na amostra: {length(pdfs_amostra)}\n\n"))

# Testar amostra
resultados_amostra <- list()

for (i in seq_along(pdfs_amostra)) {
  pdf_path <- pdfs_amostra[i]
  cat(glue("[{i}/{length(pdfs_amostra)}] Processando {basename(pdf_path)}...\n"))

  resultado <- extrair_texto_pdf(pdf_path)
  resultado$date <- extrair_data_ficheiro(pdf_path)
  resultados_amostra[[i]] <- resultado

  if (resultado$success) {
    cat(glue("  ✓ {resultado$pages} páginas, {resultado$total_chars} chars, "))
    cat(glue("qualidade: {round(resultado$quality_score, 2)}, "))
    cat(glue("OCR needed: {resultado$needs_ocr}\n"))
  } else {
    cat(glue("  ✗ Erro: {resultado$error_message}\n"))
  }
}

# Converter para data frame
df_amostra <- map_df(resultados_amostra, function(r) {
  tibble(
    file_path = r$file_path,
    date = r$date,
    success = r$success,
    pages = r$pages,
    total_chars = r$total_chars,
    avg_chars_per_page = r$avg_chars_per_page,
    quality_score = r$quality_score,
    needs_ocr = r$needs_ocr,
    error_message = r$error_message
  )
})

# Análise da amostra
cat("\n=== ANÁLISE DA AMOSTRA ===\n")
cat(glue("Sucessos: {sum(df_amostra$success)} / {nrow(df_amostra)}\n"))
cat(glue("Taxa de sucesso: {round(sum(df_amostra$success) / nrow(df_amostra) * 100, 1)}%\n"))
cat(glue("PDFs precisando OCR: {sum(df_amostra$needs_ocr, na.rm = TRUE)}\n"))
cat(glue("Qualidade média: {round(mean(df_amostra$quality_score, na.rm = TRUE), 2)}\n"))
cat(glue("Chars médios/página: {round(mean(df_amostra$avg_chars_per_page, na.rm = TRUE), 0)}\n\n"))

# Qualidade por ano
if (any(!is.na(df_amostra$date))) {
  qualidade_por_ano <- df_amostra %>%
    filter(!is.na(date)) %>%
    mutate(year = year(date)) %>%
    group_by(year) %>%
    summarise(
      pdfs = n(),
      avg_quality = mean(quality_score, na.rm = TRUE),
      avg_chars = mean(avg_chars_per_page, na.rm = TRUE),
      needs_ocr_count = sum(needs_ocr, na.rm = TRUE)
    ) %>%
    arrange(year)

  cat("Qualidade por ano (amostra):\n")
  print(qualidade_por_ano)
}

# Guardar resultados da amostra
write_csv(df_amostra, glue("{pasta_output}/extraction_sample_{today()}.csv"))
cat(glue("\n✓ Resultados da amostra guardados em {pasta_output}/extraction_sample_{today()}.csv\n"))

# Processar todos os PDFs
cat("\n=== PROCESSANDO TODOS OS PDFs ===\n")
resultados_completos <- list()

pb_start <- Sys.time()

for (i in seq_along(todos_pdfs)) {
  pdf_path <- todos_pdfs[i]

  # Barra de progresso
  if (i %% 50 == 0 || i == length(todos_pdfs)) {
    progresso <- round(i / length(todos_pdfs) * 100)
    elapsed <- as.numeric(difftime(Sys.time(), pb_start, units = "secs"))
    rate <- i / elapsed
    eta_secs <- (length(todos_pdfs) - i) / rate
    eta <- sprintf(
      "%02d:%02d:%02d",
      floor(eta_secs / 3600),
      floor((eta_secs %% 3600) / 60),
      floor(eta_secs %% 60)
    )
    cat(sprintf("\r[%d%%] %d/%d PDFs | ETA: %s", progresso, i, length(todos_pdfs), eta))
  }

  resultado <- extrair_texto_pdf(pdf_path)
  resultado$date <- extrair_data_ficheiro(pdf_path)
  resultados_completos[[i]] <- resultado

  # Salvar texto extraído em arquivo separado
  if (resultado$success && !is.na(resultado$text)) {
    # Criar estrutura de pastas para textos extraídos
    ano <- year(resultado$date)
    pasta_texto_ano <- file.path(pasta_output, "extracted_text", ano)
    dir.create(pasta_texto_ano, showWarnings = FALSE, recursive = TRUE)

    # Nome do arquivo de texto
    texto_file <- file.path(
      pasta_texto_ano,
      str_replace(basename(pdf_path), "\\.pdf$", ".txt")
    )

    # Salvar texto
    writeLines(resultado$text, texto_file)
  }
}

cat("\n\n")

# Converter para data frame
df_completo <- map_df(resultados_completos, function(r) {
  tibble(
    file_path = r$file_path,
    date = r$date,
    success = r$success,
    pages = r$pages,
    total_chars = r$total_chars,
    avg_chars_per_page = r$avg_chars_per_page,
    quality_score = r$quality_score,
    needs_ocr = r$needs_ocr,
    error_message = r$error_message
  )
})

# Estatísticas finais
cat("\n=== ESTATÍSTICAS FINAIS ===\n")
cat(glue("Total processado: {nrow(df_completo)}\n"))
cat(glue("Sucessos: {sum(df_completo$success)}\n"))
cat(glue("Falhas: {sum(!df_completo$success)}\n"))
cat(glue("Taxa de sucesso: {round(sum(df_completo$success) / nrow(df_completo) * 100, 1)}%\n"))
cat(glue("PDFs precisando OCR: {sum(df_completo$needs_ocr, na.rm = TRUE)}\n"))
cat(glue("Qualidade média: {round(mean(df_completo$quality_score, na.rm = TRUE), 2)}\n\n"))

# Estatísticas por ano
stats_por_ano <- df_completo %>%
  filter(!is.na(date)) %>%
  mutate(year = year(date)) %>%
  group_by(year) %>%
  summarise(
    pdfs = n(),
    success_rate = round(sum(success) / n() * 100, 1),
    avg_pages = round(mean(pages, na.rm = TRUE), 1),
    avg_quality = round(mean(quality_score, na.rm = TRUE), 2),
    total_chars = sum(total_chars, na.rm = TRUE)
  ) %>%
  arrange(year)

cat("Estatísticas por ano:\n")
print(stats_por_ano, n = Inf)

# Guardar log completo
write_csv(df_completo, glue("{pasta_output}/extraction_full_{today()}.csv"))
cat(glue("\n✓ Log completo guardado em {pasta_output}/extraction_full_{today()}.csv\n"))

cat("\n=== TEXTOS EXTRAÍDOS ===\n")
cat(glue("Textos guardados em: {pasta_output}/extracted_text/YYYY/\n"))
cat(glue("Total de arquivos de texto criados: {sum(df_completo$success)}\n"))
