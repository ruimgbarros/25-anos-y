# Verify Embeddings Completion
# Check that all chunks have embeddings and system is ready for queries

library(tidyverse)
library(DBI)
library(RPostgres)
library(glue)

cat("=== VERIFICAÇÃO DE EMBEDDINGS ===\n\n")

# Load .env
if (!file.exists(".env")) {
  stop("Ficheiro .env não encontrado!")
}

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

# Connect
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

# Overall statistics
cat("=== ESTATÍSTICAS GERAIS ===\n")
stats <- dbGetQuery(con, "SELECT * FROM corpus_stats")
print(stats)
cat("\n")

# By year
cat("=== ESTATÍSTICAS POR ANO ===\n")
by_year <- dbGetQuery(con, "SELECT * FROM stats_by_year")
print(by_year)
cat("\n")

# Check embedding coverage
cat("=== COBERTURA DE EMBEDDINGS ===\n")
coverage <- dbGetQuery(con, "
  SELECT
    COUNT(*) as total_chunks,
    COUNT(embedding) as with_embeddings,
    COUNT(*) - COUNT(embedding) as without_embeddings,
    ROUND(COUNT(embedding)::numeric / COUNT(*)::numeric * 100, 2) as coverage_pct
  FROM chunks
")

cat(glue("Total chunks: {coverage$total_chunks}\n"))
cat(glue("Com embeddings: {coverage$with_embeddings}\n"))
cat(glue("Sem embeddings: {coverage$without_embeddings}\n"))
cat(glue("Cobertura: {coverage$coverage_pct}%\n\n"))

if (coverage$coverage_pct == 100) {
  cat("✓✓✓ PERFEITO! Todos os chunks têm embeddings!\n\n")
} else {
  cat(glue("⚠ Faltam {coverage$without_embeddings} embeddings\n\n"))
}

# Test vector search is working
cat("=== TESTE DE BUSCA VETORIAL ===\n")
cat("Testando se a busca por similaridade funciona...\n")

test_query <- dbGetQuery(con, "
  SELECT id, content, page_number
  FROM chunks
  WHERE embedding IS NOT NULL
  LIMIT 1
")

if (nrow(test_query) > 0) {
  # Get a sample embedding
  sample <- dbGetQuery(con, glue("
    SELECT embedding
    FROM chunks
    WHERE id = {test_query$id[1]}
  "))

  cat("✓ Embedding encontrado\n")

  # Try similarity search
  similar <- dbGetQuery(con, glue("
    SELECT
      id,
      LEFT(content, 100) as content_preview,
      1 - (embedding <=> (
        SELECT embedding FROM chunks WHERE id = {test_query$id[1]}
      )) as similarity
    FROM chunks
    WHERE embedding IS NOT NULL
    AND id != {test_query$id[1]}
    ORDER BY embedding <=> (
      SELECT embedding FROM chunks WHERE id = {test_query$id[1]}
    )
    LIMIT 5
  "))

  cat("\nChunks mais similares ao chunk", test_query$id[1], ":\n")
  print(similar)
  cat("\n✓ Busca vetorial está funcionando!\n\n")
} else {
  cat("✗ Nenhum embedding encontrado\n\n")
}

# Check index performance
cat("=== VERIFICAÇÃO DE ÍNDICES ===\n")
indexes <- dbGetQuery(con, "
  SELECT
    schemaname,
    tablename,
    indexname,
    indexdef
  FROM pg_indexes
  WHERE tablename IN ('chunks', 'pdfs')
  ORDER BY tablename, indexname
")

cat("Índices criados:\n")
print(indexes[, c("tablename", "indexname")])
cat("\n")

if (nrow(indexes) >= 3) {
  cat("✓ Índices estão configurados\n\n")
} else {
  cat("⚠ Alguns índices podem estar em falta\n\n")
}

# System readiness
cat("=== STATUS DO SISTEMA ===\n\n")

all_good <- coverage$coverage_pct == 100 && nrow(similar) > 0

if (all_good) {
  cat("✓✓✓ SISTEMA PRONTO PARA QUERIES! ✓✓✓\n\n")
  cat("Próximos passos:\n")
  cat("1. Criar API de queries (05_create_api.R)\n")
  cat("2. Testar queries semânticas\n")
  cat("3. Integrar com frontend\n\n")
} else {
  cat("⚠ Sistema ainda não está completo\n\n")
  if (coverage$coverage_pct < 100) {
    cat("→ Execute: Rscript 04_generate_embeddings_v2.R\n")
  }
}

dbDisconnect(con)
