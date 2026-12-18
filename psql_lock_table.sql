CREATE OR REPLACE FUNCTION prevent_table_modification()
RETURNS trigger AS $$
BEGIN
    RAISE EXCEPTION 'Table % is permanently locked against modifications.', TG_TABLE_NAME;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER lock_table_permanently
BEFORE INSERT OR UPDATE OR DELETE OR TRUNCATE ON schema_migrations
FOR EACH STATEMENT
EXECUTE FUNCTION prevent_table_modification();
