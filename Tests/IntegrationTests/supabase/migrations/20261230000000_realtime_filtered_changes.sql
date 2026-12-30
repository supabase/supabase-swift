-- Tables for RealtimePostgresFilterIntegrationTests, one per setup that changes what a filtered
-- Postgres change delivers: the default replica identity, REPLICA IDENTITY FULL, and
-- REPLICA IDENTITY FULL with row level security.
CREATE TABLE realtime_default_identity (
  id INTEGER PRIMARY KEY,
  room TEXT NOT NULL,
  body TEXT NOT NULL
);

CREATE TABLE realtime_full_identity (LIKE realtime_default_identity INCLUDING ALL);
ALTER TABLE realtime_full_identity REPLICA IDENTITY FULL;

CREATE TABLE realtime_full_identity_rls (LIKE realtime_default_identity INCLUDING ALL);
ALTER TABLE realtime_full_identity_rls REPLICA IDENTITY FULL;
ALTER TABLE realtime_full_identity_rls ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Allow all operations" ON realtime_full_identity_rls
  FOR ALL USING (true) WITH CHECK (true);

GRANT ALL ON TABLE
  realtime_default_identity, realtime_full_identity, realtime_full_identity_rls
TO anon, authenticated;

ALTER PUBLICATION supabase_realtime ADD TABLE
  realtime_default_identity, realtime_full_identity, realtime_full_identity_rls, temporal_values;
