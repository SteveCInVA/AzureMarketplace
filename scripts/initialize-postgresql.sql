\set ON_ERROR_STOP on

BEGIN;

DO $$
BEGIN
    IF current_database() <> 'deeplynx' THEN
        RAISE EXCEPTION 'Connect to the deeplynx database before initializing extensions';
    END IF;
END;
$$;

CREATE EXTENSION IF NOT EXISTS vector;

SELECT extname, extversion FROM pg_extension WHERE extname = 'vector';

COMMIT;