param(
    [Parameter(Position = 0)]
    [string]$InitialFile
)

# 1. Auto-elevate to Administrator (required for raw disk I/O)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
    if ($InitialFile) { $argList += " `"$InitialFile`"" }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    # 2. Win32 API helper for locking and dismounting volumes
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public class DiskHelper {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern SafeFileHandle CreateFile(
        string lpFileName, uint dwDesiredAccess, uint dwShareMode,
        IntPtr lpSecurityAttributes, uint dwCreationDisposition,
        uint dwFlagsAndAttributes, IntPtr hTemplateFile);

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool DeviceIoControl(
        SafeFileHandle hDevice, uint dwIoControlCode,
        IntPtr lpInBuffer, uint nInBufferSize,
        IntPtr lpOutBuffer, uint nOutBufferSize,
        out uint lpBytesReturned, IntPtr lpOverlapped);

    public const uint GENERIC_READ = 0x80000000;
    public const uint GENERIC_WRITE = 0x40000000;
    public const uint FILE_SHARE_READ = 0x00000001;
    public const uint FILE_SHARE_WRITE = 0x00000002;
    public const uint OPEN_EXISTING = 3;
    public const uint FSCTL_LOCK_VOLUME = 0x00090018;
    public const uint FSCTL_DISMOUNT_VOLUME = 0x00090020;

    public static SafeFileHandle LockAndDismount(string volumePath) {
        SafeFileHandle handle = CreateFile(
            volumePath, GENERIC_READ | GENERIC_WRITE,
            FILE_SHARE_READ | FILE_SHARE_WRITE, IntPtr.Zero,
            OPEN_EXISTING, 0, IntPtr.Zero);

        if (handle.IsInvalid) {
            throw new Exception("Failed to open " + volumePath + " (Win32 Error " + Marshal.GetLastWin32Error() + ")");
        }

        uint bytesReturned;
        if (!DeviceIoControl(handle, FSCTL_LOCK_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out bytesReturned, IntPtr.Zero)) {
            handle.Close();
            throw new Exception("Could not lock " + volumePath + ". Close File Explorer or any program using that drive.");
        }

        DeviceIoControl(handle, FSCTL_DISMOUNT_VOLUME, IntPtr.Zero, 0, IntPtr.Zero, 0, out bytesReturned, IntPtr.Zero);
        return handle;
    }
}
"@

    # Colors & Fonts
    $bgDark   = [System.Drawing.Color]::FromArgb(30, 30, 30)
    $bgCard   = [System.Drawing.Color]::FromArgb(42, 42, 46)
    $fgLight  = [System.Drawing.Color]::FromArgb(240, 240, 240)
    $fgMuted  = [System.Drawing.Color]::FromArgb(170, 170, 175)
    $accent   = [System.Drawing.Color]::FromArgb(59, 130, 246)
    $fontBold = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
    $fontNorm = New-Object System.Drawing.Font("Segoe UI", 9)
    $fontMono = New-Object System.Drawing.Font("Consolas", 9)

    # 3. Main Form
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "USB End-of-Drive Raw Writer & Verifier"
    $form.Size = New-Object System.Drawing.Size(740, 620)
    $form.StartPosition = "CenterScreen"
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false
    $form.BackColor = $bgDark
    $form.ForeColor = $fgLight
    $form.AllowDrop = $true

    # Step 1: Drop Zone Panel
    $pnlDrop = New-Object System.Windows.Forms.Panel
    $pnlDrop.Location = New-Object System.Drawing.Point(16, 16)
    $pnlDrop.Size = New-Object System.Drawing.Size(692, 82)
    $pnlDrop.BackColor = $bgCard
    $pnlDrop.AllowDrop = $true
    $form.Controls.Add($pnlDrop)

    $lblStep1 = New-Object System.Windows.Forms.Label
    $lblStep1.Text = "1. Drop your binary/code file anywhere on this window (or click Browse)"
    $lblStep1.Location = New-Object System.Drawing.Point(12, 10)
    $lblStep1.Size = New-Object System.Drawing.Size(550, 20)
    $lblStep1.Font = $fontBold
    $lblStep1.ForeColor = [System.Drawing.Color]::FromArgb(147, 197, 253)
    $pnlDrop.Controls.Add($lblStep1)

    $lblFilePath = New-Object System.Windows.Forms.Label
    $lblFilePath.Text = "No file selected"
    $lblFilePath.Location = New-Object System.Drawing.Point(12, 34)
    $lblFilePath.Size = New-Object System.Drawing.Size(555, 18)
    $lblFilePath.Font = $fontNorm
    $lblFilePath.AutoEllipsis = $true
    $pnlDrop.Controls.Add($lblFilePath)

    $lblFileSize = New-Object System.Windows.Forms.Label
    $lblFileSize.Text = "Size: 0 bytes"
    $lblFileSize.Location = New-Object System.Drawing.Point(12, 54)
    $lblFileSize.Size = New-Object System.Drawing.Size(555, 18)
    $lblFileSize.Font = $fontNorm
    $lblFileSize.ForeColor = $fgMuted
    $pnlDrop.Controls.Add($lblFileSize)

    $btnBrowse = New-Object System.Windows.Forms.Button
    $btnBrowse.Text = "Browse..."
    $btnBrowse.Location = New-Object System.Drawing.Point(580, 24)
    $btnBrowse.Size = New-Object System.Drawing.Size(96, 34)
    $btnBrowse.FlatStyle = "Flat"
    $btnBrowse.BackColor = $accent
    $btnBrowse.ForeColor = [System.Drawing.Color]::White
    $btnBrowse.Font = $fontBold
    $pnlDrop.Controls.Add($btnBrowse)

    # Step 2: Drive Selector
    $lblStep2 = New-Object System.Windows.Forms.Label
    $lblStep2.Text = "2. Select Target USB Flash Drive"
    $lblStep2.Location = New-Object System.Drawing.Point(16, 112)
    $lblStep2.Size = New-Object System.Drawing.Size(400, 20)
    $lblStep2.Font = $fontBold
    $lblStep2.ForeColor = [System.Drawing.Color]::FromArgb(147, 197, 253)
    $form.Controls.Add($lblStep2)

    $cmbDrives = New-Object System.Windows.Forms.ComboBox
    $cmbDrives.Location = New-Object System.Drawing.Point(16, 136)
    $cmbDrives.Size = New-Object System.Drawing.Size(596, 26)
    $cmbDrives.DropDownStyle = "DropDownList"
    $cmbDrives.Font = $fontNorm
    $form.Controls.Add($cmbDrives)

    $btnRefresh = New-Object System.Windows.Forms.Button
    $btnRefresh.Text = "Refresh"
    $btnRefresh.Location = New-Object System.Drawing.Point(620, 135)
    $btnRefresh.Size = New-Object System.Drawing.Size(88, 27)
    $btnRefresh.FlatStyle = "Flat"
    $btnRefresh.BackColor = $bgCard
    $btnRefresh.ForeColor = $fgLight
    $form.Controls.Add($btnRefresh)

    # Step 3: Visual Disk Map Card
    $pnlMapCard = New-Object System.Windows.Forms.Panel
    $pnlMapCard.Location = New-Object System.Drawing.Point(16, 176)
    $pnlMapCard.Size = New-Object System.Drawing.Size(692, 128)
    $pnlMapCard.BackColor = $bgCard
    $form.Controls.Add($pnlMapCard)

    $lblStep3 = New-Object System.Windows.Forms.Label
    $lblStep3.Text = "3. Visual Disk Map   [Green = Partition | Gray = Free | Orange = Write | Red = Overlap]"
    $lblStep3.Location = New-Object System.Drawing.Point(12, 10)
    $lblStep3.Size = New-Object System.Drawing.Size(668, 20)
    $lblStep3.Font = $fontBold
    $lblStep3.ForeColor = [System.Drawing.Color]::FromArgb(147, 197, 253)
    $pnlMapCard.Controls.Add($lblStep3)

    $pnlBar = New-Object System.Windows.Forms.Panel
    $pnlBar.Location = New-Object System.Drawing.Point(12, 36)
    $pnlBar.Size = New-Object System.Drawing.Size(668, 30)
    $pnlBar.BackColor = [System.Drawing.Color]::FromArgb(65, 65, 70)
    $pnlBar.BorderStyle = "FixedSingle"
    $pnlMapCard.Controls.Add($pnlBar)

    $lblOffsetInfo = New-Object System.Windows.Forms.Label
    $lblOffsetInfo.Text = "Select a file and USB drive to preview exact byte offsets."
    $lblOffsetInfo.Location = New-Object System.Drawing.Point(12, 74)
    $lblOffsetInfo.Size = New-Object System.Drawing.Size(668, 18)
    $lblOffsetInfo.Font = $fontNorm
    $pnlMapCard.Controls.Add($lblOffsetInfo)

    $lblWarning = New-Object System.Windows.Forms.Label
    $lblWarning.Text = ""
    $lblWarning.Location = New-Object System.Drawing.Point(12, 94)
    $lblWarning.Size = New-Object System.Drawing.Size(668, 28)
    $lblWarning.Font = $fontBold
    $lblWarning.ForeColor = [System.Drawing.Color]::FromArgb(248, 113, 113)
    $pnlMapCard.Controls.Add($lblWarning)

    # Step 4: Progress Bar
    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = "Ready"
    $lblStatus.Location = New-Object System.Drawing.Point(16, 316)
    $lblStatus.Size = New-Object System.Drawing.Size(580, 18)
    $lblStatus.Font = $fontNorm
    $form.Controls.Add($lblStatus)

    $lblPercent = New-Object System.Windows.Forms.Label
    $lblPercent.Text = "0%"
    $lblPercent.Location = New-Object System.Drawing.Point(608, 316)
    $lblPercent.Size = New-Object System.Drawing.Size(100, 18)
    $lblPercent.TextAlign = "MiddleRight"
    $lblPercent.Font = $fontNorm
    $form.Controls.Add($lblPercent)

    $progBar = New-Object System.Windows.Forms.ProgressBar
    $progBar.Location = New-Object System.Drawing.Point(16, 338)
    $progBar.Size = New-Object System.Drawing.Size(692, 20)
    $progBar.Minimum = 0
    $progBar.Maximum = 100
    $form.Controls.Add($progBar)

    # Log Box
    $txtLog = New-Object System.Windows.Forms.TextBox
    $txtLog.Location = New-Object System.Drawing.Point(16, 370)
    $txtLog.Size = New-Object System.Drawing.Size(692, 150)
    $txtLog.Multiline = $true
    $txtLog.ReadOnly = $true
    $txtLog.ScrollBars = "Vertical"
    $txtLog.BackColor = [System.Drawing.Color]::FromArgb(18, 18, 18)
    $txtLog.ForeColor = [System.Drawing.Color]::FromArgb(167, 243, 208)
    $txtLog.Font = $fontMono
    $form.Controls.Add($txtLog)

    # Action Buttons
    $btnVerify = New-Object System.Windows.Forms.Button
    $btnVerify.Text = "Verify Only (SHA-256)"
    $btnVerify.Location = New-Object System.Drawing.Point(354, 532)
    $btnVerify.Size = New-Object System.Drawing.Size(166, 36)
    $btnVerify.FlatStyle = "Flat"
    $btnVerify.BackColor = $bgCard
    $btnVerify.ForeColor = $fgLight
    $btnVerify.Font = $fontBold
    $btnVerify.Enabled = $false
    $form.Controls.Add($btnVerify)

    $btnWrite = New-Object System.Windows.Forms.Button
    $btnWrite.Text = "Write && Verify at End"
    $btnWrite.Location = New-Object System.Drawing.Point(528, 532)
    $btnWrite.Size = New-Object System.Drawing.Size(180, 36)
    $btnWrite.FlatStyle = "Flat"
    $btnWrite.BackColor = [System.Drawing.Color]::FromArgb(220, 38, 38)
    $btnWrite.ForeColor = [System.Drawing.Color]::White
    $btnWrite.Font = $fontBold
    $btnWrite.Enabled = $false
    $form.Controls.Add($btnWrite)

    # State
    $script:SelectedFile = $null
    $script:UsbDisks     = @()

    function Write-Log([string]$msg) {
        $txtLog.AppendText("[$(Get-Date -Format 'HH:mm:ss')] $msg`r`n")
        [System.Windows.Forms.Application]::DoEvents()
    }

    function Update-Preview {
        $pnlBar.Controls.Clear()
        $lblWarning.Text = ""
        $btnWrite.Enabled = $false
        $btnVerify.Enabled = $false

        $idx = $cmbDrives.SelectedIndex
        if ($idx -lt 0 -or $idx -ge $script:UsbDisks.Count) { return }

        $disk = $script:UsbDisks[$idx]
        $diskSize = [int64]$disk.Size
        $barW = 666.0

        # Draw existing partitions (Green)
        $parts = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue)
        foreach ($p in $parts) {
            $px = [int][math]::Round(($p.Offset / $diskSize) * $barW)
            $pw = [int][math]::Max(2, [math]::Round(($p.Size / $diskSize) * $barW))
            $seg = New-Object System.Windows.Forms.Panel
            $seg.Location = New-Object System.Drawing.Point($px, 0)
            $seg.Size = New-Object System.Drawing.Size($pw, 28)
            $seg.BackColor = [System.Drawing.Color]::SeaGreen
            $pnlBar.Controls.Add($seg)
        }

        if (-not $script:SelectedFile -or -not (Test-Path -LiteralPath $script:SelectedFile)) {
            $lblOffsetInfo.Text = "Disk $($disk.Number): Total $diskSize bytes. Drop or select a file to preview end offset."
            return
        }

        $rawSize = (Get-Item -LiteralPath $script:SelectedFile).Length
        if ($rawSize -eq 0) {
            $lblWarning.Text = "Error: Selected file is 0 bytes."
            return
        }

        $rem = $rawSize % 512
        $paddedSize = if ($rem -eq 0) { $rawSize } else { $rawSize + (512 - $rem) }

        if ($paddedSize -gt $diskSize) {
            $lblWarning.Text = "Error: File ($paddedSize bytes) exceeds total drive capacity ($diskSize bytes)."
            return
        }

        $offset = [int64]([math]::Floor(($diskSize - $paddedSize) / 512) * 512)
        $endByte = $offset + $paddedSize

        $overlaps = $false
        foreach ($p in $parts) {
            if (($p.Offset + $p.Size) -gt $offset) {
                $overlaps = $true
                $letter = if ($p.DriveLetter) { "$($p.DriveLetter):" } else { "Partition $($p.PartitionNumber)" }
                $lblWarning.Text = "WARNING: $letter extends into the last $paddedSize bytes! Writing here will overwrite the end of $letter unless shrunk first."
            }
        }

        # Draw target write block at the right end (Orange or Red)
        $tx = [int][math]::Round(($offset / $diskSize) * $barW)
        $tw = [int][math]::Max(4, [math]::Round(($paddedSize / $diskSize) * $barW))
        $tSeg = New-Object System.Windows.Forms.Panel
        $tSeg.Location = New-Object System.Drawing.Point($tx, 0)
        $tSeg.Size = New-Object System.Drawing.Size($tw, 28)
        $tSeg.BackColor = if ($overlaps) { [System.Drawing.Color]::Crimson } else { [System.Drawing.Color]::DarkOrange }
        $pnlBar.Controls.Add($tSeg)
        $tSeg.BringToFront()

        $lblOffsetInfo.Text = "Start Offset: $offset bytes (0x$($offset.ToString('X')))  |  End Byte: $endByte  |  Write Size: $paddedSize bytes"
        $btnWrite.Enabled = $true
        $btnVerify.Enabled = $true
    }

    function Set-InputFile([string]$path) {
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { return }
        $script:SelectedFile = $path
        $rawSize = (Get-Item -LiteralPath $path).Length
        $rem = $rawSize % 512
        $paddedSize = if ($rem -eq 0) { $rawSize } else { $rawSize + (512 - $rem) }

        $lblFilePath.Text = $path
        $lblFileSize.Text = "Exact size: $rawSize bytes  |  Sector-padded size: $paddedSize bytes"
        Write-Log "Loaded file: $path ($rawSize bytes)"
        Update-Preview
    }

    function Load-Drives {
        $cmbDrives.Items.Clear()
        $script:UsbDisks = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.Size -gt 0 })
        foreach ($d in $script:UsbDisks) {
            $letters = (Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter).DriveLetter -join ", "
            if (-not $letters) { $letters = "No letter" }
            $gb = [math]::Round($d.Size / 1GB, 2)
            $cmbDrives.Items.Add("Disk $($d.Number): $($d.FriendlyName) ($gb GB / $($d.Size) bytes) [$letters]") | Out-Null
        }
        if ($script:UsbDisks.Count -gt 0) {
            $cmbDrives.SelectedIndex = 0
        } else {
            Write-Log "No USB flash drives detected."
        }
        Update-Preview
    }

    function Run-Verify([int]$diskNum, [int64]$offset, [int64]$rawSize) {
        $lblStatus.Text = "Calculating SHA-256 of source file..."
        $progBar.Value = 0
        $lblPercent.Text = "0%"
        [System.Windows.Forms.Application]::DoEvents()

        $origHash = (Get-FileHash -LiteralPath $script:SelectedFile -Algorithm SHA256).Hash
        Write-Log "Source SHA-256: $origHash"

        $lblStatus.Text = "Reading back bytes from \\.\PHYSICALDRIVE$diskNum..."
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        $fs = [System.IO.File]::Open("\\.\PHYSICALDRIVE$diskNum", [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)

        try {
            $fs.Seek($offset, [System.IO.SeekOrigin]::Begin) | Out-Null
            $buffer = New-Object byte[] (4MB)
            $remaining = $rawSize
            $totalRead = 0

            while ($remaining -gt 0) {
                $toReadDisk = [int][math]::Min($buffer.Length, ([math]::Ceiling($remaining / 512) * 512))
                $bytesRead = $fs.Read($buffer, 0, $toReadDisk)
                if ($bytesRead -le 0) { break }

                $validBytes = [int][math]::Min($bytesRead, $remaining)
                $sha256.TransformBlock($buffer, 0, $validBytes, $null, 0) | Out-Null
                $remaining -= $validBytes
                $totalRead += $validBytes

                $pct = [int][math]::Min(100, [math]::Round(($totalRead / $rawSize) * 100))
                $progBar.Value = $pct
                $lblPercent.Text = "$pct%"
                [System.Windows.Forms.Application]::DoEvents()
            }

            $emptyBytes = New-Object byte[] 0
            $sha256.TransformFinalBlock($emptyBytes, 0, 0) | Out-Null
            $diskHash = ([BitConverter]::ToString($sha256.Hash)).Replace("-", "")
            Write-Log "Drive  SHA-256: $diskHash"

            if ($origHash -eq $diskHash) {
                $lblStatus.Text = "VERIFIED: Every byte matches!"
                Write-Log "SUCCESS: SHA-256 hashes match 100%!"
                [System.Windows.Forms.MessageBox]::Show("SHA-256 Match! All $rawSize bytes at the end of Disk $diskNum match your file.", "Verification Passed", "OK", "Information") | Out-Null
            } else {
                $lblStatus.Text = "VERIFICATION FAILED: Hash mismatch!"
                Write-Log "ERROR: SHA-256 hashes do NOT match!"
                [System.Windows.Forms.MessageBox]::Show("SHA-256 Mismatch! The data on the flash drive does not match the source file.", "Verification Failed", "OK", "Error") | Out-Null
            }
        }
        finally {
            $fs.Close()
            $sha256.Dispose()
        }
    }

    # Drag & Drop Events
    $dragEnterHandler = {
        param($s, $e)
        if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
        }
    }
    $dragDropHandler = {
        param($s, $e)
        $files = $e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        if ($files -and $files.Count -gt 0) { Set-InputFile $files[0] }
    }
    $form.Add_DragEnter($dragEnterHandler)
    $form.Add_DragDrop($dragDropHandler)
    $pnlDrop.Add_DragEnter($dragEnterHandler)
    $pnlDrop.Add_DragDrop($dragDropHandler)

    $btnBrowse.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        if ($dlg.ShowDialog() -eq "OK") { Set-InputFile $dlg.FileName }
    })

    $btnRefresh.Add_Click({ Load-Drives })
    $cmbDrives.Add_SelectedIndexChanged({ Update-Preview })

    $btnVerify.Add_Click({
        $disk = $script:UsbDisks[$cmbDrives.SelectedIndex]
        $rawSize = (Get-Item -LiteralPath $script:SelectedFile).Length
        $rem = $rawSize % 512
        $paddedSize = if ($rem -eq 0) { $rawSize } else { $rawSize + (512 - $rem) }
        $offset = [int64]([math]::Floor(($disk.Size - $paddedSize) / 512) * 512)

        $btnWrite.Enabled = $false
        $btnVerify.Enabled = $false
        try {
            Run-Verify -diskNum $disk.Number -offset $offset -rawSize $rawSize
        } catch {
            Write-Log "ERROR: $($_.Exception.Message)"
        }
        $btnWrite.Enabled = $true
        $btnVerify.Enabled = $true
    })

    $btnWrite.Add_Click({
        $disk = $script:UsbDisks[$cmbDrives.SelectedIndex]
        $targetPath = "\\.\PHYSICALDRIVE$($disk.Number)"
        $rawSize = (Get-Item -LiteralPath $script:SelectedFile).Length
        $rem = $rawSize % 512
        $paddedSize = if ($rem -eq 0) { $rawSize } else { $rawSize + (512 - $rem) }
        $offset = [int64]([math]::Floor(($disk.Size - $paddedSize) / 512) * 512)

        $confirmMsg = "Write $paddedSize bytes to the end of:`n$targetPath ($($disk.FriendlyName))`n`nStart Offset: $offset (0x$($offset.ToString('X')))`n"
        if ($lblWarning.Text) { $confirmMsg += "`n$($lblWarning.Text)`n" }
        $confirmMsg += "`nProceed?"

        $res = [System.Windows.Forms.MessageBox]::Show($confirmMsg, "Confirm Raw Disk Write", "YesNo", "Warning")
        if ($res -ne "Yes") { return }

        $btnWrite.Enabled = $false
        $btnVerify.Enabled = $false
        $lockedHandles = New-Object System.Collections.Generic.List[Microsoft.Win32.SafeHandles.SafeFileHandle]

        try {
            $partitions = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Where-Object DriveLetter)
            foreach ($p in $partitions) {
                $volPath = "\\.\$($p.DriveLetter):"
                Write-Log "Locking & dismounting $volPath..."
                $lockedHandles.Add([DiskHelper]::LockAndDismount($volPath))
            }

            $lblStatus.Text = "Writing raw sectors to $targetPath..."
            $inStream = [System.IO.File]::OpenRead($script:SelectedFile)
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

                    $pct = [int][math]::Min(100, [math]::Round(($totalWritten / $paddedSize) * 100))
                    $progBar.Value = $pct
                    $lblPercent.Text = "$pct%"
                    [System.Windows.Forms.Application]::DoEvents()
                }
                $outStream.Flush()
                Write-Log "Write complete: $totalWritten bytes written at offset $offset."
            }
            finally {
                $inStream.Close()
                $outStream.Close()
            }

            Run-Verify -diskNum $disk.Number -offset $offset -rawSize $rawSize
        }
        catch {
            $lblStatus.Text = "Error occurred"
            Write-Log "ERROR: $($_.Exception.Message)"
            [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, "Write Error", "OK", "Error") | Out-Null
        }
        finally {
            foreach ($h in $lockedHandles) {
                if ($h -and -not $h.IsClosed) { $h.Close() }
            }
        }

        $btnWrite.Enabled = $true
        $btnVerify.Enabled = $true
    })

    # Initialize & Show
    Load-Drives
    if ($InitialFile) { Set-InputFile $InitialFile }
    [void]$form.ShowDialog()
}
catch {
    Write-Host "STARTUP ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Read-Host "Press Enter to exit"
}
