# Chunking de Texto a partir de OLMoCR Markdown - VERSÃO OLMoCR
# Stage 3: Parse OLMoCR markdown files and create chunks for database
#
# Diferenças vs v2:
# - Lê de ficheiros markdown em data/olmocr_markdown/
# - Extrai metadata de cada página (language, rotation, is_table, is_diagram)
# - Converte markdown para plain text
# - Preserva page numbers da estrutura do markdown
# - Chunking com 2,500 chars target, 400 chars overlap

# Desativar proxy
Sys.unsetenv("http_proxy")
Sys.unsetenv("https_proxy")
Sys.unsetenv("HTTP_PROXY")
Sys.unsetenv("HTTPS_PROXY")

library(tidyverse)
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
olmocr_dir <- "data/olmocr_markdown"
target_chars <- 2500
overlap_chars <- 400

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

# Função para extrair data do nome do ficheiro
extract_date_from_filename <- function(filename) {
  # Pattern: Y_YYYY_MM_DD.md
  matches <- str_match(filename, "Y_(\\d{4})_(\\d{2})_(\\d{2})\\.md")
  if (is.na(matches[1, 1])) {
    return(NA)
  }
  year <- matches[1, 2]
  month <- matches[1, 3]
  day <- matches[1, 4]
  as.Date(glue("{year}-{month}-{day}"))
}

# Função para parsear um ficheiro markdown OLMoCR
parse_olmocr_markdown <- function(file_path) {
  lines <- readLines(file_path, warn = FALSE, encoding = "UTF-8")

  pages <- list()
  current_page <- NULL
  current_metadata <- list()
  current_content <- c()

  for (line in lines) {
    # Detectar início de página
    if (str_detect(line, "^<!-- Page \\d+ -->$")) {
      # Guardar página anterior se existir
      if (!is.null(current_page)) {
        pages[[length(pages) + 1]] <- list(
          page_number = current_page,
          metadata = current_metadata,
          content = paste(current_content, collapse = "\n")
        )
      }

      # Extrair número da página
      page_num <- as.integer(str_match(line, "<!-- Page (\\d+) -->")[1, 2])
      current_page <- page_num
      current_metadata <- list()
      current_content <- c()
      next
    }

    # Detectar metadata YAML
    if (str_detect(line, "^(primary_language|is_rotation_valid|rotation_correction|is_table|is_diagram):")) {
      parts <- str_split(line, ":\\s*", n = 2)[[1]]
      if (length(parts) == 2) {
        key <- str_trim(parts[1])
        value <- str_trim(parts[2])
        current_metadata[[key]] <- value
      }
      next
    }

    # Ignorar linhas de separação YAML
    if (str_detect(line, "^---$")) {
      next
    }

    # Ignorar linhas vazias no início
    if (length(current_content) == 0 && str_trim(line) == "") {
      next
    }

    # Acumular conteúdo
    current_content <- c(current_content, line)
  }

  # Guardar última página
  if (!is.null(current_page)) {
    pages[[length(pages) + 1]] <- list(
      page_number = current_page,
      metadata = current_metadata,
      content = paste(current_content, collapse = "\n")
    )
  }

  return(pages)
}

