# olmOCR Setup Guide - Using DeepInfra API

This guide shows you how to convert your PDFs to clean markdown using olmOCR via DeepInfra's API.

## Step 1: Get DeepInfra API Key

1. Go to https://deepinfra.com/
2. Click "Sign Up" (or "Log In" if you have an account)
3. After logging in, go to https://deepinfra.com/dash/api_keys
4. Click "Create API Key"
5. Copy your API key (starts with something like `abc123...`)

## Step 2: Add API Key to .env File

Open your `.env` file and add this line:

```bash
DEEPINFRA_API_KEY=your_api_key_here
```

Replace `your_api_key_here` with the actual key you copied.

Your `.env` file should now look like:
```bash
SUPABASE_HOST=db.goemsfaktdsiufzzytte.supabase.co
SUPABASE_USER=postgres
SUPABASE_PASSWORD=urashima17
SUPABASE_DB=postgres
SUPABASE_PORT=5432
OPENAI_API_KEY=sk-proj-...
DEEPINFRA_API_KEY=your_actual_key_here
```

## Step 3: Install Python Dependencies

Run this command in your terminal:

```bash
pip3 install -r requirements_olmocr.txt
```

This installs:
- `requests` (for API calls)
- `python-dotenv` (for reading .env)
- `tqdm` (for progress bars)
- `pdf2image` (for converting PDFs to images)
- `Pillow` (for image processing)

**Note:** You may also need to install `poppler`:
- Mac: `brew install poppler`
- Ubuntu/Debian: `sudo apt-get install poppler-utils`

## Step 4: Test on a Few Sample PDFs (RECOMMENDED)

Before converting all 1,128 PDFs, test on 2-3 samples:

```bash
# Create a test directory with just a few PDFs
mkdir pdfs_test
cp pdfs/2018/Y_2018_09_28.pdf pdfs_test/
cp pdfs/2007/Y_2007_05_25.pdf pdfs_test/

# Modify the script temporarily to use pdfs_test instead of pdfs
# (or just run on the full set - the script will ask for confirmation)
```

Then run:
```bash
python3 convert_pdfs_olmocr.py
```

It will:
1. Show you estimated pages and cost
2. Ask for confirmation: type `yes` and press Enter
3. Convert PDFs to markdown in `data/olmocr_markdown/`

Check the output markdown files to verify quality!

## Step 5: Convert All PDFs

Once you're happy with the test results:

```bash
python3 convert_pdfs_olmocr.py
```

Expected:
- **Time:** 2-3 hours (depends on your internet speed)
- **Cost:** ~$6.75 for all 1,128 PDFs
- **Output:** Clean markdown files in `data/olmocr_markdown/`

## Step 6: What Happens Next

After olmOCR converts all PDFs to clean markdown:

1. **Chunking:** We'll chunk the clean markdown (no more column mixing!)
2. **Embeddings:** Generate embeddings on clean chunks (~$1)
3. **Search:** Build the search API

## Expected Results

**Before (with pdftools):**
```
Design
Neville Brody
O designer enquanto
revolucion
```

**After (with olmOCR):**
```markdown
# Design

## Neville Brody: O designer enquanto revolucionário

"Necessitamos de voltar a encontrar ideias perigosas". Neville Brody
esteve no punk, desenhou revistas (The Face), capas de discos...
```

Clean, readable, proper reading order! ✨

## Cost Breakdown

| Task | Cost |
|------|------|
| olmOCR conversion (1,128 PDFs) | ~$6.75 |
| Embeddings (clean chunks) | ~$1.00 |
| **TOTAL** | **~$7.75** |

## Troubleshooting

**Error: "DEEPINFRA_API_KEY not found"**
→ Make sure you added it to `.env` file

**Error: "pdf2image requires poppler"**
→ Install poppler: `brew install poppler` (Mac)

**Error: "API timeout"**
→ The script will retry automatically. Just restart if needed.

**Want to resume after interruption?**
→ Just run `python3 convert_pdfs_olmocr.py` again - it skips already-converted PDFs

## Questions?

The script will:
- Show progress for each PDF
- Skip already-converted files (safe to re-run)
- Save markdown with same structure as PDF folder
- Show cost estimates before starting

Ready to go? Follow the steps above! 🚀
