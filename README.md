# Coleção de 25 anos do Ípsilon

Projeto para recolher todos os PDFs do suplemento Ípsilon (Y) do Público, desde o primeiro número em 3 de março de 2000 até hoje.

## 🎯 Objetivo

Criar um arquivo completo de 25 anos do Ípsilon para análise de dados jornalística.

## 🚀 Como usar

```bash
Rscript 01_collect.R
```

O script descarrega automaticamente todos os PDFs disponíveis (2004-2025).

## 🔧 Configuração

### Requisitos

- R com pacotes: `tidyverse`, `lubridate`, `httr`, `glue`
- Cookie de autenticação do Público (subscrição ativa)

### Setup

1. **Obter cookies do browser:**
   - Aceder a https://www.publico.pt/ e fazer login
   - Abrir DevTools (F12) > Network tab
   - Fazer refresh da página
   - Clicar num pedido qualquer > Headers
   - Copiar TODA a string do `Cookie:` nos Request Headers

2. **Configurar `.env`:**
   ```bash
   PUBLICO_COOKIES=cola_aqui_toda_a_string_de_cookies
   ```

3. **Executar:**
   ```bash
   Rscript 01_collect.R
   ```

## 📊 Como funciona

### Dois formatos de URL

O script lida automaticamente com dois formatos históricos da API:

**Formato novo** (≥2020):
```
/2025/10/17/Ipsilon/Ipsilon.pdf
```

**Formato antigo** (≤2005):
```
/2004/10/01/Y/web20041001Y.pdf
```

### Estratégia de coleta

1. **Ordem inversa**: Começa do presente e vai para o passado
2. **Tentativa dupla**: Para cada data, tenta primeiro formato novo, depois antigo
3. **Skip inteligente**: Ignora PDFs já descarregados
4. **Rate limiting**: Pausa de 0.5s entre pedidos (+0.2s se tentar ambos formatos)

### Estrutura de pastas

```
pdfs/
├── 2000/
│   ├── Y_2000_03_03.pdf
│   ├── Y_2000_03_10.pdf
│   └── ...
├── 2001/
│   └── ...
└── 2025/
    └── ...
```

## 🐛 Troubleshooting

### Problema: Timeout

**Causa**: Proxy do escritório configurado no R

**Solução**: O script já desativa automaticamente. Se persistir, verificar:
```r
Sys.getenv("https_proxy")  # Deve estar vazio
```

### Problema: 401 Unauthorized

**Causa**: Cookies expirados

**Solução**: Obter cookies frescos do browser (ver Setup acima)

### Problema: Rate limiting / muitos 404s

**Solução**: Aumentar pausa no script:
```r
Sys.sleep(0.5)  # Mudar para 1 ou 2 segundos
```

## 📈 Resultados Finais (Atualizado: 18 Out 2025)

### Estatísticas de Recolha
- **Total de PDFs recolhidos**: 500 edições
- **Espaço ocupado**: 2.1 GB
- **Taxa de sucesso global**: 37% (500/1338 sextas-feiras possíveis)

### Disponibilidade por Período

| Período | Disponibilidade | Edições Recolhidas | Notas |
|---------|----------------|-------------------|-------|
| 2000-2003 | 0% | 0 | Arquivo pré-digital não disponível |
| 2004-2006 | 85-94% | ~145 | Formato antigo (`web{YYYYMMDD}Y.pdf`) |
| 2007-2018 | 0-9.6% | ~5 | **Grande lacuna no arquivo digital** |
| 2019-2021 | 73-90% | ~133 | Recuperação progressiva do arquivo |
| 2022-2025 | 98-100% | ~217 | Arquivo completo e atual |

### ⚠️ Limitações do Arquivo Digital do PÚBLICO

O arquivo digital do PÚBLICO tem **lacunas significativas**:

1. **Anos 2000-2003**: Período pré-digitalização - PDFs não existem
2. **Anos 2007-2018**: Período crítico onde o arquivo digital não foi mantido (apenas ~9.6% de disponibilidade em 2007, 0% de 2008-2018)
3. **Edições especiais**: Algumas sextas-feiras não tiveram edição do Y (feriados, eventos especiais)

**Conclusão**: Das **512 edições teoricamente disponíveis** (períodos 2004-2006 e 2019-2025), conseguimos **500 PDFs (97.7% de sucesso)**.

## 📋 Output

- **PDFs**: `pdfs/YYYY/Y_YYYY_MM_DD.pdf`
- **Log**: `log_download_YYYY-MM-DD.csv` com:
  - `data`: Data do Ípsilon
  - `status`: `success`, `exists`, `error_XXX`
  - `file`: Caminho do ficheiro
  - `format`: `new`, `old`, ou `existing`

## 🔍 Próximos passos

Após a coleta:
1. Análise de cobertura temporal
2. OCR dos PDFs para extração de texto
3. Análise de tópicos e tendências ao longo dos 25 anos
4. Visualizações de evolução editorial

## 📝 Notas técnicas

### Por que inverter a ordem?

1. **PDFs recentes mais relevantes** para análise imediata
2. **Identificar transição de formatos** mais rapidamente
3. **Cookies podem expirar** - melhor garantir PDFs recentes primeiro

### Funcionalidades Implementadas

#### ✅ Retry Automático com Backoff Exponencial
O script tenta até **3 vezes** por pedido quando ocorrem timeouts, com espera progressiva:
- 1ª tentativa: imediata
- 2ª tentativa: +2 segundos
- 3ª tentativa: +4 segundos

Exemplo de output:
```
⚠ Tentativa 1/3 falhou (Timeout was reached). A aguardar 2s...
⚠ Tentativa 2/3 falhou (Timeout was reached). A aguardar 4s...
[OK] 2019-08-02 - 3.19 MB (new)
```

#### ✅ Filtragem Inteligente de Períodos
Apenas tenta descarregar períodos com histórico de disponibilidade >70%:
```
=== FILTRAGEM DE PERÍODOS ===
Total original de sextas-feiras: 1338
Removidas por serem indisponíveis: 826
Períodos a tentar: 512
  - 2004-2006: ~85-94% disponibilidade
  - 2019-2025: >73% disponibilidade
```

#### ✅ Verificação de Ficheiros Existentes
O script verifica automaticamente quais PDFs já foram descarregados antes de tentar novamente, evitando duplicações e poupando tempo.
