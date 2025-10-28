# Extração de Texto dos PDFs do Y (Ípsilon) - VERSÃO 2
# Stage 1: PDF Text Extraction with Advanced Quality Assessment
#
# Melhorias vs v1:
# - Scoring de qualidade mais sofisticado (0-100)
# - Detecção de cinema listings, tabelas, horários
# - Análise de conteúdo por página
# - Filtragem de páginas problemáticas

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

# Função para calcular qualidade de uma página de texto
calcular_qualidade_pagina <- function(texto_pagina) {
  if (is.na(texto_pagina) || nchar(texto_pagina) == 0) {
    return(0)
  }

  score <- 100  # Começar com score perfeito

  # Limpar texto para análise
  texto_clean <- str_to_lower(texto_pagina)

  # PENALIDADE 1: Muitos números (indicativo de horários/tabelas)
  # Contar dígitos vs total de caracteres
  num_digits <- str_count(texto_pagina, "\\d")
  num_chars <- nchar(gsub("\\s", "", texto_pagina))  # Sem espaços

  if (num_chars > 0) {
    digit_ratio <- num_digits / num_chars

    if (digit_ratio > 0.4) {
      score <- score - 60  # Muito provável ser tabela/horários
    } else if (digit_ratio > 0.25) {
      score <- score - 30  # Possível listing
    }
  }

  # PENALIDADE 2: Padrões de cinema (horários tipo "15h30", "21h", etc)
  # Padrão: números seguidos de "h" ou ":"
  cinema_patterns <- str_count(texto_clean, "\\d{1,2}h\\d{0,2}|\\d{1,2}:\\d{2}")

  if (cinema_patterns > 20) {
    score <- score - 50  # Definitivamente horários de cinema
  } else if (cinema_patterns > 10) {
    score <- score - 25
  }

  # PENALIDADE 3: Linhas muito curtas (tabelas/colunas estreitas)
  linhas <- str_split(texto_pagina, "\\n")[[1]]
  linhas <- linhas[nchar(linhas) > 0]  # Remover linhas vazias

  if (length(linhas) > 0) {
    avg_line_length <- mean(nchar(linhas))

    if (avg_line_length < 20) {
      score <- score - 40  # Linhas muito curtas = tabelas/listings
    } else if (avg_line_length < 40) {
      score <- score - 15
    }
  }

  # PENALIDADE 4: Padrões repetitivos (tipo "Sala 1:", "5ª 6ª")
  # Cinema listings têm muitas repetições
  repeated_patterns <- c(
    "sala \\d+",
    "\\d+ª \\d+ª",
    "sábado domingo",
    "lusomundo",
    "castello lopes",
    "medeia"
  )

  for (pattern in repeated_patterns) {
    count <- str_count(texto_clean, pattern)
    if (count > 5) {
      score <- score - 20
      break  # Já penalizou, não precisa continuar
    }
  }

  # PENALIDADE 5: Copyright header (não é conteúdo útil)
  if (str_detect(texto_clean, "os direitos de propriedade intelectual")) {
    score <- score - 5  # Pequena penalidade, aparece em muitas páginas
  }

  # BONUS 1: Palavras portuguesas comuns em artigos
  palavras_artigo <- c("filme", "música", "livro", "artista", "director",
                       "história", "personagem", "obra", "autor", "teatro")

  palavra_count <- 0
  for (palavra in palavras_artigo) {
    if (str_detect(texto_clean, palavra)) {
      palavra_count <- palavra_count + 1
    }
  }

  if (palavra_count >= 3) {
    score <- score + 15  # Bom sinal de conteúdo editorial
  }

  # BONUS 2: Pontuação adequada (artigos têm frases completas)
  num_periods <- str_count(texto_pagina, "\\.")
  num_commas <- str_count(texto_pagina, ",")

  if (num_periods > 5 && num_commas > 5) {
    score <- score + 10  # Texto com estrutura de frases
  }

  # BONUS 3: Tamanho adequado (artigos têm conteúdo substantivo)
  if (nchar(texto_pagina) > 1500 && nchar(texto_pagina) < 8000) {
    score <- score + 10  # Tamanho típico de artigo
  }

  # Garantir que score fica entre 0-100
  score <- max(0, min(100, score))

  return(score)
}

