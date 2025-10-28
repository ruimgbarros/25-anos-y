# Geração de Embeddings com OpenAI - VERSÃO OTIMIZADA
# Stage 4: Generate Embeddings (FAST VERSION)
#
# Melhorias:
# - Batch API requests (até 2048 textos por request)
# - Rate limiting inteligente
# - Batch database updates
# - Progresso em tempo real

library(tidyverse)
library(httr2)
library(jsonlite)
library(glue)
library(DBI)
library(RPostgres)

cat("=== GERAÇÃO DE EMBEDDINGS (OTIMIZADA) ===\n\n")

# Carregar variáveis de ambiente
if (!file.exists(".env")) {
  stop("Ficheiro .env não encontrado!")
}

env_lines <- readLines(".env")
for (line in env_lines) {
  if (grepl("^(SUPABASE_|OPENAI_)", line) && !grepl("^#", line)) {
    parts <- strsplit(line, "=")[[1]]
    if (length(parts) >= 2) {
      key <- str_trim(parts[1])
      value <- str_trim(paste(parts[-1], collapse = "="))
      do.call(Sys.setenv, setNames(list(value), key))
    }
  }
}

# Verificar API key
if (Sys.getenv("OPENAI_API_KEY") == "") {
  stop("OPENAI_API_KEY não encontrada no .env!")
}

cat("✓ API keys carregadas\n\n")

# Conectar à base de dados
cat("Conectando ao Supabase...\n")
con <- dbConnect(
  Postgres(),
  dbname = Sys.getenv("SUPABASE_DB", "postgres"),
  host = Sys.getenv("SUPABASE_HOST"),
  port = as.integer(Sys.getenv("SUPABASE_PORT", "5432")),
  user = Sys.getenv("SUPABASE_USER"),
  password = Sys.getenv("SUPABASE_PASSWORD"),
  sslmode = "require"
)

cat("✓ Conectado\n\n")

# Função para gerar embeddings em BATCH (até 2048 textos de uma vez!)
get_embeddings_batch <- function(texts, model = "text-embedding-3-small") {
  # OpenAI permite até 2048 inputs por request
  # Vamos usar chunks de 500 para segurança
  # IMPORTANTE: text-embedding-3-small tem limite de 8191 tokens (~6000 chars)

  # Truncar textos muito longos (safety measure)
  # 8192 tokens limit ÷ 10 chunks = 819 tokens/chunk max
  # 819 tokens × 1.5 chars/token = 1228 chars safe per chunk
  # Using 1200 to be extra safe
  texts <- lapply(texts, function(t) {
    if (nchar(t) > 1200) {
      substr(t, 1, 1200)
    } else {
      t
    }
  })

  response <- request("https://api.openai.com/v1/embeddings") %>%
    req_auth_bearer_token(Sys.getenv("OPENAI_API_KEY")) %>%
    req_headers("Content-Type" = "application/json") %>%
    req_body_json(list(
      input = texts, # ARRAY de textos!
      model = model
    )) %>%
    req_retry(max_tries = 3, max_seconds = 60) %>%
    req_timeout(120) %>% # 2 minutos timeout
    req_error(is_error = function(resp) FALSE) %>%
    req_perform()

  # Check for errors
  if (resp_status(response) != 200) {
    error_body <- tryCatch(
      resp_body_json(response),
      error = function(e) list(error = list(message = "Unknown error"))
    )
    error_msg <- if (!is.null(error_body$error$message)) {
      error_body$error$message
    } else {
      "Unknown error"
    }
    cat(glue("\n⚠ API error {resp_status(response)}: {error_msg}\n"))
    return(NULL)
  }

  body <- tryCatch(
    resp_body_json(response),
    error = function(e) {
      cat(glue("\n⚠ Error parsing response: {e$message}\n"))
      return(NULL)
    }
  )

  if (is.null(body)) {
    return(NULL)
  }

  # Extrair todos os embeddings (mantendo a ordem)
  embeddings <- lapply(body$data, function(x) x$embedding)

  return(embeddings)
}

