@echo off
pushd "%~dp0"
set "SELF=%~f0"
set "TARGET=%CD%"
set "PATTERN=%~1"
set "REALRUN=%~2"
echo Working in: %TARGET%
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ((Get-Content -LiteralPath $env:SELF -Raw) -split ('#PS'+'START'))[1]"
echo.
pause
exit /b

#PSSTART
$dir = $env:TARGET
if ($dir -like "$env:windir*") { Write-Host "Refusing to run inside the Windows folder."; exit }
Set-Location -LiteralPath $dir

# Argument 1: pattern (default if empty)
$pattern = $env:PATTERN
if ([string]::IsNullOrWhiteSpace($pattern)) { $pattern = '^(.*?\s[-\u2010-\u2015]\s*\d+)' }

# Argument 2: real run (default is FALSE)
$realRun = $env:REALRUN -in 'true', '1', 'yes', 'y'

try { $null = New-Object System.Text.RegularExpressions.Regex($pattern) }
catch { Write-Host "Invalid pattern: $pattern"; Write-Host $_.Exception.Message; exit }

Write-Host "Pattern: $pattern"
if ($realRun) { Write-Host "Mode: REAL RENAME" } else { Write-Host "Mode: DRY RUN (nothing will be renamed)" }
Write-Host ""

$files = Get-ChildItem -File
Write-Host "Files found: $($files.Count)"

foreach ($f in $files) {
    if ($f.Extension -in '.bat', '.ps1') { continue }

    if ($f.BaseName -match $pattern) {
        if ($Matches.Count -gt 1) { $keep = $Matches[1] } else { $keep = $Matches[0] }
        $new = $keep + $f.Extension
        if ($new -ceq $f.Name) { Write-Host "ALREADY OK: $($f.Name)"; continue }
        if (-not $realRun) {
            Write-Host "DRYRUN GRAB: $($f.Name)"
            Write-Host "DRYRUN NEXT: $new"
            continue
        }
        try {
            Rename-Item -LiteralPath $f.FullName -NewName $new -ErrorAction Stop
            Write-Host "RENAME GRAB: $($f.Name)"
            Write-Host "RENAME NEXT: $new"
        } catch {
            Write-Host "FAILED: $($f.Name)"
            Write-Host "REASON: $($_.Exception.Message)"
        }
    } else {
        Write-Host "NO MATCH:    $($f.Name)"
    }
}