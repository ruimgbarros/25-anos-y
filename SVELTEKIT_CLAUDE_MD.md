# CRITICAL: Planning-First Workflow for Y Magazine Archive Search

## Project Context

**Y Magazine Archive Search** - Internal semantic search tool for Público's Y magazine archives (1988-2024)

- **Database**: Supabase PostgreSQL with pgvector extension
- **Embeddings**: 6,883 text chunks using OpenAI text-embedding-3-small (1536 dimensions)
- **Frontend**: SvelteKit 5 (JavaScript, no TypeScript)
- **Styling**: Tailwind CSS
- **Deployment**: Vercel

## Architecture Overview

```
User Query
    ↓
SvelteKit Frontend (Chat Interface)
    ↓
/api/search endpoint
    ↓
OpenAI Embeddings API (generate query embedding)
    ↓
Supabase match_chunks() function
    ↓
Return top 10 results by cosine similarity
    ↓
Display in chat with metadata (date, source, page)
```

## Database Schema

### Tables
- **pdfs**: Metadata for each magazine issue (date, year, pages, quality)
- **chunks**: Text chunks with embeddings (content, page_number, embedding vector)
- **entities**: Optional NER data (not yet implemented)

### Key Function
```sql
match_chunks(
  query_embedding vector(1536),
  match_threshold float DEFAULT 0.7,
  match_count int DEFAULT 10,
  filter_year int DEFAULT NULL,
  filter_start_date date DEFAULT NULL,
  filter_end_date date DEFAULT NULL
)
```

Returns: id, content, similarity, pdf_date, file_path, page_number

### Indexes
- HNSW index on `chunks.embedding` for fast cosine similarity search
- Indexes on pdfs(date), pdfs(year), chunks(pdf_id)
- Partial index on chunks WHERE embedding IS NULL

## Development Philosophy

### Core Beliefs
- **Journalism-first**: Accuracy and relevance matter more than speed
- **Simple over clever**: Readable code beats optimization for this scale
- **Incremental features**: MVP first, enhance later
- **User research context**: This is for journalists researching their own archives

### Code Style
- JavaScript (no TypeScript) - keep it accessible
- Svelte components - small, focused, reusable
- Tailwind for styling - utility-first, consistent
- Comments for "why", not "what"

## File Structure

```
src/
├── lib/
│   ├── server/          # Server-only code (API keys, database)
│   │   ├── supabase.js  # Supabase client with service key
│   │   └── openai.js    # OpenAI client + embedding generation
│   └── components/      # Reusable Svelte components
│       ├── ChatMessage.svelte
│       ├── SearchResult.svelte
│       └── ...
├── routes/
│   ├── +page.svelte     # Main chat interface
│   └── api/
│       └── search/
│           └── +server.js  # Search endpoint (POST)
└── app.css              # Global Tailwind imports
```

## Implementation Guidelines

### When Adding Features

1. **Research First**: Use WebSearch/WebFetch to find best practices
2. **Plan in IMPLEMENTATION_PLAN.md**: Break into 3-5 stages
3. **Get approval**: Wait for explicit "go ahead"
4. **Test thoroughly**: Especially search relevance

### Search Quality Principles

- **Similarity threshold**: 0.7 is good starting point (70% semantic match)
- **Result count**: Default 10, but allow users to adjust later
- **Query formulation**: Users will use natural language - don't force keyword style
- **Date filtering**: Critical for journalism - implement UI controls when ready

### Error Handling

- **API failures**: Show user-friendly Portuguese error messages
- **Empty results**: Suggest reformulating query, not just "no results"
- **Slow searches**: Show loading state immediately
- **Supabase timeouts**: Catch and retry once, then fail gracefully

## Current State

### Completed (Data Processing Repo)
✅ PDF text extraction (OLM OCR)
✅ Text chunking (overlap strategy)
✅ Embedding generation (all 6,883 chunks)
✅ Supabase database with pgvector
✅ HNSW index for vector search
✅ match_chunks() function with date filtering

### MVP (Current Project - End of Day Goal)
🔄 SvelteKit project setup
🔄 Search API endpoint
🔄 Chat interface
🔄 Result display with metadata
🔄 Vercel deployment

### Post-MVP Enhancements

#### Phase 2 (Week 2)
- [ ] AI reranking with Claude (optional quality improvement)
- [ ] Date range filter UI (backend already supports it)
- [ ] Query history (localStorage first, then DB)
- [ ] Better result highlighting
- [ ] Copy/share results

#### Phase 3 (Week 3)
- [ ] Supabase Auth integration
- [ ] Save queries to database (requires new table)
- [ ] User accounts and saved searches
- [ ] Advanced filters (similarity threshold, result count)
- [ ] Export results (PDF, CSV)

