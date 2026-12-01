# Runs the read-only L2 checks and saves each output under tests\results\<Label>_<yyyyMMdd-HHmmss>_<script>.txt
# Usage:  & E:\MonkeySports\INT2\adw\tests\run_l2_checks.ps1 -Label T1
#         & E:\MonkeySports\INT2\adw\tests\run_l2_checks.ps1 -Label T2 -WithUuid
# All scripts are SELECT-only (checked 1 Dec 2026). Never add a DML script here.
param(
    [Parameter(Mandatory = $true)][string]$Label,
    [switch]$WithUuid
)
$ErrorActionPreference = 'Stop'
$tests   = 'E:\MonkeySports\INT2\adw\tests'
$runner  = 'E:\MonkeySports\INT2\adw\run_sql.ps1'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$scripts = @(
    "$tests\L2_P0_BASELINE.sql",
    "$tests\L2_POSTRUN_EVIDENCE.sql",
    "$tests\L2_POSTRUN_BLAST_RADIUS.sql"
)
if ($WithUuid) { $scripts += 'E:\MonkeySports\INT2\adw\prep\CALL_REFERENCE_UUID_TEST.sql' }
foreach ($s in $scripts) {
    $name = [IO.Path]::GetFileNameWithoutExtension($s)
    $out  = Join-Path "$tests\results" ("{0}_{1}_{2}.txt" -f $Label, $stamp, $name)
    & $runner $s 2>&1 | Out-String -Width 320 | Set-Content -Path $out -Encoding utf8
    Write-Output "saved $out"
}
