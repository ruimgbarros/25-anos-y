# Recolha de PDFs do Y (Ípsilon) - 25 anos
# O Y estreou em 3 de março de 2000

# IMPORTANTE: Desativar proxy do escritório que causa timeout
Sys.unsetenv("http_proxy")
Sys.unsetenv("https_proxy")
Sys.unsetenv("HTTP_PROXY")
Sys.unsetenv("HTTPS_PROXY")

library(tidyverse)
library(lubridate)
library(httr)
library(glue)

# Carregar cookies completos (TODA a string de cookie)
if (!file.exists(".env")) {
  stop(
    "Ficheiro .env não encontrado! Copia .env.example para .env e adiciona os cookies."
  )
}

env_vars <- readLines(".env") %>%
  str_subset("^PUBLICO_COOKIES=") %>%
  str_remove("^PUBLICO_COOKIES=")

if (
  length(env_vars) == 0 ||
    env_vars == "cole_aqui_todos_os_cookies_do_browser"
) {
  stop("Cookies não configurados no ficheiro .env")
}

cookies_completos <- env_vars[1]
cat("✓ Cookies carregados\n\n")

# Configuração
data_inicio <- as.Date("2000-03-03") # Primeiro Y
data_fim <- today()
pasta_destino <- "pdfs"

# Criar pasta se não existir
dir.create(pasta_destino, showWarnings = FALSE)

# Gerar todas as sextas-feiras desde o início
sextas <- seq(data_inicio, data_fim, by = "day") %>%
  .[wday(., week_start = 1) == 5] # 5 = sexta-feira

# FILTRAR: Remover apenas períodos pré-digitais
# Anos 2000-2003: 0% disponibilidade (pré-digital)
# Anos 2004-2018: Tentar com formato híbrido (Ipsilon/webYYYYMMDDIpsilon.pdf)
# Anos 2019+: Formato novo (Ipsilon/Ipsilon.pdf)

cat("=== FILTRAGEM DE PERÍODOS ===\n")
total_original <- length(sextas)

sextas_filtradas <- sextas %>%
  .[year(.) >= 2004] # Remover apenas 2000-2003 (pré-digital)

cat(glue("Total original de sextas-feiras: {total_original}\n"))
cat(glue(
  "Removidas (pré-digital 2000-2003): {total_original - length(sextas_filtradas)}\n"
))
cat(glue("Períodos a tentar: {length(sextas_filtradas)}\n"))
cat("  - 2004-2006: Formato antigo (Y/web...Y.pdf)\n")
cat("  - 2007-2018: Formato híbrido (Ipsilon/web...Ipsilon.pdf)\n")
cat("  - 2019-2025: Formato novo (Ipsilon/Ipsilon.pdf)\n\n")

sextas <- sextas_filtradas

# IMPORTANTE: Inverter ordem para ir do presente para o passado
sextas <- rev(sextas)

# Filtrar sextas que já têm PDF guardado
sextas_faltam <- sextas[
  !sapply(sextas, function(data) {
    ano <- year(data)
    mes <- str_pad(month(data), 2, pad = "0")
    dia <- str_pad(day(data), 2, pad = "0")
    ficheiro <- file.path(pasta_destino, ano, glue("Y_{ano}_{mes}_{dia}.pdf"))
    file.exists(ficheiro)
  })
]

cat(glue("Total de sextas-feiras no período: {length(sextas)}\n"))
cat(glue("Já descarregadas: {length(sextas) - length(sextas_faltam)}\n"))
cat(glue("Faltam descarregar: {length(sextas_faltam)}\n"))
cat("Ordem: do presente para o passado\n\n")

sextas <- sextas_faltam

# Função auxiliar para fazer pedido POST com retry
fazer_pedido_pdf <- function(url, max_tentativas = 3) {
  for (tentativa in 1:max_tentativas) {
    tryCatch(
      {
        resposta <- POST(
          url,
          add_headers(
            `accept` = "*/*",
            `accept-language` = "en-GB,en-US;q=0.9,en;q=0.8",
            `content-type` = "application/x-www-form-urlencoded",
            `content-length` = "0",
            `origin` = "https://www.publico.pt",
            `referer` = "https://www.publico.pt/",
            `sec-fetch-dest` = "empty",
            `sec-fetch-mode` = "cors",
            `sec-fetch-site` = "same-site",
            `user-agent` = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36",
            `cookie` = cookies_completos
          ),
          timeout(30)
        )

        # Se chegou aqui, o pedido foi bem sucedido (mesmo que seja 404)
        return(resposta)
      },
      error = function(e) {
        # Apenas fazer retry se for timeout ou erro de conexão
        erro_msg <- tolower(e$message)
        eh_timeout <- grepl("timeout", erro_msg) || grepl("timed out", erro_msg)
        eh_conexao <- grepl("connection", erro_msg) ||
          grepl("network", erro_msg)

        if ((eh_timeout || eh_conexao) && tentativa < max_tentativas) {
          # Backoff exponencial: 2, 4, 8 segundos
          espera <- 2^tentativa
          cat(glue(
            "    ⚠ Tentativa {tentativa}/{max_tentativas} falhou ({e$message}). A aguardar {espera}s...\n"
          ))
          Sys.sleep(espera)
        } else {
          # Última tentativa ou erro não recuperável
          stop(e)
        }
      }
    )
  }

  # Se todas as tentativas falharam
  stop("Todas as tentativas falharam")
}

