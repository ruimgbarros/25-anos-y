# Chunking de Texto com Filtragem de Qualidade - VERSÃO 2
# Stage 3: Quality-Filtered Text Chunking & Database Insertion
#
# Melhorias vs v1:
# - Usa quality scores do 02_extract_text_v2.R
# - Só processa páginas com quality >= 50
# - Limpeza de texto melhorada
# - Tracking de chunks filtrados vs aceites

# Desativar proxy
Sys.unsetenv("http_proxy")
Sys.unsetenv("https_proxy")
Sys.unsetenv("HTTP_PROXY")
Sys.unsetenv("HTTPS_PROXY")

library(tidyverse)
library(pdftools)
library(tokenizers)
library(glue)
library(DBI)
library(RPostgres)

# Carregar variáveis de ambiente
if (!file.exists(".env")) {
  stop("Ficheiro .env não encontrado! Adiciona as credenciais do Supabase.")
}

# Ler .env
env_lines <- readLines(".env")
for (line in env_lines) {
  if (grepl("^SUPABASE_", line) && !grepl("^#", line)) {
    parts <- strsplit(line, "=")[[1]]
    if (length(parts) >= 2) {
      key <- str_trim(parts[1])
      value <- str_trim(paste(parts[-1], collapse = "="))
      do.call(Sys.setenv, setNames(list(value), key))
    }
  }
}

# Configuração
pasta_pdfs <- "pdfs"
extraction_log_file <- "data/extraction_v2_full_2025-10-20.csv" # From 02_extract_text_v2.R
quality_threshold <- 50 # Páginas com score < 50 serão ignoradas

cat("=== CONECTANDO AO SUPABASE ===\n")

# Conectar à base de dados
con <- dbConnect(
  Postgres(),
  dbname = Sys.getenv("SUPABASE_DB", "postgres"),
  host = Sys.getenv("SUPABASE_HOST"),
  port = as.integer(Sys.getenv("SUPABASE_PORT", "5432")),
  user = Sys.getenv("SUPABASE_USER"),
  password = Sys.getenv("SUPABASE_PASSWORD"),
  sslmode = "require"
)

cat("✓ Conectado ao Supabase\n\n")

# Função aprimorada para limpar texto
clean_text <- function(text) {
  # Remover copyright headers (mais agressivo)
  text <- str_remove_all(
    text,
    "Os direitos de propriedade intelectual.*?Comunicação Social, S\\.A\\."
  )

  # Remover linha de propriedade intelectual simplificada
  text <- str_remove_all(
    text,
    "Os conteúdos disponibilizados ao Utilizador.*?S\\.A\\."
  )

  # Remover linha do rodapé completo
  text <- str_remove_all(
    text,
    "\\d+\\s*[|•]\\s*[Íí]psilon\\s*[|•]\\s*.*?\\d{4}"
  )

  # Remover apenas números de página isolados
  text <- str_remove_all(text, "^\\s*\\d+\\s*$")

  # Remover ficha técnica
  text <- str_remove_all(
    text,
    "FICHA TÉCNICA:.*?(?=\\n\\n|$)"
  )

  # Remover "Capa" isolado
  text <- str_remove_all(text, "^\\s*Capa\\s*$")

  # Normalizar espaços em branco
  text <- str_replace_all(text, "\\s{3,}", "\n\n")
  text <- str_replace_all(text, "\\n{3,}", "\n\n")
  text <- str_trim(text)

  return(text)
}

