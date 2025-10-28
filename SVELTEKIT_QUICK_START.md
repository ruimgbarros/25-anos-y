# Y Magazine Archive Search - Quick Start Guide

## 🚀 Create New Repo & Deploy in 30 Minutes

### Step 1: Initialize SvelteKit Project (5 min)

```bash
# Create new SvelteKit project
npm create svelte@latest y-corpus-search

# When prompted, choose:
# - Skeleton project ✓
# - JavaScript (NO TypeScript) ✓
# - ESLint ✓
# - Prettier ✓
# - Playwright NO
# - Vitest NO

cd y-corpus-search

# Install dependencies
npm install

# Install required packages
npm install @supabase/supabase-js openai

# Install Tailwind CSS
npx svelte-add@latest tailwindcss
npm install
```

### Step 2: Copy CLAUDE.md to New Repo

```bash
# Copy the CLAUDE.md file
cp ~/25-anos-y/SVELTEKIT_CLAUDE_MD.md ./CLAUDE.md
```

### Step 3: Setup Environment Variables (2 min)

Create `.env.local` in your project root:

```env
# Supabase (from ~/25-anos-y/.env)
PUBLIC_SUPABASE_URL=https://your-project.supabase.co
PUBLIC_SUPABASE_ANON_KEY=eyJhbGc...
SUPABASE_SERVICE_KEY=eyJhbGc...

# OpenAI (from ~/25-anos-y/.env)
OPENAI_API_KEY=sk-proj-...
```

**To get these values:**
```bash
# From your data processing repo
cd ~/25-anos-y
cat .env | grep SUPABASE
cat .env | grep OPENAI
```

### Step 4: Create Project Structure (3 min)

```bash
# Create directories
mkdir -p src/lib/server
mkdir -p src/lib/components
mkdir -p src/routes/api/search

# Files to create (see code templates below):
# src/lib/server/supabase.js
# src/lib/server/openai.js
# src/routes/api/search/+server.js
# src/lib/components/SearchResult.svelte
# src/lib/components/ChatMessage.svelte
# src/routes/+page.svelte
```

### Step 5: Initialize Git & Push to GitHub (3 min)

```bash
# Initialize git
git init
git add .
git commit -m "Initial commit: Y Magazine Archive Search MVP"

# Create repo on GitHub
# Go to: https://github.com/new
# Name: y-corpus-search
# Private repo
# Don't initialize with README (you already have one)

# Push to GitHub
git remote add origin git@github.com:YOUR_USERNAME/y-corpus-search.git
git branch -M main
git push -u origin main
```

### Step 6: Deploy to Vercel (5 min)

```bash
# Install Vercel CLI
npm i -g vercel

# Login
vercel login

# Deploy
vercel

# When prompted:
# - Set up and deploy? Y
# - Which scope? (your account)
# - Link to existing project? N
# - What's your project's name? y-corpus-search
# - In which directory? ./
# - Want to override settings? N

# Add environment variables in Vercel dashboard
# Go to: vercel.com/YOUR_USERNAME/y-corpus-search/settings/environment-variables
# Add all 4 variables from .env.local

# Deploy to production
vercel --prod
```

---

## 📋 Code Templates

### `src/lib/server/supabase.js`

```javascript
import { createClient } from '@supabase/supabase-js';
import { SUPABASE_SERVICE_KEY } from '$env/static/private';
import { PUBLIC_SUPABASE_URL } from '$env/static/public';

export const supabaseServer = createClient(
  PUBLIC_SUPABASE_URL,
  SUPABASE_SERVICE_KEY
);
```

### `src/lib/server/openai.js`

```javascript
import OpenAI from 'openai';
import { OPENAI_API_KEY } from '$env/static/private';

export const openai = new OpenAI({
  apiKey: OPENAI_API_KEY
});

/**
 * Generate embedding for a text query
 * @param {string} text - The text to generate embedding for
 * @returns {Promise<number[]>} - 1536-dimensional embedding vector
 */
export async function generateEmbedding(text) {
  const response = await openai.embeddings.create({
    model: 'text-embedding-3-small',
    input: text
  });
  return response.data[0].embedding;
}
```

### `src/routes/api/search/+server.js`

```javascript
import { json } from '@sveltejs/kit';
import { supabaseServer } from '$lib/server/supabase';
import { generateEmbedding } from '$lib/server/openai';

export async function POST({ request }) {
  try {
    const { query } = await request.json();

    if (!query || query.trim() === '') {
      return json({ error: 'Query is required' }, { status: 400 });
    }

    // Generate embedding
    const embedding = await generateEmbedding(query);

    // Search database
    const { data, error } = await supabaseServer.rpc('match_chunks', {
      query_embedding: embedding,
      match_threshold: 0.7,
      match_count: 10,
      filter_year: null,
      filter_start_date: null,
      filter_end_date: null
    });

    if (error) throw error;

    return json({
      success: true,
      results: data,
      query: query
    });

  } catch (error) {
    console.error('Search error:', error);
    return json(
      { success: false, error: error.message },
      { status: 500 }
    );
  }
}
```

### `src/lib/components/SearchResult.svelte`

