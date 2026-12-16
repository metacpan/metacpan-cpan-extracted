-- Migration: room for new API keys on MySQL and MariaDB
-- Apply to databases created before api_keys.value held 36 characters.
--
-- New API keys are 36-character strings. Older databases declared the column
-- VARCHAR(16) and stored each key's 16 raw bytes there. Without this change,
-- creating a new API key fails because the value does not fit, and keys stored
-- in a text column with a character set other than binary (such as latin1)
-- are not found. VARBINARY keeps the bytes of the keys already stored, so they
-- keep working.

ALTER TABLE api_keys MODIFY value VARBINARY(36) NOT NULL;
