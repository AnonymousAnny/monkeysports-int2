<#
  INT2 Narvar API POC - same calls as the Postman collection "MonkeySports INT2 - Narvar API POC",
  without Postman Vault. Store: hockey-monkey-us-staging (OIC lookup row hockey-monkey-us-staging.NVAR).

  The ACCESS_TOKEN is typed by you at a masked prompt (-Save) and kept encrypted for your Windows
  account (DPAPI) in %LOCALAPPDATA%\int2-narvar. It is never printed. Remove it with -Forget.

    & .\narvar_poc.ps1 -Save                       # paste the read token once (masked prompt)
    & .\narvar_poc.ps1 -SavePost                   # RMA Post Credentials, used only for -Call POST
    & .\narvar_poc.ps1 -Call S1                    # GET  /api/returns                     (read-only)
    & .\narvar_poc.ps1 -Call T0 -Rma <rma_number>  # GET  /api/v1/returns/<rma>/timeline_items (read-only)
    & .\narvar_poc.ps1 -Call POST -BodyFile x.json # POST /merchant/returns/approval        (CHANGES NARVAR DATA)
    & .\narvar_poc.ps1 -Forget                     # delete the stored token

  Every response is saved under %LOCALAPPDATA%\int2-narvar\responses. S1/T0 summaries print no
  customer names, e-mails or addresses.
#>
param(
    [switch]$Save,
    [switch]$SavePost,
    [switch]$UsePostCred,
    [switch]$UseReadCred,
    [switch]$PlainJson,
    [string]$ShopDomainOverride,
    [switch]$Forget,
    [ValidateSet('S1', 'R', 'T0', 'POST', 'FIND')][string]$Call,
    [string]$Order,
    [int]$MaxPages = 30,
    [string]$Rma,
    [string]$BodyFile,
    [string]$UpdatedSince = '2026-11-01T00:00:00Z',
    [int]$PerPage = 10,
    [int]$Page = 1
)
$ErrorActionPreference = 'Stop'
$BaseUrl    = 'https://szero.narvar.com'
$ShopDomain = 'hockey-monkey-us-staging.myshopify.com'
$Dir        = Join-Path $env:LOCALAPPDATA 'int2-narvar'
$TokenFile  = Join-Path $Dir 'access_token.dpapi'     # read calls (INT1 API key, OIC ACCESS_TOKEN)
$PostFile   = Join-Path $Dir 'rma_post_token.dpapi'   # approval calls (Narvar "RMA Post Credentials")
$RespDir    = Join-Path $Dir 'responses'

function ConvertTo-PlainText([Security.SecureString]$Secure) {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

if ($Save) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    $secure = Read-Host -AsSecureString 'Paste the ACCESS_TOKEN from the OIC lookup (it starts with Basic) and press Enter'
    $plain = (ConvertTo-PlainText $secure).Trim()
    if ($plain -notmatch '^Basic\s+\S+$') {
        Write-Host "That does not look like 'Basic <token>' (length $($plain.Length)). Nothing saved."
        exit 1
    }
    ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -Path $TokenFile -Encoding ascii
    $plain = $null
    Write-Host "Saved, encrypted for your Windows account ($TokenFile). Tell Claude it is done; you can close this tab."
    exit 0
}
if ($SavePost) {
    New-Item -ItemType Directory -Force $Dir | Out-Null
    Write-Host 'RMA Post Credentials (Narvar admin > Settings > Advanced > RMA Post Credentials) for hockey-monkey-us-staging.'
    $first = (ConvertTo-PlainText (Read-Host -AsSecureString 'Paste the ready "Basic ..." value, or just press Enter to type username and password instead')).Trim()
    if ($first) {
        $plain = $first
    }
    else {
        $user = Read-Host 'Username'
        $pass = ConvertTo-PlainText (Read-Host -AsSecureString 'Password')
        $plain = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($user.Trim()):$pass"))
        $pass = $null
    }
    if ($plain -notmatch '^Basic\s+\S+$') {
        Write-Host "That does not look like 'Basic <token>' (length $($plain.Length)). Nothing saved."
        exit 1
    }
    if (Test-Path $TokenFile) {
        $read = ConvertTo-PlainText (Get-Content $TokenFile | ConvertTo-SecureString)
        $same = ($read.Trim() -ceq $plain)
        $read = $null
        if ($same) { Write-Host 'Note: this is the SAME credential as the read token already saved (OIC ACCESS_TOKEN). The approval call will most likely return 401 again.' }
        else       { Write-Host 'This credential is DIFFERENT from the read token (OIC ACCESS_TOKEN).' }
    }
    ConvertTo-SecureString $plain -AsPlainText -Force | ConvertFrom-SecureString | Set-Content -Path $PostFile -Encoding ascii
    $plain = $null
    Write-Host "Saved for approval calls, encrypted for your Windows account ($PostFile). Tell Claude it is done; you can close this tab."
    exit 0
}
if ($Forget) {
    Remove-Item $TokenFile, $PostFile -ErrorAction SilentlyContinue
    Write-Host 'Stored credentials removed.'
    exit 0
}
if (-not $Call) { Write-Host 'Use -Save, -Forget, or -Call S1 | T0 | POST'; exit 1 }
if (-not (Test-Path $TokenFile)) { Write-Host 'No stored token yet: run this script with -Save first.'; exit 1 }

