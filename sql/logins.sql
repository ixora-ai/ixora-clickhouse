-- The agent's login, analyst_ro, and the limits on its queries.
--
-- Ixora sets no read-only session setting on a ClickHouse source, so these
-- grants are the whole boundary: analyst_ro may SELECT in the database
-- analytics and nothing else. It cannot write, create, read other databases
-- or call table functions such as url() and file(), which need grants of
-- their own.
--
-- A settings profile is a named set of query settings attached to a login.
-- agent_limits stops a query after 30 seconds or 1 GB of memory and caps a
-- result at 10,000 rows. The Toolbox ClickHouse source has no field for
-- settings, so the login is the only place to put these limits. CONST stops
-- the login from changing them in a query.
--
-- scripts/setup.sh runs this as the admin login and replaces
-- {analyst_password} with CH_ANALYST_PASSWORD first.
CREATE SETTINGS PROFILE OR REPLACE agent_limits SETTINGS
    max_execution_time = 30 CONST,
    max_memory_usage = 1000000000 CONST,
    max_result_rows = 10000 CONST,
    result_overflow_mode = 'throw' CONST;

CREATE USER OR REPLACE analyst_ro
    IDENTIFIED WITH sha256_password BY '{analyst_password}'
    SETTINGS PROFILE 'agent_limits';

GRANT SELECT ON analytics.* TO analyst_ro;
