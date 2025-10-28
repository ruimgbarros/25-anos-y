# Next Steps - Y Corpus RAG Implementation

## ✅ What's Done

### Stage 1: PDF Text Extraction - **COMPLETE** ✓
- **All 1,128 PDFs successfully extracted** (100% success rate)
- Text saved to `data/extracted_text/YYYY/` (organized by year)
- Quality metrics logged in `data/extraction_full_2025-10-20.csv`
- **Total**: ~370M characters across 22 years (2004-2025)
- **No OCR needed** - all PDFs are digital-born text with excellent quality

### Stage 3: Chunking Script - **READY** ✓
- Script created: [03_chunk_text.R](03_chunk_text.R:1)
- **Text cleaning included**:
  - Removes copyright headers
  - Removes repeated footers
  - Normalizes whitespace
  - Preserves all article content
- **Page tracking implemented**:
  - Each chunk knows which page it came from
  - Journalists can cite: "Y 2013-05-10, page 15"
- **Smart chunking**:
  - Target: 2,500 chars per chunk
  - Overlap: 400 chars (for context continuity)
  - Preserves sentence boundaries
  - Estimated output: ~500K-1M chunks

## 🔧 What You Need to Do Now

### Step 1: Create Supabase Account & Project (15 minutes)

1. **Sign up at https://supabase.com**
   - Use your work email or personal
   - Free tier is fine for testing

2. **Create a new project**:
   - Click "New Project"
   - Name: `y-corpus` (or whatever you prefer)
   - Choose a password (save it!)
   - Region: Europe (West) - closest to Portugal
   - Free tier or Pro ($25/month for unlimited)

3. **Get connection credentials**:
   - Go to: Settings → Database
   - Find "Connection string" section
   - Copy these values:
     ```
     Host: db.xxxxxxxxxxxxx.supabase.co
     Database: postgres
     User: postgres
     Password: (the one you just set)
     Port: 5432
     ```

4. **Add to your `.env` file**:
   ```bash
   cp .env.example .env
   # Then edit .env with your credentials
   ```

### Step 2: Run SQL Schema (5 minutes)

1. In Supabase dashboard, go to: **SQL Editor**

2. Click "New query"

3. Copy the entire contents of [sql/schema.sql](sql/schema.sql:1)

4. Paste and click **"Run"**

5. You should see:
   ```
   ✓ Extension vector created
   ✓ Table pdfs created
   ✓ Table chunks created
   ✓ Table entities created
   ✓ Function match_chunks created
   ✓ Views created
   ```

### Step 3: Test Database Connection (2 minutes)

Run this in R to verify:

```r
library(RPostgres)
library(DBI)

# Load .env
env_lines <- readLines(".env")
for (line in env_lines) {
  if (grepl("^SUPABASE_", line)) {
    parts <- strsplit(line, "=")[[1]]
    Sys.setenv(setNames(parts[2], parts[1]))
  }
}

# Test connection
con <- dbConnect(
  Postgres(),
  dbname = "postgres",
  host = Sys.getenv("SUPABASE_HOST"),
  port = 5432,
  user = Sys.getenv("SUPABASE_USER"),
  password = Sys.getenv("SUPABASE_PASSWORD"),
  sslmode = "require"
)

# Check tables
dbListTables(con)
# Should show: "pdfs", "chunks", "entities", "corpus_stats", "stats_by_year"

dbDisconnect(con)
```

If this works, you're ready for Stage 3!

### Step 4: Run Chunking Script (30-60 minutes)

```bash
Rscript 03_chunk_text.R
```

**What it does**:
- Reads each PDF
- Cleans text (removes headers, footers)
- Splits into ~2,500 char chunks
- Tracks page numbers
- Inserts into Supabase

**Expected output**:
- ~500K-1M chunks created
- Progress bar shows ETA
- Final stats show chunks per year

### Step 5: Get OpenAI API Key (10 minutes)

1. **Sign up at https://platform.openai.com**
   - Use work or personal account

2. **Add billing**:
   - Settings → Billing
   - Add credit card
   - Set budget limit: $100 (to be safe)
   - Actual cost will be ~$20-40

