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

# Win32 API helper for locking and dismounting volumes before raw disk writes
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public class DiskHelper {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern SafeFileHandle CreateFile(
        string lpFileName,
        uint dwDesiredAccess,
        uint dwShareMode,
        IntPtr lpSecurityAttributes,
        uint dwCreationDisposition,
        uint dwFlagsAndAttributes,
        IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool DeviceIoControl(
        SafeFileHandle hDevice,
        uint dwIoControlCode,
        IntPtr lpInBuffer,
        uint nInBufferSize,
        IntPtr lpOutBuffer,
        uint nOutBufferSize,
        out uint lpBytesReturned,
        IntPtr lpOverlapped);

    public const uint GENERIC_READ = 0x80000000;
    public const uint GENERIC_WRITE = 0x40000000;
    public const uint FILE_SHARE_READ = 0x00000001;
    public const uint FILE_SHARE_WRITE = 0x00000002;
    public const uint OPEN_EXISTING = 3;
    public const uint FSCTL_LOCK_VOLUME = 0x00090018;
    public const uint FSCTL_DISMOUNT_VOLUME = 0x00090020;

    public static SafeFileHandle LockAndDismount(string volumePath) {
        SafeFileHandle handle = CreateFile(
            volumePath,
            GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            IntPtr.Zero,
            OPEN_EXISTING,
            0,
            IntPtr.Zero);

        if (handle.IsInvalid) {
            throw new Exception("Failed to open " + volumePath + " (Win32 Error " + Marshal.GetLastWin32Error() + ")");
        }

        uint bytesReturned;
        if (!DeviceIoControl(handle, FSCTL_LOCK_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out bytesReturned, IntPtr.Zero)) {
            handle.Close();
            throw new Exception("Could not lock " + volumePath + ". Close File Explorer or any program using that drive and try again.");
        }

        DeviceIoControl(handle, FSCTL_DISMOUNT_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out bytesReturned, IntPtr.Zero);
        return handle;
    }
}
"@

$lockedHandles = New-Object System.Collections.Generic.List[Microsoft.Win32.SafeHandles.SafeFileHandle]

try {
    # 2. Validate dropped file
    if (-not $InputFile -or -not (Test-Path -LiteralPath $InputFile -PathType Leaf)) {
        $InputFile = (Read-Host "Drag and drop your file here (or paste full path)").Trim('"')
    }
    if (-not (Test-Path -LiteralPath $InputFile -PathType Leaf)) {
        throw "File not found: $InputFile"
    }

    $fileInfo = Get-Item -LiteralPath $InputFile
    $rawSize = $fileInfo.Length
    if ($rawSize -eq 0) { throw "Input file is empty." }

    # Pad length to 512-byte sector boundary
    $rem = $rawSize % 512
    $paddedSize = if ($rem -eq 0) { $rawSize } else { $rawSize + (512 - $rem) }

    Write-Host "File to write: $InputFile" -ForegroundColor Cyan
    Write-Host "File size:     $rawSize bytes (padded to $paddedSize bytes)`n"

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
        Write-Host "  [$i] Disk $($d.Number): $($d.FriendlyName) ($sizeGB GB / $($d.Size) bytes) - Drive(s): $letters"
    }

    # 4. User chooses the drive
    $choice = Read-Host "`nSelect drive number [0-$($usbDisks.Count - 1)]"
    if ($choice -notmatch '^\d+$' -or [int]$choice -ge $usbDisks.Count) {
        throw "Invalid selection."
    }
    $selectedDisk = $usbDisks[[int]$choice]
    $targetPath = "\\.\PHYSICALDRIVE$($selectedDisk.Number)"

    # 5. Automatically calculate exact offset at the end of the drive
    if ($paddedSize -gt $selectedDisk.Size) {
        throw "File ($paddedSize bytes) is larger than the entire drive ($($selectedDisk.Size) bytes)."
    }
    $offset = [int64]([math]::Floor(($selectedDisk.Size - $paddedSize) / 512) * 512)

    # 6. Warn if partition currently extends into the target area
    $partitions = @(Get-Partition -DiskNumber $selectedDisk.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter)
    $lastPart = $partitions | Sort-Object Offset -Descending | Select-Object -First 1
    if ($lastPart -and ($lastPart.Offset + $lastPart.Size) -gt $offset) {
        Write-Host "`nWARNING: Partition $($lastPart.DriveLetter): extends into the last $paddedSize bytes of this drive!" -ForegroundColor Red
        Write-Host "Writing here will overwrite the tail end of that partition unless you shrink it first." -ForegroundColor Red
    }

    # 7. Final confirmation
    Write-Host "`nREADY TO WRITE AT END OF DRIVE:" -ForegroundColor Yellow
    Write-Host "  Source:     $InputFile"
    Write-Host "  Target:     $targetPath (Whole Physical Drive)"
    Write-Host "  Drive Size: $($selectedDisk.Size) bytes"
    Write-Host "  Offset:     $offset bytes (0x$($offset.ToString('X')))"
    Write-Host "  End Byte:   $($offset + $paddedSize) bytes"
    $confirm = Read-Host "`nType YES to proceed"
    if ($confirm -cne "YES") {
        Write-Host "Operation cancelled." -ForegroundColor Yellow
        exit
    }

    # 8. Lock & dismount all mounted volumes on the drive so Windows allows raw writes
    foreach ($p in $partitions) {
        $volPath = "\\.\$($p.DriveLetter):"
        Write-Host "Locking and dismounting $volPath..." -ForegroundColor DarkGray
        $h = [DiskHelper]::LockAndDismount($volPath)
        $lockedHandles.Add($h)
    }

    # 9. Stream file in 4 MB chunks
    $inStream = [System.IO.File]::OpenRead($InputFile)
    $outStream = [System.IO.File]::Open($targetPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::ReadWrite)
    try {
        $outStream.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
        $buffer = New-Object byte[] (4MB)
        $totalWritten = 0

        while (($bytesRead = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $remChunk = $bytesRead % 512
            if ($remChunk -ne 0) {
                $pad = 512 - $remChunk
                [Array]::Clear($buffer, $bytesRead, $pad)
                $bytesRead += $pad
            }
            $outStream.Write($buffer, 0, $bytesRead)
            $totalWritten += $bytesRead
            Write-Progress -Activity "Writing to end of drive..." -Status "$totalWritten / $paddedSize bytes" -PercentComplete (($totalWritten / $paddedSize) * 100)
        }
        $outStream.Flush()
        Write-Host "`nSuccess! Wrote $totalWritten bytes ending at byte $($offset + $totalWritten)." -ForegroundColor Green
    }
    finally {
        $inStream.Close()
        $outStream.Close()
    }
}
catch {
    Write-Host "`nERROR: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    # Release volume locks so Windows can remount the drive cleanly
    foreach ($h in $lockedHandles) {
        if ($h -and -not $h.IsClosed) { $h.Close() }
    }
}

Write-Host ""
Read-Host "Press Enter to exit"
