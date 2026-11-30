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
-- connection is the default for), krb5_principal (optional: user@REALM for :SqlKinit).
-- With exactly one connection, it is always the default.
--
-- Postgres (needs `psql`): put the password in ~/.pgpass (chmod 600), not in the URL: a URL
-- password ends up on psql's command line, visible to other local users via `ps`.
--   ~/.pgpass line: localhost:5432:appdb:app:<password>
-- SQL Server (needs `sqlcmd`, go-sqlcmd recommended): SQL auth; dadbod hands the password to
-- sqlcmd via the SQLCMDPASSWORD environment variable. Add trustServerCertificate=true for
-- self-signed certificates (local docker images, ODBC 18 sqlcmd).
-- Characters like @ : / ? # % in user names or passwords must be URL-encoded (%40 ...).
--
-- SQL Server auth modes (decided by the URL; nvim runs sql/bin/sqlcmd, a shim that picks the client):
--   user in the URL                  -> SQL auth                  -> first sqlcmd on PATH
--   no user, no authentication=...   -> dadbod passes -E          -> ODBC sqlcmd (mssql-tools18)
--                                       (Windows/Kerberos)
--   authentication=ActiveDirectory*  -> --authentication-method  -> go-sqlcmd
-- go-sqlcmd cannot do Kerberos on Linux (-E falls back to NTLM: "Login failed for user ''") and
-- the ODBC sqlcmd has no Entra flag, so install whichever the connections you use need.
-- Overrides: SQLCMD_ODBC=/path, SQLCMD_GO=/path; vim.g.sql_sqlcmd_shim = false disables the shim.
--
-- Windows / Kerberos setup (`dotfiles-doctor` checks the tools, group "SQL auth"):
--   1. Packages: krb5 client tools (fedora krb5-workstation, ubuntu krb5-user, arch/alpine krb5)
--      and mssql-tools18 (Microsoft's packages.microsoft.com repo; see dotfiles-doctor hints).
--   2. /etc/krb5.conf for your AD realm (realm names are UPPERCASE). Minimal:
--        [libdefaults]
--          default_realm = CORP.EXAMPLE.COM
--          dns_lookup_kdc = true          # AD publishes _kerberos._tcp SRV records
--          rdns = false
--          udp_preference_limit = 0       # TCP: AD tickets (with PAC) exceed the UDP size
--        [domain_realm]
--          .corp.example.com = CORP.EXAMPLE.COM
--      Without DNS SRV records, add [realms] CORP.EXAMPLE.COM = { kdc = dc1.corp.example.com }.
--   3. A ticket: `kinit jdoe@CORP.EXAMPLE.COM` in a shell, or :SqlKinit in nvim (uses the
--      connection's krb5_principal, else $SQL_KRB5_PRINCIPAL). It lasts ~10 h; `kinit -R`
--      renews it. `klist` (or :SqlKlist) shows it.
--   4. The host in the URL must be the FQDN the server's SPN MSSQLSvc/<fqdn>:<port> is registered
--      for (not an IP, localhost or a short name). :SqlKlist runs `kvno` on it: "Server not found
--      in Kerberos database" means no SPN for that name. Use a fixed port rather than a named
--      instance via SQL Browser (UDP 1434 is often blocked, especially from WSL2), and
--      trustServerCertificate=true rather than encrypt=... (the -N syntax differs between clients).
--   5. Check it worked: select auth_scheme from sys.dm_exec_connections where session_id = @@SPID
--      -> KERBEROS.
--   Credential cache: Fedora defaults to KCM:, Ubuntu to FILE:/tmp/krb5cc_<uid>; both work with the
--   ODBC sqlcmd. The SQL nvim inherits the tmux server's environment: set KRB5CCNAME/KRB5_CONFIG
--   before tmux starts (or `tmux setenv -g KRB5CCNAME ...` and restart the SQL nvim).
--   Postgres GSSAPI is not covered here.
--
-- Microsoft Entra ID (Azure SQL / Fabric / Entra-enabled SQL Server): go-sqlcmd only.
--   ActiveDirectoryDefault + `az login` (WSL2: `az login --use-device-code`) is recommended: az
--   caches the token, so every query and completion fetch works without prompting.
--   ActiveDirectoryInteractive opens a browser for every sqlcmd run (incl. completion) and needs a
--   browser launcher on WSL2 (wslview / $BROWSER). ActiveDirectoryPassword exists too (no MFA;
--   often blocked by tenant policy). Check `sqlcmd --help` before using other method names.
--
-- WSL2: a SQL Server on the Windows host is not `localhost` with the default NAT networking.
-- Use networkingMode=mirrored in %UserProfile%\.wslconfig, or the host IP from
-- `ip route show default`, and enable TCP/IP + a firewall rule for the server port. Ports
-- published by Docker Desktop are reachable on localhost. Use the Linux sqlcmd/psql, not
-- the Windows .exe ones.
-- WSL2 + Kerberos: no domain join is needed, but WSL cannot use the Windows logon ticket: run
-- `kinit user@REALM` inside the distro against the corporate KDC (AD domain controllers, port 88).
-- The KDC SRV records and the SQL FQDN must resolve inside WSL: on VPN use networkingMode=mirrored
-- and dnsTunneling=true (WSL 2.0+) in .wslconfig, or list `kdc = dc1.corp...` in krb5.conf. The
-- WSL2 clock drifts after host sleep ("Clock skew too great", max 5 min): sudo hwclock -s, or
-- `wsl --shutdown`. A keytab (ktutil, chmod 600, never in this repo) allows non-interactive
-- renewals but breaks on every password change.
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
  -- Windows / Kerberos: NO user in the URL -> dadbod passes -E; runs (ODBC sqlcmd via the shim):
  --   sqlcmd -S sqlprod01.corp.example.com,1433 -C -E -d AppDb -i <file>
  {
    name = "corp-krb",
    url = "sqlserver://sqlprod01.corp.example.com:1433?database=AppDb&trustServerCertificate=true",
    krb5_principal = "jdoe@CORP.EXAMPLE.COM", -- optional, used by :SqlKinit
  },
  -- Entra ID, token from `az login` (go-sqlcmd):
  --   sqlcmd -S myserver.database.windows.net --authentication-method ActiveDirectoryDefault -d AppDb -i <file>
  {
    name = "azure-default",
    url = "sqlserver://myserver.database.windows.net?database=AppDb&authentication=ActiveDirectoryDefault",
  },
  -- Entra ID, browser login (the @ in the user name is encoded as %40):
  --   sqlcmd -S myserver.database.windows.net --authentication-method ActiveDirectoryInteractive -U jdoe@corp.example.com -d AppDb -i <file>
  {
    name = "azure-interactive",
    url = "sqlserver://jdoe%40corp.example.com@myserver.database.windows.net"
      .. "?database=AppDb&authentication=ActiveDirectoryInteractive",
  },
  -- Entra ID service principal: user = application (client) id; the secret comes from the
  -- environment (URL-encoded here) and reaches sqlcmd as SQLCMDPASSWORD.
  {
    name = "azure-sp",
    url = function()
      local secret = (vim.env.AZ_SP_SECRET or ""):gsub("[^%w%-._~]", function(ch)
        return ("%%%02X"):format(ch:byte())
      end)
      return "sqlserver://00000000-0000-0000-0000-000000000000:" .. secret
        .. "@myserver.database.windows.net?database=AppDb&authentication=ActiveDirectoryServicePrincipal"
    end,
  },
}