if ($Call -eq 'FIND') {
    # Read-only: page through GET /api/returns (cursor = next_timestamp) looking for an order number.
    if (-not $Order) { throw '-Order is required for FIND, e.g. -Order "#1090"' }
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
    Add-Type -AssemblyName System.Net.Http
    $fc = [System.Net.Http.HttpClient]::new()
    $fc.Timeout = [TimeSpan]::FromSeconds(60)
    $cursor = $UpdatedSince
    $seen = 0
    for ($p = 1; $p -le $MaxPages; $p++) {
        $u = "$BaseUrl/api/returns?updated_since=$([uri]::EscapeDataString($cursor))&per_page=50"
        $rq = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $u)
        $a = ConvertTo-PlainText (Get-Content $TokenFile | ConvertTo-SecureString)
        [void]$rq.Headers.TryAddWithoutValidation('Authorization', $a); $a = $null
        [void]$rq.Headers.TryAddWithoutValidation('X-Narvar-Shop-Domain', $ShopDomain)
        $rs = $fc.SendAsync($rq).GetAwaiter().GetResult()
        $txt = $rs.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if ([int]$rs.StatusCode -ne 200) { "page $p : HTTP $([int]$rs.StatusCode) $txt"; break }
        $j = $txt | ConvertFrom-Json
        $rows = @($j.data)
        $seen += $rows.Count
        foreach ($r in $rows | Where-Object { $_.order_number -eq $Order }) {
            "FOUND order $($r.order_number): rma_number=$($r.rma_number) return_status=$($r.return_status) return_method=$($r.return_method) refund_issued=$($r.refund_issued)"
            foreach ($it in @($r.items)) { "  item sku=$($it.sku) item_id=$($it.item_id) quantity=$($it.quantity) return_item_id=$($it.return_item_id) current_processing_state=$(@($it.current_processing_state) -join ',')" }
        }
        "page $p : $($rows.Count) returns (orders $((@($rows.order_number) | Select-Object -First 1)) .. $((@($rows.order_number) | Select-Object -Last 1))), next_timestamp=$($j.next_timestamp)"
        if (-not $j.next_timestamp -or $rows.Count -eq 0 -or "$($j.next_timestamp)" -eq "$cursor") { break }
        $cursor = "$($j.next_timestamp)"
    }
    "scanned $seen returns"
    exit 0
}

switch ($Call) {
    'S1'   { $method = 'GET';  $url = "$BaseUrl/api/returns?updated_since=$([uri]::EscapeDataString($UpdatedSince))&per_page=$PerPage&page=$Page" }
    'R'    { if (-not $Rma) { throw '-Rma is required for R' }
             $method = 'GET';  $url = "$BaseUrl/api/returns?rma_number=$([uri]::EscapeDataString($Rma))" }
    'T0'   { if (-not $Rma) { throw '-Rma is required for T0' }
             $method = 'GET';  $url = "$BaseUrl/api/v1/returns/$([uri]::EscapeDataString($Rma))/timeline_items" }
    'POST' { if (-not $BodyFile) { throw '-BodyFile is required for POST' }
             $method = 'POST'; $url = "$BaseUrl/merchant/returns/approval" }
}

try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
Add-Type -AssemblyName System.Net.Http
$client = [System.Net.Http.HttpClient]::new()
$client.Timeout = [TimeSpan]::FromSeconds(60)
$req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($method), $url)
$credFile = if ($UseReadCred) { $TokenFile }
            elseif (($method -eq 'POST' -or $UsePostCred) -and (Test-Path $PostFile)) { $PostFile }
            else { $TokenFile }
"Credential used: $(if ($credFile -eq $PostFile) { 'RMA Post Credentials' } else { 'read API key (OIC ACCESS_TOKEN)' })"
$auth = ConvertTo-PlainText (Get-Content $credFile | ConvertTo-SecureString)
[void]$req.Headers.TryAddWithoutValidation('Authorization', $auth)
$auth = $null
$shopHeader = if ($ShopDomainOverride) { $ShopDomainOverride } else { $ShopDomain }
"X-Narvar-Shop-Domain: $shopHeader"
[void]$req.Headers.TryAddWithoutValidation('X-Narvar-Shop-Domain', $shopHeader)
if (-not $PlainJson) { [void]$req.Headers.TryAddWithoutValidation('Accept', 'application/json') }
$sent = $null
if ($method -eq 'POST') {
    $sent = Get-Content $BodyFile -Raw
    $req.Content = [System.Net.Http.StringContent]::new($sent, [Text.Encoding]::UTF8, 'application/json')
    if ($PlainJson) {
        # exactly "Content-Type: application/json" (no charset), and no Accept header
        $req.Content.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::new('application/json')
    }
}

