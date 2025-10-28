# Chunking de Texto e Inserção na Base de Dados
# Stage 3: Text Chunking, Cleaning & Metadata Extraction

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
log_file <- "data/extraction_full_2025-10-20.csv"

# Função para limpar texto
clean_text <- function(text) {
  # Remover copyright headers repetidos
  text <- str_remove_all(
    text,
    "Os direitos de propriedade intelectual de todos os conteúdos do Público.*?Público – Comunicação Social, S\\.A\\."
  )

  # Remover linha do rodapé com "ípsilon | Sexta-feira"
  text <- str_remove_all(
    text,
    "\\d+\\s*\\|\\s*ípsilon\\s*\\|\\s*Sexta-feira.*?\\d{4}"
  )

  # Remover ficha técnica repetida
  text <- str_remove_all(
    text,
    "FICHA TÉCNICA:.*?DESIGNERS.*?(?=\\n|$)"
  )

  # Normalizar espaços em branco excessivos
  text <- str_replace_all(text, "\\s{3,}", "\n\n") # 3+ espaços → 2 quebras
  text <- str_replace_all(text, "\\n{3,}", "\n\n") # 3+ quebras → 2 quebras
  text <- str_trim(text)

  return(text)
}

# Função para dividir texto em chunks preservando frases
chunk_text <- function(text, target_chars = 2500, overlap_chars = 400) {
  # Limpar primeiro
  text <- clean_text(text)

  # Dividir em frases (heurística simples para português)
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

      # Começar novo chunk com overlap
      current_chunk <- paste(overlap_buffer, sentence, sep = " ")
    }
  }

  # Adicionar último chunk
  if (nchar(current_chunk) > 100) {
    chunks <- append(chunks, str_trim(current_chunk))
  }

  return(chunks)
}

# Conectar à base de dados Supabase
cat("=== CONECTANDO AO SUPABASE ===\n")

con <- tryCatch(
  {
    dbConnect(
      Postgres(),
      dbname = Sys.getenv("SUPABASE_DB", "postgres"),
      host = Sys.getenv("SUPABASE_HOST"),
      port = as.integer(Sys.getenv("SUPABASE_PORT", "5432")),
      user = Sys.getenv("SUPABASE_USER"),
      password = Sys.getenv("SUPABASE_PASSWORD"),
      sslmode = "require"
    )
  },
  error = function(e) {
    stop(glue(
      "Erro ao conectar ao Supabase: {e$message}\n\nVerifica as credenciais no .env"
    ))
  }
)

cat("✓ Conectado ao Supabase\n\n")

# Verificar se tabelas existem
tables <- dbListTables(con)
if (!all(c("pdfs", "chunks") %in% tables)) {
  stop(
    "Tabelas 'pdfs' e 'chunks' não encontradas! Executa o schema.sql primeiro."
  )
}

# Carregar log de extração
cat("=== CARREGANDO LOG DE EXTRAÇÃO ===\n")
extraction_log <- read_csv(log_file, show_col_types = FALSE)

cat(glue("Total de PDFs para processar: {nrow(extraction_log)}\n"))
cat(glue("PDFs com sucesso: {sum(extraction_log$success)}\n\n"))

# Filtrar apenas PDFs bem-sucedidos
pdfs_to_process <- extraction_log %>%
  filter(success == TRUE) %>%
  mutate(year = year(date))

# Processar PDFs e criar chunks
cat("=== PROCESSANDO PDFs E CRIANDO CHUNKS ===\n")

start_time <- Sys.time()
total_chunks_created <- 0
pdfs_processed <- 0

