# Environment Variables for Y Magazine Archive Search

## How to Get Your Values

### From Your Current .env File

```bash
cd ~/25-anos-y
cat .env
```

Copy the values you need below.

---

## `.env.local` Template

Create this file in your new SvelteKit project root:

```env
# ============================================
# SUPABASE CONNECTION
# ============================================

# Your Supabase project URL
# Find at: https://supabase.com/dashboard/project/YOUR_PROJECT/settings/api
PUBLIC_SUPABASE_URL=https://xxxxxxxxxxx.supabase.co

# Anon/Public key (safe for client-side)
# Find at: https://supabase.com/dashboard/project/YOUR_PROJECT/settings/api
PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.ey...

# Service Role key (SECRET - server-side only!)
# Find at: https://supabase.com/dashboard/project/YOUR_PROJECT/settings/api
# ⚠️ NEVER commit this to git!
SUPABASE_SERVICE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.ey...

# ============================================
# OPENAI API
# ============================================

# Your OpenAI API key
# Find at: https://platform.openai.com/api-keys
# ⚠️ NEVER commit this to git!
OPENAI_API_KEY=sk-proj-xxxxxxxxxxxxxxxxxxxxxxxxxxxxx
```

---

## Verify Your Setup

After creating `.env.local`, verify the connection:

```bash
# Start dev server
npm run dev

# Test in browser
# Open: http://localhost:5173
# Try searching: "economia portuguesa"
```

---

## Production (Vercel)

### Adding Environment Variables to Vercel

1. Go to: https://vercel.com/YOUR_USERNAME/y-corpus-search
2. Click: **Settings** → **Environment Variables**
3. Add each variable:

| Variable Name | Value | Environment |
|---------------|-------|-------------|
| `PUBLIC_SUPABASE_URL` | (your value) | Production, Preview, Development |
| `PUBLIC_SUPABASE_ANON_KEY` | (your value) | Production, Preview, Development |
| `SUPABASE_SERVICE_KEY` | (your value) | Production, Preview, Development |
| `OPENAI_API_KEY` | (your value) | Production, Preview, Development |

4. Click **Save** for each one

5. Redeploy:
```bash
vercel --prod
```

---

## Security Checklist

- [ ] `.env.local` is in `.gitignore` ✓ (SvelteKit adds this automatically)
- [ ] Never paste secrets in issues/PRs
- [ ] `SUPABASE_SERVICE_KEY` only imported in `$lib/server/` files
- [ ] `OPENAI_API_KEY` only imported in `$lib/server/` files
- [ ] `PUBLIC_` prefix only used for truly public values (URL, Anon key)

---

## Testing Your Credentials

### Test Supabase Connection

```javascript
// Test in browser console (dev mode)
const response = await fetch('/api/search', {
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ query: 'test' })
});
const data = await response.json();
console.log(data);
```

If you see results, your Supabase connection works! ✓

### Test OpenAI API

Look at the network tab in dev tools. You should see:
- Request to `/api/search` (your endpoint)
- Response with `results` array

If there's an OpenAI error, check:
1. API key is correct
2. You have credits/quota available
3. No typos in `.env.local`

---

## Common Issues

### "Failed to fetch" Error
**Cause**: Supabase credentials wrong or network issue
**Fix**:
1. Verify credentials in Supabase dashboard
2. Check if Supabase project is paused (free tier)
3. Try pinging: `curl https://YOUR_PROJECT.supabase.co`

### "Invalid API key" Error
**Cause**: OpenAI API key wrong or expired
**Fix**:
1. Generate new key at: https://platform.openai.com/api-keys
2. Update in `.env.local`
3. Restart dev server

### "Cannot read environment variable"
**Cause**: Using `PUBLIC_` prefix for secret or vice versa
**Fix**:
- Secrets (Service Key, OpenAI) → NO `PUBLIC_` prefix
- Public values (URL, Anon Key) → YES `PUBLIC_` prefix

---

## Database Schema Location

Your database is already set up! The schema is at:

```bash
~/25-anos-y/sql/schema.sql
```

It includes:
- `pdfs` table (metadata)
- `chunks` table (text + embeddings)
- `match_chunks()` function (vector search)
- HNSW index for fast similarity search

You don't need to recreate this - just connect with the credentials above!

---

## Current Database Stats

As of embedding completion:
- **Total chunks**: ~6,883
- **All have embeddings**: ✓
- **Date range**: 1988-2024
- **Embedding model**: text-embedding-3-small (1536 dimensions)
- **Index**: HNSW (cosine similarity)

---

## Cost Estimates

### OpenAI API (per 1000 searches)
- Embedding generation: $0.02 (50 tokens avg per query)
- **Monthly estimate** (100 searches/day): ~$0.60

### Supabase Free Tier
- Database: Included
- Bandwidth: 2GB (more than enough)
- If you exceed, upgrade to Pro: $25/month

### Vercel Free Tier
- Bandwidth: 100GB
- Serverless functions: Unlimited (fair use)
- Plenty for internal tool!

**Total estimated cost for MVP**: $0-1/month 🎉
