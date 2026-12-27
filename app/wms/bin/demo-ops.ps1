# Local-only demo. Protect the MCP token with the current Windows user's DPAPI key.
$ErrorActionPreference = "Stop"
if ($env:WMS_DEV_LOGIN -ne "1" -or $env:WMS_AUTH_MODE -ne "user" -or $env:WMS_PASSWORD_FILE -or $env:DATABASE_URL) {
    throw "Use only with a local SQLite demo"
}
$bytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
$token = [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
$sha = [Security.Cryptography.SHA256]::Create()
try { $digest = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($token))).Replace('-','').ToLowerInvariant() } finally { $sha.Dispose() }
$token | ConvertTo-SecureString -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -Encoding ASCII -LiteralPath (Join-Path $PSScriptRoot '../tmp/mcp.dpapi')
$env:WMS_LLM_PROPOSE = '1'
$env:WMS_LLM_TOKENS = @{ 'demo-manager' = $digest } | ConvertTo-Json -Compress
$env:WMS_ACCOUNT_ADMINS = '[["urn:wms:dev","demo-admin"]]'
Remove-Variable token,bytes