# Função para dividir texto em chunks preservando frases
chunk_text <- function(text, target_chars = 2500, overlap_chars = 400) {
  # Limpar primeiro
  text <- clean_text(text)

  # Se texto ficou muito curto após limpeza, ignorar
  if (nchar(text) < 200) {
    return(list())
  }

  # Dividir em frases (heurística para português)
  sentences <- text %>%
    str_split("(?<=[.!?])\\s+") %>%
    .[[1]]

  chunks <- list()
  current_chunk <- ""
  overlap_buffer <- ""

  for (sentence in sentences) {
    # Adicionar frase ao chunk atual
    test_chunk <- paste(current_chunk, sentence, sep = " ")

    if (nchar(test_chunk) < target_chars) {
      current_chunk <- test_chunk
    } else {
      # Chunk está cheio, guardar
      if (nchar(current_chunk) > 100) {
        # Mínimo 100 chars
        chunks <- append(chunks, str_trim(current_chunk))

        # Criar overlap: últimos N caracteres
        if (nchar(current_chunk) > overlap_chars) {
          overlap_buffer <- str_sub(current_chunk, -overlap_chars, -1)
        } else {
          overlap_buffer <- current_chunk
        }
      }

      # Iniciar novo chunk com overlap
      current_chunk <- paste(overlap_buffer, sentence, sep = " ")
    }
  }

  # Adicionar último chunk
  if (nchar(current_chunk) > 100) {
    chunks <- append(chunks, str_trim(current_chunk))
  }

  return(chunks)
}

# Carregar log de extração com quality scores
cat("=== CARREGANDO LOG DE EXTRAÇÃO V2 ===\n")

if (!file.exists(extraction_log_file)) {
  stop(glue("Log de extração não encontrado: {extraction_log_file}\n"))
  stop("Por favor, executa primeiro: Rscript 02_extract_text_v2.R")
}

df_extraction <- read_csv(extraction_log_file, show_col_types = FALSE)

cat(glue("Total de PDFs para processar: {nrow(df_extraction)}\n"))
cat(glue("PDFs com sucesso: {sum(df_extraction$success)}\n"))
cat(glue(
  "Quality score médio: {round(mean(df_extraction$overall_quality_score, na.rm = TRUE), 1)}/100\n\n"
))

# Filtrar apenas PDFs processados com sucesso
pdfs_sucesso <- df_extraction %>%
  filter(success == TRUE) %>%
  arrange(file_path)

cat("=== PROCESSANDO PDFs E CRIANDO CHUNKS ===\n")
cat(glue("Threshold de qualidade: {quality_threshold}/100\n"))
cat(glue("Páginas com score >= {quality_threshold} serão processadas\n\n"))

# Estatísticas
total_pages_processed <- 0
total_pages_skipped <- 0
total_chunks_created <- 0
total_pdfs <- nrow(pdfs_sucesso)

start_time <- Sys.time()

