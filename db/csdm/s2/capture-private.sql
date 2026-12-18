-- Same-session fingerprint used by the isolated CI, includes all private rows.
SET TIME ZONE 'UTC';
CREATE TEMP TABLE s2_hashes(tname text,hash text);
DO $$ DECLARE t record; h text; BEGIN
 FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='csdm' ORDER BY tablename LOOP
  EXECUTE format('SELECT encode(sha256(convert_to(coalesce(string_agg(to_jsonb(x)::text,E''\\n'' ORDER BY to_jsonb(x)::text COLLATE "C"),''''),''UTF8'')),''hex'') FROM csdm.%I x',t.tablename) INTO h;
  INSERT INTO s2_hashes VALUES(t.tablename,h);
 END LOOP;
END $$;
SELECT tname,hash FROM s2_hashes ORDER BY tname;