# Fun��o para fazer download de um PDF (tenta ambos os formatos)
download_y_pdf <- function(data, pasta = pasta_destino) {
  # Formato da data para o URL: /YYYY/MM/DD/
  ano <- year(data)
  mes <- str_pad(month(data), 2, pad = "0")
  dia <- str_pad(day(data), 2, pad = "0")

  # Nome do ficheiro local
  pasta_ano <- file.path(pasta, ano)
  dir.create(pasta_ano, showWarnings = FALSE, recursive = TRUE)
  ficheiro_destino <- file.path(pasta_ano, glue("Y_{ano}_{mes}_{dia}.pdf"))

  # Se j� existe, skip
  if (file.exists(ficheiro_destino)) {
    cat(glue("  [SKIP] {data} - j� existe\n"))
    return(list(
      data = data,
      status = "exists",
      file = ficheiro_destino,
      format = "existing"
    ))
  }

  # Formato 1 (novo - 2020+): /Ipsilon/Ipsilon.pdf
  url_novo <- glue(
    "https://api.publico.pt/pdf/get?file=/{ano}/{mes}/{dia}/Ipsilon/Ipsilon.pdf"
  )

  # Formato 2 (com data - 2007-2019): /Ipsilon/Ipsilon-YYYYMMDD.pdf
  url_com_data <- glue(
    "https://api.publico.pt/pdf/get?file=/{ano}/{mes}/{dia}/Ipsilon/Ipsilon-{ano}{mes}{dia}.pdf"
  )

  # Formato 3 (antigo - 2004-2006): /Y/webYYYYMMDDY.pdf
  url_antigo <- glue(
    "https://api.publico.pt/pdf/get?file=/{ano}/{mes}/{dia}/Y/web{ano}{mes}{dia}Y.pdf"
  )

  # Fazer pedido
  tryCatch(
    {
      # Tentar formato novo primeiro (2020+)
      resposta <- fazer_pedido_pdf(url_novo)
      formato_usado <- "new"

      # Se 404, tentar formato com data (2007-2019)
      if (status_code(resposta) == 404) {
        Sys.sleep(0.2)
        resposta <- fazer_pedido_pdf(url_com_data)
        formato_usado <- "dated"
      }

      # Se ainda 404, tentar formato antigo (2004-2006)
      if (status_code(resposta) == 404) {
        Sys.sleep(0.2)
        resposta <- fazer_pedido_pdf(url_antigo)
        formato_usado <- "old"
      }

      if (status_code(resposta) == 200) {
        # Guardar PDF
        writeBin(content(resposta, "raw"), ficheiro_destino)
        size_mb <- round(file.size(ficheiro_destino) / 1024 / 1024, 2)
        cat(glue("  [OK] {data} - {size_mb} MB ({formato_usado})\n"))
        return(list(
          data = data,
          status = "success",
          file = ficheiro_destino,
          format = formato_usado
        ))
      } else {
        cat(glue("  [ERRO] {data} - HTTP {status_code(resposta)}\n"))
        return(list(
          data = data,
          status = glue("error_{status_code(resposta)}"),
          file = NA,
          format = NA
        ))
      }
    },
    error = function(e) {
      cat(glue("  [ERRO] {data} - {e$message}\n"))
      return(list(data = data, status = "error", file = NA, format = NA))
    }
  )
}

# Executar downloads
cat("A iniciar downloads...\n\n")

# Criar barra de progresso
total <- length(sextas)
resultados <- vector("list", total)
start_time <- Sys.time()

for (i in seq_along(sextas)) {
  # Barra de progresso
  progresso <- round(i / total * 100)
  barra_preenchida <- paste(rep("█", progresso %/% 2), collapse = "")
  barra_vazia <- paste(rep("░", 50 - (progresso %/% 2)), collapse = "")

  # Calcular tempo estimado
  elapsed <- as.numeric(difftime(Sys.time(), start_time, units = "secs"))
  if (i > 1) {
    tempo_por_item <- elapsed / (i - 1)
    tempo_restante <- tempo_por_item * (total - i)
    eta <- sprintf(
      "%02d:%02d:%02d",
      floor(tempo_restante / 3600),
      floor((tempo_restante %% 3600) / 60),
      floor(tempo_restante %% 60)
    )
  } else {
    eta <- "--:--:--"
  }

  cat(sprintf(
    "\r[%s%s] %d%% (%d/%d) ETA: %s",
    barra_preenchida,
    barra_vazia,
    progresso,
    i,
    total,
    eta
  ))
  cat("\n")

  # Fazer download
  Sys.sleep(0.5)
  resultados[[i]] <- download_y_pdf(sextas[i])
}

cat("\n")

# Resumo
resultados_df <- resultados %>%
  map_df(as_tibble)

cat("\n=== RESUMO ===\n")
cat(glue("Total tentativas: {nrow(resultados_df)}\n"))
cat(glue("Sucessos: {sum(resultados_df$status == 'success')}\n"))
cat(glue("J� existiam: {sum(resultados_df$status == 'exists')}\n"))
cat(glue("Erros: {sum(!resultados_df$status %in% c('success', 'exists'))}\n\n"))

# Resumo de formatos usados
if ("format" %in% names(resultados_df)) {
  formatos <- resultados_df %>%
    filter(status == "success") %>%
    count(format) %>%
    arrange(desc(n))

  if (nrow(formatos) > 0) {
    cat("Formatos usados:\n")
    for (i in 1:nrow(formatos)) {
      cat(glue("  {formatos$format[i]}: {formatos$n[i]} PDFs\n"))
    }
  }
}

# Guardar log
write_csv(resultados_df, glue("log_download_{today()}.csv"))
cat(glue("\nLog guardado em log_download_{today()}.csv\n"))
