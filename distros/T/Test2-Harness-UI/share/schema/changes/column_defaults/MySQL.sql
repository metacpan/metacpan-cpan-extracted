-- Migration: column defaults for MySQL and MariaDB
-- Apply to databases created from an older release's share/schema/MySQL.sql, which declared none of these defaults.
--
-- The UI always gives these columns a value. Without the defaults, other code that leaves one of these columns out
-- gets an error on a server in strict mode. On a server not in strict mode it gets the enum's first value, so a new
-- user becomes an admin.

ALTER TABLE users    ALTER COLUMN role   SET DEFAULT 'user';
ALTER TABLE api_keys ALTER COLUMN status SET DEFAULT 'active';
ALTER TABLE runs     ALTER COLUMN status SET DEFAULT 'pending';
ALTER TABLE runs     ALTER COLUMN mode   SET DEFAULT 'qvfd';
ALTER TABLE jobs     ALTER COLUMN status SET DEFAULT 'pending';
