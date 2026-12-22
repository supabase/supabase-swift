-- Tables whose columns are named like PostgREST request options, for
-- PostgrestReservedColumnIntegrationTests: unquoted, a filter on such a column is dropped.
CREATE TABLE reserved_columns (
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tag TEXT NOT NULL,
  "limit" INTEGER NOT NULL,
  "order" INTEGER NOT NULL,
  "select" INTEGER NOT NULL
);

CREATE TABLE reserved_column_children (
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  parent_id INTEGER NOT NULL REFERENCES reserved_columns (id) ON DELETE CASCADE,
  "order" INTEGER NOT NULL
);

GRANT ALL ON TABLE public.reserved_columns, public.reserved_column_children TO anon, authenticated;
GRANT USAGE, SELECT ON SEQUENCE public.reserved_columns_id_seq, public.reserved_column_children_id_seq
  TO anon, authenticated;