# Função para extrair texto de um PDF com scoring por página
extrair_texto_pdf_v2 <- function(caminho_pdf) {
  resultado <- list(
    file_path = caminho_pdf,
    success = FALSE,
    pages = 0,
    total_chars = 0,
    avg_chars_per_page = 0,
    overall_quality_score = 0,
    good_pages = 0,  # Páginas com quality >= 50
    bad_pages = 0,   # Páginas com quality < 50
    needs_ocr = FALSE,
    error_message = NA,
    text = NA,
    page_scores = c()  # Vetor com score de cada página
  )

  tryCatch({
    # Extrair informação do PDF
    info <- pdf_info(caminho_pdf)
    resultado$pages <- info$pages

    # Extrair texto página por página
    texto_paginas <- pdf_text(caminho_pdf)

    # Calcular score para cada página
    page_scores <- sapply(texto_paginas, calcular_qualidade_pagina)
    resultado$page_scores <- page_scores

    # Estatísticas
    resultado$overall_quality_score <- mean(page_scores)
    resultado$good_pages <- sum(page_scores >= 50)
    resultado$bad_pages <- sum(page_scores < 50)

    # Texto completo
    resultado$text <- paste(texto_paginas, collapse = "\n\n")

    # Calcular métricas de caracteres
    chars_per_page <- sapply(texto_paginas, nchar)
    resultado$total_chars <- sum(chars_per_page)
    resultado$avg_chars_per_page <- mean(chars_per_page)

    # Detectar se precisa OCR
    if (resultado$avg_chars_per_page < 500) {
      resultado$needs_ocr <- TRUE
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

# Sample: testar 10 PDFs de diferentes anos
cat("=== AMOSTRA: Testando PDFs de diferentes anos ===\n")
anos_teste <- c(2004, 2007, 2013, 2019, 2025)
pdfs_amostra <- c()

for (ano in anos_teste) {
  pdfs_ano <- todos_pdfs[str_detect(todos_pdfs, as.character(ano))]
  if (length(pdfs_ano) > 0) {
    # Pegar 2 PDFs deste ano
    pdfs_amostra <- c(pdfs_amostra, head(pdfs_ano, 2))
  }
}

cat(glue("PDFs na amostra: {length(pdfs_amostra)}\n\n"))

# Testar amostra
resultados_amostra <- list()

for (i in seq_along(pdfs_amostra)) {
  pdf_path <- pdfs_amostra[i]
  cat(glue("[{i}/{length(pdfs_amostra)}] Processando {basename(pdf_path)}...\n"))

  resultado <- extrair_texto_pdf_v2(pdf_path)
  resultado$date <- extrair_data_ficheiro(pdf_path)
  resultados_amostra[[i]] <- resultado

  if (resultado$success) {
    cat(glue("  ✓ {resultado$pages} páginas\n"))
    cat(glue("    Quality score: {round(resultado$overall_quality_score, 1)}/100\n"))
    cat(glue("    Páginas boas: {resultado$good_pages} | Ruins: {resultado$bad_pages}\n"))
    cat(glue("    OCR needed: {resultado$needs_ocr}\n"))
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
    overall_quality_score = r$overall_quality_score,
    good_pages = r$good_pages,
    bad_pages = r$bad_pages,
    needs_ocr = r$needs_ocr
  )
})

# Análise da amostra
cat("\n=== ANÁLISE DA AMOSTRA ===\n")
cat(glue("Sucessos: {sum(df_amostra$success)} / {nrow(df_amostra)}\n"))
cat(glue("Quality score médio: {round(mean(df_amostra$overall_quality_score, na.rm = TRUE), 1)}/100\n"))
cat(glue("Páginas boas (score >= 50): {sum(df_amostra$good_pages, na.rm = TRUE)}\n"))
cat(glue("Páginas ruins (score < 50): {sum(df_amostra$bad_pages, na.rm = TRUE)}\n"))
cat(glue("PDFs precisando OCR: {sum(df_amostra$needs_ocr, na.rm = TRUE)}\n\n"))

# Pergunta ao usuário se quer continuar
cat("=== CONFIRMAÇÃO ===\n")
cat("Os resultados da amostra parecem bons?\n")
cat("Pressiona Enter para processar TODOS os PDFs ou Ctrl+C para cancelar...\n")
readline()

# Processar todos os PDFs
cat("\n=== PROCESSANDO TODOS OS PDFs ===\n")
resultados_completos <- list()

pb_start <- Sys.time()

for (i in seq_along(todos_pdfs)) {
  pdf_path <- todos_pdfs[i]

  # Barra de progresso
  if (i %% 25 == 0 || i == length(todos_pdfs)) {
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

  resultado <- extrair_texto_pdf_v2(pdf_path)
  resultado$date <- extrair_data_ficheiro(pdf_path)
  resultados_completos[[i]] <- resultado

  # Salvar texto extraído em arquivo separado (COM scores)
  if (resultado$success && !is.na(resultado$text)) {
    # Criar estrutura de pastas para textos extraídos
    ano <- year(resultado$date)
    pasta_texto_ano <- file.path(pasta_output, "extracted_text_v2", ano)
    dir.create(pasta_texto_ano, showWarnings = FALSE, recursive = TRUE)

    # Nome do arquivo de texto
    texto_file <- file.path(
      pasta_texto_ano,
      str_replace(basename(pdf_path), "\\.pdf$", ".txt")
    )

    # Salvar texto
    writeLines(resultado$text, texto_file)

    # Salvar scores das páginas (para debug/análise)
    scores_file <- file.path(
      pasta_texto_ano,
      str_replace(basename(pdf_path), "\\.pdf$", "_scores.csv")
    )

    write_csv(
      tibble(page = 1:length(resultado$page_scores), score = resultado$page_scores),
      scores_file
    )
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
    overall_quality_score = r$overall_quality_score,
    good_pages = r$good_pages,
    bad_pages = r$bad_pages,
    needs_ocr = r$needs_ocr
  )
})

# Estatísticas finais
cat("\n=== ESTATÍSTICAS FINAIS ===\n")
cat(glue("Total processado: {nrow(df_completo)}\n"))
cat(glue("Sucessos: {sum(df_completo$success)}\n"))
cat(glue("Falhas: {sum(!df_completo$success)}\n\n"))

cat(glue("Quality score médio: {round(mean(df_completo$overall_quality_score, na.rm = TRUE), 1)}/100\n"))
cat(glue("Total páginas boas (score >= 50): {sum(df_completo$good_pages, na.rm = TRUE)}\n"))
cat(glue("Total páginas ruins (score < 50): {sum(df_completo$bad_pages, na.rm = TRUE)}\n"))
cat(glue("Percentagem de páginas boas: {round(sum(df_completo$good_pages, na.rm = TRUE) / sum(df_completo$pages, na.rm = TRUE) * 100, 1)}%\n\n"))

cat(glue("PDFs precisando OCR: {sum(df_completo$needs_ocr, na.rm = TRUE)}\n\n"))

# Estatísticas por ano
stats_por_ano <- df_completo %>%
  filter(!is.na(date)) %>%
  mutate(year = year(date)) %>%
  group_by(year) %>%
  summarise(
    pdfs = n(),
    success_rate = round(sum(success) / n() * 100, 1),
    avg_pages = round(mean(pages, na.rm = TRUE), 1),
    avg_quality_score = round(mean(overall_quality_score, na.rm = TRUE), 1),
    total_good_pages = sum(good_pages, na.rm = TRUE),
    total_bad_pages = sum(bad_pages, na.rm = TRUE),
    pct_good_pages = round(total_good_pages / (total_good_pages + total_bad_pages) * 100, 1)
  ) %>%
  arrange(year)

cat("Estatísticas por ano:\n")
print(stats_por_ano, n = Inf)

# Guardar log completo
write_csv(df_completo, glue("{pasta_output}/extraction_v2_full_{today()}.csv"))
cat(glue("\n✓ Log completo guardado em {pasta_output}/extraction_v2_full_{today()}.csv\n"))

cat("\n=== TEXTOS EXTRAÍDOS ===\n")
cat(glue("Textos guardados em: {pasta_output}/extracted_text_v2/YYYY/\n"))
cat(glue("Scores guardados em: {pasta_output}/extracted_text_v2/YYYY/*_scores.csv\n"))
cat(glue("Total de arquivos criados: {sum(df_completo$success)}\n"))