$sw = [Diagnostics.Stopwatch]::StartNew()
$resp = $client.SendAsync($req).GetAwaiter().GetResult()
$body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
$sw.Stop()

New-Item -ItemType Directory -Force $RespDir | Out-Null
$tag = if ($Rma) { "$Call-$Rma" } elseif ($BodyFile) { "$Call-$([IO.Path]::GetFileNameWithoutExtension($BodyFile))" } else { $Call }
$rawFile = Join-Path $RespDir ("{0}-{1}.json" -f $tag, (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
Set-Content -Path $rawFile -Value $body -Encoding utf8

"$method $url"
if ($sent) { "Request body: $($sent.Trim())" }
"HTTP $([int]$resp.StatusCode) $($resp.ReasonPhrase)   $($sw.ElapsedMilliseconds) ms   $($body.Length) chars   saved: $rawFile"
$headers = @{}
foreach ($h in $resp.Headers)         { $headers[$h.Key] = ($h.Value -join ', ') }
foreach ($h in $resp.Content.Headers) { $headers[$h.Key] = ($h.Value -join ', ') }
$showAll = ($method -eq 'POST')
$headers.GetEnumerator() | Where-Object { $_.Key -notmatch '^set-cookie$' -and ($showAll -or $_.Key -match 'rate|limit|retry|request-id|content-type|location|idempot') } |
    Sort-Object Key | ForEach-Object { "  header $($_.Key): $($_.Value)" }

# one line per call: when, what, which call_reference_id, result
$callRef = $null
if ($sent) { try { $callRef = ($sent | ConvertFrom-Json).call_reference_id } catch { } }
$reqId = $headers['X-Request-ID']
Add-Content -Path (Join-Path $Dir 'calls.log') -Value ("{0}`t{1}`t{2}`t{3}`tcall_reference_id={4}`tHTTP {5}`tX-Request-ID={6}" -f `
    (Get-Date -Format 'yyyy-MM-ddTHH:mm:sszzz'), $Call, $method, $url, $callRef, [int]$resp.StatusCode, $reqId)

$json = $null
try { $json = $body | ConvertFrom-Json } catch { }
if (-not $json) { "Body (not JSON, first 1500 chars): $($body.Substring(0, [Math]::Min(1500, $body.Length)))"; exit 0 }

$safeKeys = 'rma_number|rma|^id$|status|state|created_at|updated_at|approved_at|received_at|order_number|order_id|return_method|refund|sku|item_id|quantity|qty|reason|disposition|type|event|name$|code|message|error|errors|call_reference_id|page|per_page|total|count|next'
$piiKeys  = 'email|phone|address|first_name|last_name|customer|street|city|zip|postal|province|country|ip'

function Test-Scalar($v) { ($null -eq $v) -or ($v -is [string]) -or ($v -is [ValueType]) }

function Show-Object($obj, [string]$indent, [int]$depth) {
    if ($depth -gt 3 -or $null -eq $obj) { return }
    foreach ($p in $obj.PSObject.Properties) {
        if ($p.Name -match $piiKeys) { continue }
        $v = $p.Value
        if ($v -is [System.Array]) {
            "$indent$($p.Name): [$($v.Count)]"
            $i = 0
            foreach ($e in $v) {
                if ($i -ge 10) { "$indent  ..."; break }
                if (Test-Scalar $e) { "$indent  - $e" }
                else { "$indent  -"; Show-Object $e "$indent    " ($depth + 1) }
                $i++
            }
        }
        elseif (-not (Test-Scalar $v)) {
            if ($p.Name -match $safeKeys -or $depth -lt 1) { "$indent$($p.Name):"; Show-Object $v "$indent  " ($depth + 1) }
        }
        elseif ($p.Name -match $safeKeys) { "$indent$($p.Name): $v" }
    }
}

if ($Call -eq 'POST' -or [int]$resp.StatusCode -ge 400) {
    "Body: $($body.Substring(0, [Math]::Min(3000, $body.Length)))"
}
else {
    $top = if ($json -is [System.Array]) { '(array)' } else { ($json.PSObject.Properties.Name -join ', ') }
    "Top-level keys: $top"
    "Summary (no customer details):"
    $root = if ($json -is [System.Array]) { [pscustomobject]@{ items = $json } } else { $json }
    Show-Object $root '  ' 0
}
