$ErrorActionPreference = "Stop"
$secret = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../tmp/mcp.dpapi') | ConvertTo-SecureString
$env:WMS_MCP_TOKEN = [Net.NetworkCredential]::new('', $secret).Password
try { ruby (Join-Path $PSScriptRoot 'wms_mcp') } finally { Remove-Item Env:WMS_MCP_TOKEN }
