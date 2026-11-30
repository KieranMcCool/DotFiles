-- SQL connections for the scratch workspace (nvim/lua/myconfig/sql.lua, vim-dadbod URLs).
--
--   cp sql/connections.example.lua sql/connections_private.lua && chmod 600 sql/connections_private.lua
--
-- connections_private.lua is gitignored: NEVER put credentials in this example file. You can
-- also keep the file anywhere else and point $SQL_CONNECTIONS_FILE at it.
--
-- Fields: name (required), url (string, or a function returning one: evaluated when the
-- connection is used, so secrets can come from env vars set in ~/.bashrc_private, `pass`,
-- `secret-tool lookup ...`), projects (optional: scratch folders = repo names this
-- connection is the default for). With exactly one connection, it is always the default.
--
-- Postgres (needs `psql`): put the password in ~/.pgpass (chmod 600), not in the URL: a URL
-- password ends up on psql's command line, visible to other local users via `ps`.
--   ~/.pgpass line: localhost:5432:appdb:app:<password>
-- SQL Server (needs `sqlcmd`, go-sqlcmd recommended): SQL auth; dadbod hands the password to
-- sqlcmd via the SQLCMDPASSWORD environment variable. Add trustServerCertificate=true for
-- self-signed certificates (local docker images, ODBC 18 sqlcmd). A URL without a user makes
-- dadbod pass -E (integrated / Kerberos auth, see ticket #20).
-- Characters like @ : / ? # % in user names or passwords must be URL-encoded (%40 ...).
--
-- WSL2: a SQL Server on the Windows host is not `localhost` with the default NAT networking.
-- Use networkingMode=mirrored in %UserProfile%\.wslconfig, or the host IP from
-- `ip route show default`, and enable TCP/IP + a firewall rule for the server port. Ports
-- published by Docker Desktop are reachable on localhost. Use the Linux sqlcmd/psql, not
-- the Windows .exe ones.
return {
  {
    name = "local-pg",
    url = "postgresql://app@localhost:5432/appdb", -- password from ~/.pgpass
    projects = { "my-api" },
  },
  {
    name = "local-mssql",
    url = function()
      return "sqlserver://app:" .. (vim.env.MSSQL_APP_PASSWORD or "")
        .. "@localhost:1433?database=AppDb&trustServerCertificate=true"
    end,
  },
}