3. **Create API key**:
   - Go to: API Keys
   - Click "Create new secret key"
   - Name it: `y-corpus-embeddings`
   - **COPY IT NOW** (you won't see it again!)

4. **Add to `.env`**:
   ```bash
   OPENAI_API_KEY=sk-proj-...your_key_here...
   ```

### Step 6: Run Embeddings Generation (6-12 hours - automated)

After chunking is complete, I'll create [04_generate_embeddings.R](04_generate_embeddings.R:1) which you'll run:

```bash
Rscript 04_generate_embeddings.R
```

**What it does**:
- Reads all chunks from database
- Sends to OpenAI in batches
- Gets embedding vectors (1536 dimensions)
- Stores back in database
- **Rate limiting built-in** (won't exceed API limits)

**Can run overnight** - it has progress tracking and automatic resume if interrupted.

### Step 7: Build API & Test (after embeddings)

Once embeddings are done, I'll create the Plumber API and you'll be able to query the corpus!

## 📊 Database Schema Overview

Your Supabase database will have:

### `pdfs` table
- File path, date, year, page count, quality metrics
- 1,128 rows (one per PDF)

### `chunks` table
- Text content, page number, character count, embedding vector
- ~500K-1M rows
- **Each chunk has**:
  - Link to parent PDF
  - Page number within PDF
  - Text content (cleaned)
  - Embedding vector (after Stage 4)

### `entities` table (optional - for future)
- Named entities extracted from chunks
- People, organizations, locations

### Vector Search Functions
- `match_chunks()` - semantic search
- `search_with_entities()` - hybrid search
- `corpus_stats` - quick statistics

## 💰 Cost Estimate

| Item | One-time | Monthly |
|------|----------|---------|
| **Supabase** (free tier for testing) | $0 | $0 |
| **Supabase Pro** (for full corpus) | $0 | $25 |
| **OpenAI embeddings** (initial indexing) | $20-40 | - |
| **OpenAI queries** (~20K questions/month) | - | ~$2 |
| **Total (testing)** | **$20-40** | **$2** |
| **Total (production)** | **$20-40** | **$27** |

## 🎯 Test Queries (Once Ready)

You'll be able to ask:

```r
# Via API
curl -X POST "http://localhost:8000/search" \
  -H "Content-Type: application/json" \
  -d '{"query": "entrevista com Caetano Veloso", "limit": 5}'
```

Results will show:
```json
{
  "query": "entrevista com Caetano Veloso",
  "results": [
    {
      "content": "Caetano Veloso fala sobre...",
      "similarity": 0.87,
      "pdf_date": "2013-05-10",
      "file_path": "pdfs/2013/Y_2013_05_10.pdf",
      "page_number": 15
    },
    ...
  ]
}
```

## 📁 Files Created

```
25-anos-y/
├── .env.example              ← Template for credentials
├── .gitignore               ← Updated (data/ excluded)
├── IMPLEMENTATION_PLAN.md   ← Full project plan
├── NEXT_STEPS.md           ← This file
├── 01_collect.R            ← PDF collection (existing)
├── 02_extract_text.R       ← ✅ Text extraction
├── 03_chunk_text.R         ← ✅ Chunking with cleaning & page tracking
├── sql/
│   └── schema.sql          ← ✅ Database schema
└── data/
    ├── extraction_full_2025-10-20.csv    ← Extraction log
    └── extracted_text/                    ← Text files (1,128 files)
        ├── 2004/ ... 2025/
```

## ❓ FAQ

### Q: Do I need to clean the text files manually?
**A:** No! The chunking script ([03_chunk_text.R](03_chunk_text.R:1)) does it automatically.

### Q: How are page numbers tracked?
**A:** The `chunks` table has a `page_number` column. When we extract text, `pdftools` returns a vector where each element = one page. We track this during chunking.

### Q: What if I run out of Supabase free tier space?
**A:** The free tier has 500MB database. Your chunks will likely exceed this (~2GB with embeddings). You'll need to upgrade to Pro ($25/month) for unlimited.

### Q: Can I test with a subset first?
**A:** Yes! Modify [03_chunk_text.R](03_chunk_text.R:1) line to process only 2019-2025:
```r
pdfs_to_process <- extraction_log %>%
  filter(success == TRUE, year >= 2019) %>%  # Add this filter
  mutate(year = year(date))
```

### Q: What if embeddings generation fails halfway?
**A:** The script checks which chunks already have embeddings and skips them. Just re-run it.

## 🚀 Ready to Start?

**Your immediate next step**:

1. Create Supabase account → get credentials → add to `.env`
2. Run SQL schema in Supabase SQL Editor
3. Test database connection (R snippet above)
4. Run `Rscript 03_chunk_text.R`

Let me know when you've completed Step 1-2 and we'll continue!
