-- A table whose NOT NULL columns a BEFORE INSERT trigger fills, for
-- PostgrestTriggerFilledColumnIntegrationTests. Their comments carry `@hasDefault`, so the
-- generated Draft leaves them optional. The trigger keeps a `contribution` the insert sends, as an
-- override, and computes it otherwise.
CREATE TABLE trigger_filled (
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  amount INTEGER NOT NULL,
  rate INTEGER NOT NULL,
  contribution INTEGER NOT NULL
);

COMMENT ON COLUMN trigger_filled.rate IS '@hasDefault';
COMMENT ON COLUMN trigger_filled.contribution IS E'amount * rate unless sent.\n@hasDefault';

CREATE FUNCTION trigger_filled_fill() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.rate := coalesce(NEW.rate, 5);
  NEW.contribution := coalesce(NEW.contribution, NEW.amount * NEW.rate);
  RETURN NEW;
END
$$;

CREATE TRIGGER trigger_filled_fill BEFORE INSERT ON trigger_filled
  FOR EACH ROW EXECUTE FUNCTION trigger_filled_fill();

GRANT ALL ON TABLE public.trigger_filled TO anon, authenticated;
