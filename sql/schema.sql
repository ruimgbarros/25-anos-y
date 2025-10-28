-- Y (Ípsilon) Corpus Database Schema
-- PostgreSQL + pgvector for semantic search

-- Enable pgvector extension
CREATE EXTENSION IF NOT EXISTS vector;

-- Table: pdfs
-- Stores metadata about each PDF file
CREATE TABLE IF NOT EXISTS pdfs (
  id SERIAL PRIMARY KEY,
  file_path TEXT NOT NULL UNIQUE,
  date DATE NOT NULL,
  year INTEGER NOT NULL,
  pages INTEGER,
  extraction_quality FLOAT,
  total_chars INTEGER,
  created_at TIMESTAMP DEFAULT NOW()
);

-- Index for faster date filtering
CREATE INDEX IF NOT EXISTS idx_pdfs_date ON pdfs(date);
CREATE INDEX IF NOT EXISTS idx_pdfs_year ON pdfs(year);

-- Table: chunks
-- Stores text chunks with embeddings for semantic search
CREATE TABLE IF NOT EXISTS chunks (
  id SERIAL PRIMARY KEY,
  pdf_id INTEGER REFERENCES pdfs(id) ON DELETE CASCADE,
  chunk_index INTEGER NOT NULL,
  content TEXT NOT NULL,
  page_number INTEGER,
  char_count INTEGER,
  embedding vector(1536), -- OpenAI text-embedding-3-small
  created_at TIMESTAMP DEFAULT NOW()
);

-- Index for faster PDF filtering
CREATE INDEX IF NOT EXISTS idx_chunks_pdf_id ON chunks(pdf_id);

-- Vector similarity search index (HNSW for performance)
-- This index speeds up cosine similarity searches
CREATE INDEX IF NOT EXISTS idx_chunks_embedding
  ON chunks
  USING hnsw (embedding vector_cosine_ops);

-- Table: entities (optional - for Named Entity Recognition)
-- Stores extracted people, organizations, locations
CREATE TABLE IF NOT EXISTS entities (
  id SERIAL PRIMARY KEY,
  chunk_id INTEGER REFERENCES chunks(id) ON DELETE CASCADE,
  entity_text TEXT NOT NULL,
  entity_type TEXT NOT NULL, -- PERSON, ORG, LOCATION, MISC
  confidence FLOAT,
  created_at TIMESTAMP DEFAULT NOW()
);

-- Index for entity searches
CREATE INDEX IF NOT EXISTS idx_entities_chunk_id ON entities(chunk_id);
CREATE INDEX IF NOT EXISTS idx_entities_type ON entities(entity_type);
CREATE INDEX IF NOT EXISTS idx_entities_text ON entities(entity_text);

-- Function: match_chunks
-- Performs vector similarity search with optional filters
CREATE OR REPLACE FUNCTION match_chunks (
  query_embedding vector(1536),
  match_threshold float DEFAULT 0.7,
  match_count int DEFAULT 10,
  filter_year int DEFAULT NULL,
  filter_start_date date DEFAULT NULL,
  filter_end_date date DEFAULT NULL
)
RETURNS TABLE (
  id bigint,
  content text,
  similarity float,
  pdf_date date,
  file_path text,
  page_number int
)
LANGUAGE sql STABLE
AS $$
  SELECT
    c.id,
    c.content,
    1 - (c.embedding <=> query_embedding) AS similarity,
    p.date AS pdf_date,
    p.file_path,
    c.page_number
  FROM chunks c
  JOIN pdfs p ON c.pdf_id = p.id
  WHERE
    1 - (c.embedding <=> query_embedding) > match_threshold
    AND (filter_year IS NULL OR p.year = filter_year)
    AND (filter_start_date IS NULL OR p.date >= filter_start_date)
    AND (filter_end_date IS NULL OR p.date <= filter_end_date)
  ORDER BY c.embedding <=> query_embedding
  LIMIT match_count;
$$;

-- Function: search_with_entities
-- Hybrid search: vector similarity + entity filtering
CREATE OR REPLACE FUNCTION search_with_entities (
  query_embedding vector(1536),
  entity_filter text DEFAULT NULL,
  match_threshold float DEFAULT 0.7,
  match_count int DEFAULT 10
)
RETURNS TABLE (
  id bigint,
  content text,
  similarity float,
  pdf_date date,
  file_path text,
  matching_entities text[]
)
LANGUAGE sql STABLE
AS $$
  SELECT
    c.id,
    c.content,
    1 - (c.embedding <=> query_embedding) AS similarity,
    p.date AS pdf_date,
    p.file_path,
    ARRAY_AGG(DISTINCT e.entity_text) FILTER (WHERE e.entity_text IS NOT NULL) AS matching_entities
  FROM chunks c
  JOIN pdfs p ON c.pdf_id = p.id
  LEFT JOIN entities e ON c.id = e.chunk_id
  WHERE
    1 - (c.embedding <=> query_embedding) > match_threshold
    AND (
      entity_filter IS NULL
      OR EXISTS (
        SELECT 1 FROM entities e2
        WHERE e2.chunk_id = c.id
        AND LOWER(e2.entity_text) LIKE LOWER('%' || entity_filter || '%')
      )
    )
  GROUP BY c.id, c.content, c.embedding, query_embedding, p.date, p.file_path
  ORDER BY c.embedding <=> query_embedding
  LIMIT match_count;
$$;

-- View: corpus_stats
-- Quick statistics about the corpus
CREATE OR REPLACE VIEW corpus_stats AS
SELECT
  COUNT(DISTINCT p.id) as total_pdfs,
  COUNT(c.id) as total_chunks,
  COUNT(c.embedding) as embedded_chunks,
  ROUND(COUNT(c.embedding)::numeric / NULLIF(COUNT(c.id), 0)::numeric * 100, 2) as embedding_coverage_pct,
  MIN(p.date) as earliest_date,
  MAX(p.date) as latest_date,
  SUM(p.pages) as total_pages,
  COUNT(DISTINCT e.id) as total_entities
FROM pdfs p
LEFT JOIN chunks c ON p.id = c.pdf_id
LEFT JOIN entities e ON c.id = e.chunk_id;

-- View: stats_by_year
-- Statistics grouped by year
CREATE OR REPLACE VIEW stats_by_year AS
SELECT
  p.year,
  COUNT(DISTINCT p.id) as pdfs,
  COUNT(c.id) as chunks,
  SUM(p.pages) as pages,
  AVG(p.extraction_quality) as avg_quality,
  COUNT(e.id) as entities
FROM pdfs p
LEFT JOIN chunks c ON p.id = c.pdf_id
LEFT JOIN entities e ON c.id = e.chunk_id
GROUP BY p.year
ORDER BY p.year;

-- Grant permissions (adjust role name as needed)
-- GRANT ALL ON ALL TABLES IN SCHEMA public TO postgres;
-- GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO postgres;
-- GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO postgres;