# Função para limpar texto (remover markdown e elementos indesejados)
clean_text <- function(text) {
  # Remover headers markdown (##, ###, etc)
  text <- str_replace_all(text, "^#+\\s+", "")

  # Remover bold/italic markdown (**text**, *text*)
  text <- str_replace_all(text, "\\*\\*([^*]+)\\*\\*", "\\1")
  text <- str_replace_all(text, "\\*([^*]+)\\*", "\\1")

  # Remover copyright headers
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
chunk_text <- function(text, page_number) {
  # Limpar primeiro
  text <- clean_text(text)

  # Se texto ficou muito curto após limpeza, ignorar
  if (nchar(text) < 100) {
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
        chunks[[length(chunks) + 1]] <- list(
          content = str_trim(current_chunk),
          page_number = page_number,
          char_count = nchar(str_trim(current_chunk))
        )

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
    chunks[[length(chunks) + 1]] <- list(
      content = str_trim(current_chunk),
      page_number = page_number,
      char_count = nchar(str_trim(current_chunk))
    )
  }

  return(chunks)
}

# Encontrar todos os ficheiros markdown
cat("=== PROCURANDO FICHEIROS MARKDOWN ===\n")
md_files <- list.files(
  olmocr_dir,
  pattern = "Y_\\d{4}_\\d{2}_\\d{2}\\.md$",
  full.names = TRUE,
  recursive = TRUE
)

cat(glue("Total de ficheiros markdown encontrados: {length(md_files)}\n\n"))

# Estatísticas
total_pages_processed <- 0
total_pages_skipped <- 0
total_chunks_created <- 0
total_files <- length(md_files)

start_time <- Sys.time()

cat("=== PROCESSANDO FICHEIROS MARKDOWN ===\n")
cat(glue("Target: {target_chars} chars/chunk, overlap: {overlap_chars} chars\n\n"))

for (i in 1:total_files) {
  md_path <- md_files[i]
  md_filename <- basename(md_path)

  # Progress bar
  if (i %% 25 == 0 || i == total_files) {
    progresso <- round(i / total_files * 100)
    elapsed <- as.numeric(difftime(Sys.time(), start_time, units = "secs"))
    rate <- i / elapsed
    eta_secs <- (total_files - i) / rate
    eta <- sprintf(
      "%02d:%02d:%02d",
      floor(eta_secs / 3600),
      floor((eta_secs %% 3600) / 60),
      floor(eta_secs %% 60)
    )
    cat(sprintf(
      "\r[%d%%] %d/%d Files | Chunks: %d | Pages: %d | ETA: %s",
      progresso,
      i,
      total_files,
      total_chunks_created,
      total_pages_processed,
      eta
    ))
  }

  # Extrair data do nome do ficheiro
  pdf_date <- extract_date_from_filename(md_filename)
  if (is.na(pdf_date)) {
    cat(glue("\n⚠ Não foi possível extrair data de: {md_filename}\n"))
    next
  }

  # Criar path do PDF original
  pdf_basename <- str_replace(md_filename, "\\.md$", ".pdf")
  pdf_path <- glue("pdfs/{year(pdf_date)}/{pdf_basename}")

  # Verificar se PDF já está na base de dados
  pdf_exists <- dbGetQuery(
    con,
    "SELECT id, pages FROM pdfs WHERE file_path = $1",
    params = list(pdf_path)
  )

  # Parsear markdown
  pages <- parse_olmocr_markdown(md_path)
  num_pages <- length(pages)

  if (nrow(pdf_exists) > 0) {
    pdf_id <- pdf_exists$id[1]

    # Atualizar número de páginas se necessário
    if (is.na(pdf_exists$pages[1]) || pdf_exists$pages[1] != num_pages) {
      dbExecute(
        con,
        "UPDATE pdfs SET pages = $1 WHERE id = $2",
        params = list(num_pages, pdf_id)
      )
    }
  } else {
    # Inserir PDF na base de dados
    result <- dbGetQuery(
      con,
      "INSERT INTO pdfs (file_path, date, year, pages)
       VALUES ($1, $2, $3, $4)
       ON CONFLICT (file_path) DO UPDATE
       SET pages = EXCLUDED.pages
       RETURNING id",
      params = list(
        pdf_path,
        pdf_date,
        year(pdf_date),
        num_pages
      )
    )
    pdf_id <- result$id[1]
  }

  # Processar cada página
  all_chunks <- list()
  chunk_index <- 1

  for (page in pages) {
    page_num <- page$page_number
    content <- page$content
    metadata <- page$metadata

    # Filtrar tabelas e diagramas (opcional - podes comentar se quiseres incluir)
    is_table <- ifelse(
      !is.null(metadata$is_table) && metadata$is_table == "True",
      TRUE,
      FALSE
    )
    is_diagram <- ifelse(
      !is.null(metadata$is_diagram) && metadata$is_diagram == "True",
      TRUE,
      FALSE
    )

    # Pular tabelas e diagramas (optional filter)
    # if (is_table || is_diagram) {
    #   total_pages_skipped <- total_pages_skipped + 1
    #   next
    # }

    total_pages_processed <- total_pages_processed + 1

    # Criar chunks para esta página
    chunks_pagina <- chunk_text(content, page_num)

    for (chunk_data in chunks_pagina) {
      all_chunks[[length(all_chunks) + 1]] <- list(
        pdf_id = pdf_id,
        chunk_index = chunk_index,
        content = chunk_data$content,
        page_number = chunk_data$page_number,
        char_count = chunk_data$char_count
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
cat(glue("Ficheiros processados: {total_files}\n"))
cat(glue("Páginas processadas: {total_pages_processed}\n"))
cat(glue("Páginas ignoradas: {total_pages_skipped}\n\n"))

cat(glue("Total de chunks criados: {total_chunks_created}\n"))
cat(glue(
  "Média de chunks por ficheiro: {round(total_chunks_created / total_files, 1)}\n"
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