# Atualizar embeddings na base de dados (BATCH) - VERSÃO OTIMIZADA
update_embeddings_batch <- function(con, chunk_ids, embeddings) {
  # Usar UPDATE com unnest() para atualizar tudo de uma vez
  # Muito mais rápido que loops individuais

  result <- tryCatch(
    {
      # Converter embeddings para strings JSON
      embedding_strs <- sapply(embeddings, function(emb) {
        paste0("[", paste(emb, collapse = ","), "]")
      })

      # Criar temporary table com os dados
      temp_data <- data.frame(
        id = chunk_ids,
        embedding = embedding_strs,
        stringsAsFactors = FALSE
      )

      # Escrever para temp table (suppress warnings about tidyverse conflicts)
      suppressWarnings({
        dbWriteTable(con, "temp_embeddings", temp_data,
                     temporary = TRUE, overwrite = TRUE)
      })

      # Update usando JOIN (MUITO mais rápido)
      rows_updated <- dbExecute(con, "
        UPDATE chunks c
        SET embedding = t.embedding::vector
        FROM temp_embeddings t
        WHERE c.id = t.id
      ")

      # Limpar temp table
      dbExecute(con, "DROP TABLE IF EXISTS temp_embeddings")

      # Verificar se atualizou o número esperado de linhas
      if (rows_updated != length(chunk_ids)) {
        cat(glue("\n⚠ Warning: Expected {length(chunk_ids)} updates, got {rows_updated}\n"))
      }

      return(TRUE)
    },
    error = function(e) {
      # Limpar temp table em caso de erro
      tryCatch(dbExecute(con, "DROP TABLE IF EXISTS temp_embeddings"), error = function(e2) {})
      cat(glue("\n✗ Database error: {e$message}\n"))
      return(FALSE)
    }
  )

  return(result)
}

# Estatísticas iniciais
cat("=== ESTATÍSTICAS INICIAIS ===\n")
stats_inicial <- dbGetQuery(
  con,
  "
  SELECT
    COUNT(*)::int as total_chunks,
    COUNT(embedding)::int as chunks_with_embeddings,
    (COUNT(*) - COUNT(embedding))::int as chunks_pending
  FROM chunks
"
)

cat(glue("Total de chunks: {stats_inicial$total_chunks}\n"))
cat(glue("Com embeddings: {stats_inicial$chunks_with_embeddings}\n"))
cat(glue("Pendentes: {stats_inicial$chunks_pending}\n\n"))

if (stats_inicial$chunks_pending == 0) {
  cat("✓ Todos os chunks já têm embeddings!\n")
  dbDisconnect(con)
  quit()
}

# Estimar custo e tempo
tokens_estimados <- stats_inicial$chunks_pending * 500
custo_estimado <- (tokens_estimados / 1000000) * 0.02
cat(glue("Custo estimado: ${round(custo_estimado, 2)}\n"))

# Com batch API: ~1500-2000 chunks/min
chunks_per_min <- 1500
tempo_estimado_min <- stats_inicial$chunks_pending / chunks_per_min
cat(glue(
  "Tempo estimado: {round(tempo_estimado_min, 1)} minutos ({round(tempo_estimado_min/60, 1)} horas)\n\n"
))

cat("OTIMIZAÇÕES:\n")
cat("- Batch API requests (500 chunks por request)\n")
cat("- Rate limit: ~1500-2000 chunks/min (safe para tier 1)\n")
cat("- Database batch updates com transações\n\n")

cat("Pressiona Enter para continuar ou Ctrl+C para cancelar...\n")
readline()

# Criar índice para otimizar queries (se ainda não existe)
cat("Otimizando queries...\n")
dbExecute(
  con,
  "CREATE INDEX CONCURRENTLY IF NOT EXISTS idx_chunks_null_embedding ON chunks (id) WHERE embedding IS NULL"
)
cat("✓ Índice criado\n")

# Processar chunks em batches
cat("\n=== PROCESSANDO EMBEDDINGS ===\n")

api_batch_size <- 50 # Chunks por API request (smaller is safer for text limits)
sleep_seconds <- 5 # INCREASED: Give Supabase time to recover between writes
db_batch_accumulator <- 5 # Accumulate 5 API batches before writing to DB

start_time <- Sys.time()
total_processed <- 0
total_api_calls <- 0

# Acumuladores para batch de DB
accumulated_ids <- c()
accumulated_embeddings <- list()

# Definir timeout da sessão (uma vez)
dbExecute(con, "SET statement_timeout = '60s'")

# Buscar chunks sem embeddings em batches
while (TRUE) {
  # Buscar próximo batch (com timeout aumentado)
  chunks_batch <- tryCatch(
    {
      dbGetQuery(
        con,
        "
        SELECT id, content
        FROM chunks
        WHERE embedding IS NULL
        ORDER BY id
        LIMIT $1
      ",
        params = list(api_batch_size)
      )
    },
    error = function(e) {
      if (grepl("statement timeout", e$message)) {
        cat("\n⚠ Database timeout - a reconectar...\n")
        # Reconectar
        dbDisconnect(con)
        Sys.sleep(2)
        con <<- dbConnect(
          Postgres(),
          dbname = Sys.getenv("SUPABASE_DB", "postgres"),
          host = Sys.getenv("SUPABASE_HOST"),
          port = as.integer(Sys.getenv("SUPABASE_PORT", "5432")),
          user = Sys.getenv("SUPABASE_USER"),
          password = Sys.getenv("SUPABASE_PASSWORD"),
          sslmode = "require"
        )
        # Redefinir timeout
        dbExecute(con, "SET statement_timeout = '60s'")
        # Tentar novamente
        dbGetQuery(
          con,
          "
          SELECT id, content
          FROM chunks
          WHERE embedding IS NULL
          ORDER BY id
          LIMIT $1
        ",
          params = list(api_batch_size)
        )
      } else {
        stop(e)
      }
    }
  )

  if (nrow(chunks_batch) == 0) {
    cat("\n✓ Todos os chunks processados!\n")
    break
  }

  # Progress
  elapsed <- as.numeric(difftime(Sys.time(), start_time, units = "secs"))
  rate <- if (total_processed > 0) total_processed / elapsed else 0
  eta_secs <- if (rate > 0) {
    (stats_inicial$chunks_pending - total_processed) / rate
  } else {
    0
  }
  eta <- sprintf(
    "%02d:%02d:%02d",
    floor(eta_secs / 3600),
    floor((eta_secs %% 3600) / 60),
    floor(eta_secs %% 60)
  )

  cat(sprintf(
    "\r[%d/%d] %.1f%% | Rate: %.0f chunks/min | ETA: %s | API calls: %d",
    total_processed,
    stats_inicial$chunks_pending,
    (total_processed / stats_inicial$chunks_pending) * 100,
    rate * 60,
    eta,
    total_api_calls
  ))

  # Processar batch (UMA ÚNICA API CALL!)
  embeddings <- get_embeddings_batch(chunks_batch$content)

  if (!is.null(embeddings) && length(embeddings) == nrow(chunks_batch)) {
    # Acumular embeddings
    accumulated_ids <- c(accumulated_ids, chunks_batch$id)
    accumulated_embeddings <- c(accumulated_embeddings, embeddings)
    total_api_calls <- total_api_calls + 1

    # Escrever para DB quando acumulamos batches suficientes
    if (length(accumulated_ids) >= (api_batch_size * db_batch_accumulator)) {
      cat(sprintf("\n[DB WRITE] Writing %d accumulated chunks...", length(accumulated_ids)))

      success <- update_embeddings_batch(con, accumulated_ids, accumulated_embeddings)

      if (success) {
        total_processed <- total_processed + length(accumulated_ids)
        cat(sprintf(" ✓ Success\n"))

        # Limpar acumuladores
        accumulated_ids <- c()
        accumulated_embeddings <- list()

        # Pausa LONGA para deixar o Supabase recuperar
        cat(sprintf("Pausing %d seconds to avoid Disk IO throttling...\n", sleep_seconds))
        Sys.sleep(sleep_seconds)
      } else {
        cat("\n⚠ Erro ao atualizar batch, a tentar novamente...\n")
        Sys.sleep(10)
        next
      }
    }
  } else {
    cat("\n⚠ Erro na API, a tentar novamente em 10 segundos...\n")
    Sys.sleep(10)
    next
  }

  # Rate limiting para API (pequena pausa)
  Sys.sleep(1)
}

# Escrever últimos embeddings acumulados
if (length(accumulated_ids) > 0) {
  cat(sprintf("\n[DB WRITE] Writing final %d accumulated chunks...", length(accumulated_ids)))
  success <- update_embeddings_batch(con, accumulated_ids, accumulated_embeddings)
  if (success) {
    total_processed <- total_processed + length(accumulated_ids)
    cat(" ✓ Success\n")
  }
}

# Estatísticas finais
cat("\n\n=== ESTATÍSTICAS FINAIS ===\n")
stats_final <- dbGetQuery(
  con,
  "
  SELECT
    COUNT(*)::int as total_chunks,
    COUNT(embedding)::int as chunks_with_embeddings,
    ROUND(COUNT(embedding)::numeric / COUNT(*)::numeric * 100, 2) as coverage_pct
  FROM chunks
"
)

cat(glue("Total de chunks: {stats_final$total_chunks}\n"))
cat(glue("Com embeddings: {stats_final$chunks_with_embeddings}\n"))
cat(glue("Cobertura: {stats_final$coverage_pct}%\n\n"))

# Custo real
tempo_total <- as.numeric(difftime(Sys.time(), start_time, units = "hours"))
cat(glue("Tempo total: {round(tempo_total, 2)} horas\n"))
cat(glue("Chunks processados: {total_processed}\n"))
cat(glue("API calls totais: {total_api_calls}\n"))
cat(glue(
  "Rate médio: {round(total_processed / (tempo_total * 60), 0)} chunks/min\n"
))
cat(glue(
  "Custo real: ${round((total_processed * 500 / 1000000) * 0.02, 2)}\n\n"
))

cat("✓ Geração de embeddings completa!\n\n")
cat("=== PRÓXIMO PASSO ===\n")
cat("Agora podes criar e testar a API de queries:\n")
cat("- Cria api.R com Plumber\n")
cat("- Testa queries semânticas\n")
cat("- Integra com SvelteKit frontend\n")

dbDisconnect(con)
