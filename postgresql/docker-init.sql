SELECT 'CREATE DATABASE ponyircbot_test' WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = 'ponyircbot_test')\gexec

DO $$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'ponyircbot') THEN
    CREATE ROLE ponyircbot WITH LOGIN SUPERUSER PASSWORD 'ponyircbot_test';
  END IF;
END
$$;
