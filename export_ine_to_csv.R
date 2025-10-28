# Export INE Mappings to CSV for easy editing
library(tidyverse)
library(DBI)
library(RPostgres)

# Load .env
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

# Find INE table
tables <- dbListTables(con)
ine_table <- grep("ine", tables, ignore.case = TRUE, value = TRUE)[1]

cat("Exporting:", ine_table, "\n")

# Export
data <- dbReadTable(con, ine_table)
write_csv(data, "ine_mappings.csv")

cat("✓ Exported to ine_mappings.csv\n")
cat("  Rows:", nrow(data), "\n")
cat("  Columns:", paste(names(data), collapse = ", "), "\n")

dbDisconnect(con)