#### Phase 4 (Later)
- [ ] Analytics dashboard (most searched topics, etc.)
- [ ] Collaborative features (share searches with colleagues)
- [ ] Citation export (BibTeX, JSON-LD)
- [ ] Full-text search hybrid (BM25 + vector)

## Key Technical Decisions

### Why No Reranking in MVP?
- **Time constraint**: 6 hours for MVP
- **Quality**: OpenAI embeddings + pgvector already quite good
- **Cost**: Can add later if needed ($0.001/search with Cohere)
- **Complexity**: Keep it simple first

### Why JavaScript Not TypeScript?
- **Team preference**: More accessible to non-TypeScript developers
- **Speed**: Faster development for MVP
- **Simple scale**: This project doesn't need complex types

### Why Vercel?
- **Speed**: Zero-config deployment
- **Free tier**: Works for internal tool
- **SvelteKit optimized**: Built-in adapter
- **Easy env vars**: UI for secrets management

### Why Chat Interface Not Traditional Search?
- **Natural language**: Journalists ask questions naturally
- **Context**: Chat shows search history
- **Iteration**: Easy to refine searches
- **Modern UX**: Familiar pattern (ChatGPT-style)

## Environment Variables

### Required
```env
PUBLIC_SUPABASE_URL=https://xxx.supabase.co
PUBLIC_SUPABASE_ANON_KEY=eyJxxx...  # Public, safe for client
SUPABASE_SERVICE_KEY=eyJxxx...      # Server-only, bypass RLS
OPENAI_API_KEY=sk-proj-xxx...       # Server-only
```

### Security Notes
- Use `PUBLIC_` prefix only for truly public vars
- Use `$env/static/private` for secrets (server-only)
- Never commit `.env.local` to git
- Vercel dashboard for production env vars

## Common Patterns

### Calling Supabase RPC Function
```javascript
const { data, error } = await supabaseServer.rpc('match_chunks', {
  query_embedding: embedding,
  match_threshold: 0.7,
  match_count: 10,
  filter_year: null,
  filter_start_date: null,
  filter_end_date: null
});
```

### Generating Query Embedding
```javascript
import { generateEmbedding } from '$lib/server/openai';

const embedding = await generateEmbedding(userQuery);
// Returns: number[] with 1536 dimensions
```

### SvelteKit API Endpoint Pattern
```javascript
// +server.js
import { json } from '@sveltejs/kit';

export async function POST({ request }) {
  try {
    const { query } = await request.json();
    // ... do work ...
    return json({ success: true, data });
  } catch (error) {
    return json({ error: error.message }, { status: 500 });
  }
}
```

## Testing Strategy

### Manual Testing (MVP)
- [ ] Search works end-to-end
- [ ] Results display correctly
- [ ] Dates format properly (pt-PT)
- [ ] Loading states show/hide
- [ ] Errors show user-friendly messages
- [ ] Works on mobile (responsive)

### Quality Checks
- [ ] Relevant results for: "economia portuguesa"
- [ ] Finds people: "António Guterres"
- [ ] Temporal queries: "eleições 2015"
- [ ] Handles typos gracefully
- [ ] Empty results give helpful feedback

## Deployment Checklist

- [ ] Environment variables set in Vercel
- [ ] Build succeeds (`npm run build`)
- [ ] Preview deployment works
- [ ] Production deployment tested
- [ ] API endpoints accessible
- [ ] CORS not blocking requests
- [ ] Search performance acceptable (<3s)

## Important Reminders

**NEVER**:
- Commit API keys or secrets
- Use TypeScript (project decision)
- Deploy without testing search quality
- Ignore Supabase rate limits (free tier)

**ALWAYS**:
- Test with real Portuguese queries
- Check result relevance, not just technical function
- Consider journalist use cases
- Keep UI simple and accessible
- Monitor OpenAI API costs

## Support Resources

### Documentation
- [SvelteKit Docs](https://kit.svelte.dev/docs)
- [Supabase Vector Docs](https://supabase.com/docs/guides/ai/vector-search)
- [OpenAI Embeddings API](https://platform.openai.com/docs/guides/embeddings)
- [pgvector GitHub](https://github.com/pgvector/pgvector)

### Data Processing Repo
- Location: `~/25-anos-y/`
- Contains: R scripts, SQL schema, PDFs, embeddings generation

## Questions to Answer Before Adding Features

1. **Is this serving journalists' needs?**
2. **Can we measure if it improved search quality?**
3. **What's the simplest implementation?**
4. **Does it work with existing data/schema?**
5. **Is it worth the complexity?**

---

This is a data journalism tool. Accuracy and usefulness matter more than fancy features. When in doubt, ask: "Does this help journalists find relevant articles faster?"
