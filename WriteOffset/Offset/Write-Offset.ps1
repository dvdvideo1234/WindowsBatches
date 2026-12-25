param(
    [Parameter(Position = 0)]
    [string]$InputFile
)

# 1. Auto-elevate to Administrator while preserving the dropped file path
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    if ($InputFile) { $argList += " `"$InputFile`"" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

try {
    # 2. Validate dropped file (or prompt if double-clicked without dropping a file)
    if (-not $InputFile -or -not (Test-Path -LiteralPath $InputFile -PathType Leaf)) {
        $InputFile = (Read-Host "Drag and drop your file here (or paste full path)").Trim('"')
    }
    if (-not (Test-Path -LiteralPath $InputFile -PathType Leaf)) {
        throw "File not found: $InputFile"
    }

    Write-Host "File to write: $InputFile" -ForegroundColor Cyan
    Write-Host "File size:     $((Get-Item -LiteralPath $InputFile).Length) bytes`n"

    # 3. List connected USB flash drives
    $usbDisks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.Size -gt 0 })
    if ($usbDisks.Count -eq 0) {
        throw "No USB flash drives detected. Plug in a drive and try again."
    }

    Write-Host "Available USB Drives:" -ForegroundColor Yellow
    for ($i = 0; $i -lt $usbDisks.Count; $i++) {
        $d = $usbDisks[$i]
        $letters = (Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter).DriveLetter -join ", "
        if (-not $letters) { $letters = "No drive letter" }
        $sizeGB = [math]::Round($d.Size / 1GB, 2)
        Write-Host "  [$i] Disk $($d.Number): $($d.FriendlyName) ($sizeGB GB) - Drive(s): $letters"
    }

    # 4. User chooses the drive
    $choice = Read-Host "`nSelect drive number [0-$($usbDisks.Count - 1)]"
    if ($choice -notmatch '^\d+$' -or [int]$choice -ge $usbDisks.Count) {
        throw "Invalid selection."
    }
    $selectedDisk = $usbDisks[[int]$choice]

    # 5. Ask whether offset is from the whole drive or a FAT32 partition
    $partitions = @(Get-Partition -DiskNumber $selectedDisk.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter)
    $targetPath = "\\.\PHYSICALDRIVE$($selectedDisk.Number)"

    if ($partitions.Count -gt 0) {
        Write-Host "`nTarget Scope:" -ForegroundColor Yellow
        Write-Host "  [0] Whole physical drive ($targetPath)"
        for ($p = 0; $p -lt $partitions.Count; $p++) {
            $part = $partitions[$p]
            $vol = Get-Volume -Partition $part -ErrorAction SilentlyContinue
            Write-Host "  [$($p + 1)] Partition $($part.DriveLetter): ($($vol.FileSystem) - $($vol.FileSystemLabel))"
        }
        $scopeChoice = Read-Host "Choose target scope [0-$($partitions.Count)] (default 0)"
        if ($scopeChoice -match '^\d+$' -and [int]$scopeChoice -ge 1 -and [int]$scopeChoice -le $partitions.Count) {
            $chosenLetter = $partitions[[int]$scopeChoice - 1].DriveLetter
            $targetPath = "\\.\$($chosenLetter):"
        }
    }

    # 6. Ask for byte offset (supports decimal like 1048576 or hex like 0x100000)
    $offsetInput = Read-Host "`nEnter byte offset (e.g., 1048576 or 0x100000; must be a multiple of 512)"
    $offset = [int64]$offsetInput
    if ($offset -lt 0 -or ($offset % 512) -ne 0) {
        throw "Offset must be 0 or a positive multiple of 512 bytes."
    }

    # 7. Final confirmation
    Write-Host "`nREADY TO WRITE:" -ForegroundColor Red
    Write-Host "  Source: $InputFile"
    Write-Host "  Target: $targetPath"
    Write-Host "  Offset: $offset bytes (0x$($offset.ToString('X')))"
    $confirm = Read-Host "Type YES to proceed"
    if ($confirm -cne "YES") {
        Write-Host "Operation cancelled." -ForegroundColor Yellow
        exit
    }

    # 8. Pad to 512-byte sector boundary and write raw bytes
    $data = [System.IO.File]::ReadAllBytes($InputFile)
    $rem = $data.Length % 512
    if ($rem -ne 0) {
        $padBytes = 512 - $rem
        [Array]::Resize([ref]$data, $data.Length + $padBytes)
        Write-Host "Note: Padded $padBytes zero-bytes to match 512-byte sector alignment." -ForegroundColor DarkGray
    }

    $fs = [System.IO.File]::Open($targetPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::ReadWrite)
    try {
        $fs.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
        $fs.Write($data, 0, $data.Length)
        $fs.Flush()
        Write-Host "`nSuccess! Wrote $($data.Length) bytes to $targetPath at offset $offset." -ForegroundColor Green
    }
    finally {
        $fs.Close()
    }
}
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host ""
Read-Host "Press Enter to exit"