for (i in 1:total_pdfs) {
  pdf_row <- pdfs_sucesso[i, ]
  pdf_path <- pdf_row$file_path

  # Progress bar
  if (i %% 25 == 0 || i == total_pdfs) {
    progresso <- round(i / total_pdfs * 100)
    elapsed <- as.numeric(difftime(Sys.time(), start_time, units = "secs"))
    rate <- i / elapsed
    eta_secs <- (total_pdfs - i) / rate
    eta <- sprintf(
      "%02d:%02d:%02d",
      floor(eta_secs / 3600),
      floor((eta_secs %% 3600) / 60),
      floor(eta_secs %% 60)
    )
    cat(sprintf(
      "\r[%d%%] %d/%d PDFs | Chunks: %d | Skipped pages: %d | ETA: %s",
      progresso,
      i,
      total_pdfs,
      total_chunks_created,
      total_pages_skipped,
      eta
    ))
  }

  # Verificar se PDF já está na base de dados
  pdf_exists <- dbGetQuery(
    con,
    "SELECT id FROM pdfs WHERE file_path = $1",
    params = list(pdf_path)
  )

  if (nrow(pdf_exists) > 0) {
    pdf_id <- pdf_exists$id[1]
  } else {
    # Inserir PDF na base de dados
    dbExecute(
      con,
      "INSERT INTO pdfs (file_path, date, year, pages, extraction_quality)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (file_path) DO UPDATE
       SET extraction_quality = EXCLUDED.extraction_quality
       RETURNING id",
      params = list(
        pdf_path,
        pdf_row$date,
        year(pdf_row$date),
        pdf_row$pages,
        pdf_row$overall_quality_score
      )
    )

    # Buscar ID
    pdf_id <- dbGetQuery(
      con,
      "SELECT id FROM pdfs WHERE file_path = $1",
      params = list(pdf_path)
    )$id[1]
  }

  # Carregar scores de páginas
  year_val <- year(pdf_row$date)
  pdf_basename <- basename(pdf_path)
  scores_file <- glue(
    "data/extracted_text_v2/{year_val}/{str_replace(pdf_basename, '.pdf$', '_scores.csv')}"
  )

  if (!file.exists(scores_file)) {
    # Se não tiver scores, pular
    next
  }

  page_scores <- read_csv(scores_file, show_col_types = FALSE)

  # Extrair texto página por página
  texto_por_pagina <- pdf_text(pdf_path)

  # Coletar todos os chunks para batch insert
  all_chunks <- list()
  chunk_index <- 1

  for (page_num in 1:length(texto_por_pagina)) {
    # Verificar quality score da página
    page_score <- page_scores$score[page_num]

    if (is.na(page_score) || page_score < quality_threshold) {
      # Pular página de baixa qualidade
      total_pages_skipped <- total_pages_skipped + 1
      next
    }

    total_pages_processed <- total_pages_processed + 1

    # Processar página
    texto_pagina <- texto_por_pagina[page_num]
    chunks_pagina <- chunk_text(texto_pagina)

    for (chunk_content in chunks_pagina) {
      all_chunks[[length(all_chunks) + 1]] <- list(
        pdf_id = pdf_id,
        chunk_index = chunk_index,
        content = chunk_content,
        page_number = page_num,
        char_count = nchar(chunk_content)
      )
      chunk_index <- chunk_index + 1
      total_chunks_created <- total_chunks_created + 1
    }
  }

  # BATCH INSERT (muito mais rápido)
  if (length(all_chunks) > 0) {
    chunks_df <- bind_rows(all_chunks)
    dbWriteTable(con, "chunks", chunks_df, append = TRUE, row.names = FALSE)
  }
}

cat("\n\n")

# Estatísticas finais
cat("=== ESTATÍSTICAS FINAIS ===\n")
cat(glue("PDFs processados: {total_pdfs}\n"))
cat(glue("Páginas processadas: {total_pages_processed}\n"))
cat(glue("Páginas ignoradas (baixa qualidade): {total_pages_skipped}\n"))
cat(glue(
  "Percentagem de páginas aproveitadas: {round(total_pages_processed / (total_pages_processed + total_pages_skipped) * 100, 1)}%\n\n"
))

cat(glue("Total de chunks criados: {total_chunks_created}\n"))
cat(glue(
  "Média de chunks por PDF: {round(total_chunks_created / total_pdfs, 1)}\n"
))

# Estatísticas da base de dados
db_stats <- dbGetQuery(
  con,
  "
  SELECT
    COUNT(*)::int as total_chunks,
    AVG(char_count)::int as avg_chunk_size,
    MIN(char_count)::int as min_chunk_size,
    MAX(char_count)::int as max_chunk_size
  FROM chunks
"
)

cat("\n=== ESTATÍSTICAS NA BASE DE DADOS ===\n")
cat(glue("Total de chunks: {db_stats$total_chunks}\n"))
cat(glue("Tamanho médio: {db_stats$avg_chunk_size} caracteres\n"))
cat(glue("Tamanho mínimo: {db_stats$min_chunk_size} caracteres\n"))
cat(glue("Tamanho máximo: {db_stats$max_chunk_size} caracteres\n\n"))

# Chunks por ano
chunks_por_ano <- dbGetQuery(
  con,
  "
  SELECT
    p.year,
    COUNT(c.id)::int as num_chunks,
    AVG(c.char_count)::int as avg_size
  FROM chunks c
  JOIN pdfs p ON c.pdf_id = p.id
  GROUP BY p.year
  ORDER BY p.year
"
)

cat("Chunks por ano:\n")
print(chunks_por_ano, n = Inf)

# Desconectar
dbDisconnect(con)

cat("\n✓ Chunking completo!\n")
cat("\n=== PRÓXIMO PASSO ===\n")
cat("Agora podes gerar embeddings:\n")
cat("  Rscript 04_generate_embeddings_fast.R\n")
