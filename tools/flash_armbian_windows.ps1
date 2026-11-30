[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateRange(0,255)][int]$DiskNumber,
    [Parameter(Mandatory=$true)][string]$Image,
    [Parameter(Mandatory=$true)][string]$Boot,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedImageSha256,
    [Parameter(Mandatory=$true)][ValidateRange(1,9223372036854775807)][long]$ExpectedDiskBytes,
    [ValidatePattern('^[0-9a-fA-F]{64}$')][string]$ExpectedBootSha256 = '3319177bae410fafa164264af06438f822119eb51eef3d98c9f9929fc7b95fad',
    [string]$Backup,
    [switch]$NoBackupAck
)

$ErrorActionPreference = 'Stop'

function Fail([string]$Message) { throw "ERROR: $Message" }
function Assert-Hash([string]$Path, [string]$Expected, [string]$Label) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { Fail "$Label does not exist: $Path" }
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $Expected.ToLowerInvariant()) { Fail "$Label SHA256 mismatch: $actual" }
    return $actual
}
function Read-Exactly([System.IO.Stream]$Stream, [byte[]]$Buffer, [int]$Count) {
    $total = 0
    while ($total -lt $Count) {
        $n = $Stream.Read($Buffer, $total, $Count - $total)
        if ($n -eq 0) { Fail 'unexpected end of device/image' }
        $total += $n
    }
}
function Assert-StreamRangeHash([System.IO.Stream]$Stream, [long]$Offset, [long]$Length, [string]$Expected, [string]$Label) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $Stream.Position = $Offset
        $buffer = New-Object byte[] (4MB)
        $remaining = $Length
        while ($remaining -gt 0) {
            $n = [int][Math]::Min($buffer.Length, $remaining)
            Read-Exactly $Stream $buffer $n
            [void]$sha.TransformBlock($buffer, 0, $n, $buffer, 0)
            $remaining -= $n
        }
        [void]$sha.TransformFinalBlock([byte[]]@(), 0, 0)
        $actual = ([BitConverter]::ToString($sha.Hash)).Replace('-', '').ToLowerInvariant()
        if ($actual -ne $Expected.ToLowerInvariant()) { Fail "$Label readback SHA256 mismatch: $actual" }
        Write-Host "$Label readback PASS ($Length bytes)"
    } finally { $sha.Dispose() }
}
function Get-TargetIdentity($Disk) {
    if ($Disk.UniqueId) { return "$($Disk.UniqueId)|$($Disk.FriendlyName)|$($Disk.Model)|$($Disk.Size)" }
    return "$($Disk.Location)|$($Disk.FriendlyName)|$($Disk.Model)|$($Disk.Size)"
}
function Assert-Target($ExpectedIdentity) {
    $current = Get-Disk -Number $DiskNumber
    if ($current.Size -ne $ExpectedDiskBytes) { Fail "target capacity changed: $($current.Size) != $ExpectedDiskBytes" }
    if ("$($current.FriendlyName) $($current.Model)" -notmatch 'UMS disk 0') { Fail "target is not UMS disk 0: $($current.FriendlyName)" }
    if ((Get-TargetIdentity $current) -ne $ExpectedIdentity) { Fail 'target identity changed; aborting before write' }
    $mounted = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -or $_.AccessPaths }
    if ($mounted) { Fail 'target has mounted volumes; unmount them in Disk Management first' }
    return $current
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Fail 'run PowerShell as Administrator' }

$Image = (Resolve-Path -LiteralPath $Image).Path
$Boot = (Resolve-Path -LiteralPath $Boot).Path
if ($Backup) { $Backup = [System.IO.Path]::GetFullPath($Backup) }

$disk = Get-Disk -Number $DiskNumber
if ($disk.Size -ne $ExpectedDiskBytes) { Fail "capacity mismatch: $($disk.Size) != $ExpectedDiskBytes" }
if ("$($disk.FriendlyName) $($disk.Model)" -notmatch 'UMS disk 0') { Fail "not UMS disk 0: $($disk.FriendlyName)" }
$mounted = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -or $_.AccessPaths }
if ($mounted) { Fail 'target has mounted volumes; unmount them in Disk Management first' }
$targetIdentity = Get-TargetIdentity $disk

$imageSha = Assert-Hash $Image $ExpectedImageSha256 'image'
$bootSha = Assert-Hash $Boot $ExpectedBootSha256 'bootloader'
$imageSize = (Get-Item -LiteralPath $Image).Length
$bootSize = (Get-Item -LiteralPath $Boot).Length
if ($imageSize -le 0 -or ($imageSize % 512) -ne 0) { Fail 'image must be nonempty and 512-byte aligned' }
if ($imageSize -gt $ExpectedDiskBytes) { Fail 'image is larger than target' }
if ($bootSize -le 0 -or $bootSize -gt ($ExpectedDiskBytes - 8192)) { Fail 'bootloader size is invalid for target' }
$bootBytes = [System.IO.File]::ReadAllBytes($Boot)
if ($bootBytes.Length -ne $bootSize) { Fail 'bootloader changed while reading' }
$bootCheck = [System.Security.Cryptography.SHA256]::Create()
try { $bootActual = ([BitConverter]::ToString($bootCheck.ComputeHash($bootBytes))).Replace('-', '').ToLowerInvariant() }
finally { $bootCheck.Dispose() }
if ($bootActual -ne $bootSha) { Fail 'bootloader changed after hash verification' }
if ($bootBytes.Length -lt 8 -or [Text.Encoding]::ASCII.GetString($bootBytes, 0, 8) -ne 'TOC0.GLH') { Fail 'bootloader is not TOC0.GLH' }
$paddedLength = [int]([Math]::Ceiling($bootBytes.Length / 512.0) * 512)
$padded = New-Object byte[] $paddedLength
[Array]::Copy($bootBytes, $padded, $bootBytes.Length)
$paddedHasher = [System.Security.Cryptography.SHA256]::Create()
try { $paddedSha = ([BitConverter]::ToString($paddedHasher.ComputeHash($padded))).Replace('-', '').ToLowerInvariant() }
finally { $paddedHasher.Dispose() }