```svelte
<script>
  export let result;

  function formatDate(dateStr) {
    return new Date(dateStr).toLocaleDateString('pt-PT', {
      year: 'numeric',
      month: 'long',
      day: 'numeric'
    });
  }
</script>

<div class="bg-white rounded-lg shadow-sm p-4 mb-3 border border-gray-200 hover:shadow-md transition-shadow">
  <div class="flex justify-between items-center mb-2">
    <span class="text-sm text-gray-600">{formatDate(result.pdf_date)}</span>
    <span class="text-xs bg-blue-100 text-blue-800 px-2 py-1 rounded">
      {(result.similarity * 100).toFixed(1)}% relevante
    </span>
  </div>

  <p class="text-gray-800 mb-3 leading-relaxed">{result.content}</p>

  <div class="flex justify-between items-center text-xs text-gray-500">
    <span class="truncate max-w-xs">{result.file_path}</span>
    <span>Página {result.page_number}</span>
  </div>
</div>
```

### `src/lib/components/ChatMessage.svelte`

```svelte
<script>
  import SearchResult from './SearchResult.svelte';

  export let role;
  export let content;
  export let results = [];
</script>

<div class="message mb-4 {role === 'user' ? 'flex justify-end' : 'flex justify-start'}">
  <div class="max-w-3xl {role === 'user' ? 'bg-blue-600 text-white' : 'bg-gray-100'} rounded-lg p-4">
    <div class="message-content">
      {content}
    </div>

    {#if results && results.length > 0}
      <div class="results mt-4 space-y-3">
        {#each results as result}
          <SearchResult {result} />
        {/each}
      </div>
    {/if}
  </div>
</div>
```

### `src/routes/+page.svelte`

```svelte
<script>
  import ChatMessage from '$lib/components/ChatMessage.svelte';

  let messages = [
    {
      role: 'assistant',
      content: 'Olá! Pergunta-me sobre os arquivos da revista Y.',
      timestamp: new Date()
    }
  ];

  let query = '';
  let loading = false;
  let messagesContainer;

  $: if (messagesContainer && messages.length) {
    setTimeout(() => {
      messagesContainer.scrollTop = messagesContainer.scrollHeight;
    }, 100);
  }

  async function handleSearch() {
    if (!query.trim() || loading) return;

    const userQuery = query;
    query = '';

    messages = [...messages, {
      role: 'user',
      content: userQuery,
      timestamp: new Date()
    }];

    loading = true;

    try {
      const response = await fetch('/api/search', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ query: userQuery })
      });

      const data = await response.json();

      if (!response.ok) {
        throw new Error(data.error || 'Erro ao pesquisar');
      }

      const resultCount = data.results?.length || 0;
      const responseText = resultCount > 0
        ? `Encontrei ${resultCount} resultado${resultCount > 1 ? 's' : ''}:`
        : 'Não encontrei resultados. Tenta reformular a pergunta.';

      messages = [...messages, {
        role: 'assistant',
        content: responseText,
        results: data.results || [],
        timestamp: new Date()
      }];

    } catch (error) {
      messages = [...messages, {
        role: 'assistant',
        content: `Erro: ${error.message}`,
        timestamp: new Date()
      }];
    } finally {
      loading = false;
    }
  }
</script>

<svelte:head>
  <title>Y Magazine Archive Search</title>
</svelte:head>

<div class="h-screen flex flex-col bg-gray-50">
  <header class="bg-white border-b px-6 py-4">
    <h1 class="text-2xl font-bold text-gray-900">Arquivo Y Magazine</h1>
    <p class="text-sm text-gray-600">Pesquisa semântica (1988-2024)</p>
  </header>

  <div bind:this={messagesContainer} class="flex-1 overflow-y-auto px-6 py-4 space-y-4">
    {#each messages as message}
      <ChatMessage
        role={message.role}
        content={message.content}
        results={message.results || []}
      />
    {/each}

    {#if loading}
      <div class="flex justify-start">
        <div class="bg-gray-100 rounded-lg p-4">
          <span class="text-gray-600">🔍 A pesquisar...</span>
        </div>
      </div>
    {/if}
  </div>

  <div class="bg-white border-t px-6 py-4">
    <form on:submit|preventDefault={handleSearch} class="flex space-x-3">
      <input
        type="text"
        bind:value={query}
        placeholder="Quando escrevemos sobre... ?"
        disabled={loading}
        class="flex-1 px-4 py-3 border rounded-lg focus:outline-none focus:ring-2 focus:ring-blue-500 disabled:bg-gray-100"
      />
      <button
        type="submit"
        disabled={loading || !query.trim()}
        class="px-6 py-3 bg-blue-600 text-white rounded-lg hover:bg-blue-700 disabled:opacity-50 transition-colors"
      >
        {loading ? 'A pesquisar...' : 'Pesquisar'}
      </button>
    </form>
  </div>
</div>
```

---

## ✅ Testing Checklist

After deploying, test these queries:

1. **General topic**: "economia portuguesa"
2. **Person name**: "António Guterres"
3. **Temporal**: "eleições 2015"
4. **Empty query**: Should show error
5. **Typo**: "ecnomia" (should still work with embeddings)

---

## 🎯 Success Metrics

- [ ] Search works end-to-end
- [ ] Results display in < 3 seconds
- [ ] Works on mobile
- [ ] No console errors
- [ ] Dates display correctly (Portuguese format)
- [ ] Results are relevant

---

## 📞 Need Help?

- Check CLAUDE.md for detailed guidelines
- Review data processing repo: `~/25-anos-y/`
- Database schema: `~/25-anos-y/sql/schema.sql`
