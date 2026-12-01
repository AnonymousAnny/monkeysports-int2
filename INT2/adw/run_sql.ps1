<#
  Run a SQL script against the MHI ADW with SQLcl and the saved connection "mhi_adw".

    & E:\MonkeySports\INT2\adw\run_sql.ps1 E:\MonkeySports\INT2\adw\send\PREP_TO_NVAR_ITEM_RECEIPT_PKG_TEST.sql

  - The script file must NOT contain its own "connect"; this wrapper connects first and exits after.
  - Uses standalone SQLcl at C:\oracle\sqlcl (the copy bundled in SQL Developer can't hold saved passwords).
  - The connection "mhi_adw" (ADMIN, wallet_nsaw.zip, oax9588330945_medium) was saved by the user; the
    password lives in the user's SQLcl store (%APPDATA%\DBTools) and is never needed here.
  - SQLcl needs a piped stdin when run from a non-interactive shell, otherwise it fails with
    "java.io.IOException: Incorrect function"; this wrapper pipes "exit".
#>
param([Parameter(Mandatory = $true)][string]$File)
$ErrorActionPreference = 'Stop'
$sqlcl = 'C:\oracle\sqlcl\bin\sql.exe'
$target = (Resolve-Path -LiteralPath $File).Path
if ($target -match '\s') { throw "SQLcl @-paths with spaces are not supported by this wrapper: $target" }
$wrapper = Join-Path $env:TEMP ('run_sql_' + [guid]::NewGuid().ToString('N') + '.sql')
Set-Content -Path $wrapper -Encoding ascii -Value @('connect -name mhi_adw', "@$target", 'exit')
try { 'exit' | & $sqlcl -S /nolog "@$wrapper" 2>&1 }
finally { Remove-Item -LiteralPath $wrapper -ErrorAction SilentlyContinue }
