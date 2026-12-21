-- Migration: Private scheduler sent markers for idempotent maintenance sweeps
-- Timestamp: 2026-12-22

BEGIN;

-- ============================================================================
-- 1. PRIVATE SCHEDULER SENT MARKERS
-- ============================================================================
CREATE TABLE IF NOT EXISTS private.scheduler_sent_markers (
  marker_key text PRIMARY KEY CHECK (length(trim(marker_key)) > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE private.scheduler_sent_markers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.scheduler_sent_markers FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE private.scheduler_sent_markers TO service_role;

COMMIT;