Write-Host "Target : PhysicalDrive$DiskNumber ($($disk.FriendlyName))"
Write-Host "Capacity: $ExpectedDiskBytes bytes"
Write-Host "Image  : $Image ($imageSize bytes, $imageSha)"
Write-Host "Boot   : $Boot ($bootSize -> $paddedLength bytes, $bootSha)"
Write-Host "Backup : $(if ($Backup) { $Backup } else { '<none>' })"
$answer = Read-Host 'Type ERASE-REMIX-MINI to continue'
if ($answer -ne 'ERASE-REMIX-MINI') { Fail 'confirmation mismatch; nothing written' }
if (-not $Backup) {
    if (-not $NoBackupAck) { Fail 'set -Backup or explicitly add -NoBackupAck' }
} elseif (Test-Path -LiteralPath $Backup) {
    Fail "backup path already exists: $Backup"
} elseif (-not (Test-Path -LiteralPath (Split-Path -Parent $Backup) -PathType Container)) {
    Fail 'backup parent directory does not exist'
}

$devicePath = "\\.\PHYSICALDRIVE$DiskNumber"
if ($Backup) {
    Write-Host '== Full eMMC backup =='
    $src = $null; $dst = $null; $backupHasher = [System.Security.Cryptography.SHA256]::Create()
    try {
        Assert-Target $targetIdentity | Out-Null
        $src = [System.IO.File]::Open($devicePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $dst = [System.IO.File]::Open($Backup, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $buffer = New-Object byte[] (4MB)
        $remaining = $ExpectedDiskBytes
        while ($remaining -gt 0) {
            $n = [int][Math]::Min($buffer.Length, $remaining)
            Read-Exactly $src $buffer $n
            $dst.Write($buffer, 0, $n)
            [void]$backupHasher.TransformBlock($buffer, 0, $n, $buffer, 0)
            $remaining -= $n
        }
        [void]$backupHasher.TransformFinalBlock([byte[]]@(), 0, 0)
        $dst.Flush($true)
        $backupSha = ([BitConverter]::ToString($backupHasher.Hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        if ($dst) { $dst.Dispose() }
        if ($src) { $src.Dispose() }
        $backupHasher.Dispose()
    }
    if ((Get-Item -LiteralPath $Backup).Length -ne $ExpectedDiskBytes) { Fail 'backup size mismatch' }
    Write-Host "Backup SHA256: $backupSha"
}

Write-Host '== Write Armbian image =='
$dev = $null; $src = $null; $imageHasher = [System.Security.Cryptography.SHA256]::Create()
try {
    Assert-Target $targetIdentity | Out-Null
    $dev = [System.IO.File]::Open($devicePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $src = [System.IO.File]::Open($Image, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    $dev.Position = 0
    $buffer = New-Object byte[] (4MB)
    $remaining = $imageSize
    while ($remaining -gt 0) {
        $n = [int][Math]::Min($buffer.Length, $remaining)
        Read-Exactly $src $buffer $n
        $dev.Write($buffer, 0, $n)
        [void]$imageHasher.TransformBlock($buffer, 0, $n, $buffer, 0)
        $remaining -= $n
    }
    [void]$imageHasher.TransformFinalBlock([byte[]]@(), 0, 0)
    $writtenImageSha = ([BitConverter]::ToString($imageHasher.Hash)).Replace('-', '').ToLowerInvariant()
    if ($writtenImageSha -ne $imageSha) { Fail 'image changed while writing' }
    $dev.Flush($true)
    Assert-StreamRangeHash $dev 0 $imageSize $imageSha 'image'
} finally {
    if ($src) { $src.Dispose() }
    if ($dev) { $dev.Dispose() }
    $imageHasher.Dispose()
}

Write-Host '== Write TOC0-DTB at LBA 16 =='
$dev = $null
try {
    Assert-Target $targetIdentity | Out-Null
    $dev = [System.IO.File]::Open($devicePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $dev.Position = 16 * 512
    $dev.Write($padded, 0, $padded.Length)
    $dev.Flush($true)
    Assert-StreamRangeHash $dev (16 * 512) $paddedLength $paddedSha 'bootloader'
} finally { if ($dev) { $dev.Dispose() } }

Write-Host 'PASS: unplug OTG, power off for 3 seconds, then power on normally.'
