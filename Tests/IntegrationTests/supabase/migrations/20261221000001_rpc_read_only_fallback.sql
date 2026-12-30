-- PostgrestReadOnlyFallbackIntegrationTests.
--
-- Echoes its arguments, so a test can see which ones reached it. Every parameter has a default,
-- so an argument PostgREST reads as an option or a filter over `GET` is lost rather than failing
-- the call. `limit` is a name PostgREST reads as an option of the request.
CREATE FUNCTION public.echo_arguments(
  payload JSONB DEFAULT NULL,
  "limit" INTEGER DEFAULT NULL,
  note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
AS $$
  SELECT jsonb_build_object('payload', payload, 'limit', "limit", 'note', note);
$$;

GRANT EXECUTE ON FUNCTION public.echo_arguments(JSONB, INTEGER, TEXT) TO anon, authenticated;

-- Returns `note` three times, so a count shows that the argument reached it.
CREATE FUNCTION public.repeat_note(note TEXT)
RETURNS SETOF TEXT
LANGUAGE sql
STABLE
AS $$
  SELECT note FROM generate_series(1, 3);
$$;

GRANT EXECUTE ON FUNCTION public.repeat_note(TEXT) TO anon, authenticated;