for (i in 1:nrow(pdfs_to_process)) {
  pdf_row <- pdfs_to_process[i, ]
  pdf_path <- pdf_row$file_path

  # Progress bar
  if (i %% 10 == 0 || i == nrow(pdfs_to_process)) {
    progresso <- round(i / nrow(pdfs_to_process) * 100)
    elapsed <- as.numeric(difftime(Sys.time(), start_time, units = "secs"))
    rate <- i / elapsed
    eta_secs <- (nrow(pdfs_to_process) - i) / rate
    eta <- sprintf(
      "%02d:%02d:%02d",
      floor(eta_secs / 3600),
      floor((eta_secs %% 3600) / 60),
      floor(eta_secs %% 60)
    )
    cat(sprintf(
      "\r[%d%%] %d/%d PDFs | Chunks: %d | ETA: %s",
      progresso,
      i,
      nrow(pdfs_to_process),
      total_chunks_created,
      eta
    ))
  }

  tryCatch(
    {
      # Verificar se PDF já foi processado
      existing_pdf <- dbGetQuery(
        con,
        "SELECT id FROM pdfs WHERE file_path = $1",
        params = list(pdf_path)
      )

      if (nrow(existing_pdf) > 0) {
        # PDF já existe, skip
        next
      }

      # Inserir PDF na tabela
      pdf_id <- dbGetQuery(
        con,
        "INSERT INTO pdfs (file_path, date, year, pages, extraction_quality, total_chars)
         VALUES ($1, $2, $3, $4, $5, $6)
         RETURNING id",
        params = list(
          pdf_path,
          as.character(pdf_row$date),
          pdf_row$year,
          pdf_row$pages,
          pdf_row$quality_score,
          pdf_row$total_chars
        )
      )$id

      # Extrair texto página por página
      texto_por_pagina <- pdf_text(pdf_path)

      # Processar cada página e coletar todos os chunks
      all_chunks <- list()
      chunk_index <- 1

      for (page_num in seq_along(texto_por_pagina)) {
        texto_pagina <- texto_por_pagina[page_num]

        # Criar chunks desta página
        chunks_pagina <- chunk_text(texto_pagina)

        # Coletar chunks para inserção em batch
        for (chunk_content in chunks_pagina) {
          if (nchar(chunk_content) > 100) {
            # Apenas chunks com conteúdo substancial
            all_chunks[[length(all_chunks) + 1]] <- list(
              pdf_id = pdf_id,
              chunk_index = chunk_index,
              content = chunk_content,
              page_number = page_num,
              char_count = nchar(chunk_content)
            )
            chunk_index <- chunk_index + 1
          }
        }
      }

      # Inserir todos os chunks de uma vez (BATCH INSERT - muito mais rápido!)
      if (length(all_chunks) > 0) {
        chunks_df <- bind_rows(all_chunks)
        dbWriteTable(con, "chunks", chunks_df, append = TRUE, row.names = FALSE)
        total_chunks_created <- total_chunks_created + nrow(chunks_df)
      }

      pdfs_processed <- pdfs_processed + 1
    },
    error = function(e) {
      cat(glue("\n⚠ Erro ao processar {pdf_path}: {e$message}\n"))
    }
  )
}

cat("\n\n")

# Estatísticas finais
cat("=== ESTATÍSTICAS FINAIS ===\n")

stats <- dbGetQuery(
  con,
  "
  SELECT
    COUNT(DISTINCT p.id) as total_pdfs,
    COUNT(c.id) as total_chunks,
    AVG(c.char_count) as avg_chunk_size,
    MIN(p.date) as earliest_date,
    MAX(p.date) as latest_date
  FROM pdfs p
  LEFT JOIN chunks c ON p.id = c.pdf_id
"
)

cat(glue("PDFs processados: {pdfs_processed}\n"))
cat(glue("Chunks criados: {total_chunks_created}\n"))
cat(glue(
  "Tamanho médio do chunk: {round(stats$avg_chunk_size, 0)} caracteres\n"
))
cat(glue("Período: {stats$earliest_date} até {stats$latest_date}\n\n"))

# Stats por ano
stats_ano <- dbGetQuery(
  con,
  "
  SELECT
    p.year,
    COUNT(DISTINCT p.id) as pdfs,
    COUNT(c.id) as chunks,
    AVG(c.char_count) as avg_chunk_size
  FROM pdfs p
  LEFT JOIN chunks c ON p.id = c.pdf_id
  GROUP BY p.year
  ORDER BY p.year
"
)

cat("Chunks por ano:\n")
print(stats_ano, n = Inf)

cat("\n✓ Processamento completo!\n")
cat("\n=== PRÓXIMO PASSO ===\n")
cat("Agora podes executar 04_generate_embeddings.R para gerar os embeddings.\n")
cat("Certifica-te que tens a OPENAI_API_KEY no ficheiro .env\n")

# Fechar conexão
dbDisconnect(con)
