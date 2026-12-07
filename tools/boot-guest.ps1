<#
.SYNOPSIS
Boots a disk image or a CD on a sun4m or sun4u machine with the LEMU binaries in this folder.

.DESCRIPTION
Starts qemu-system-sparc.exe (sun4m machines) or qemu-system-sparc64.exe (sun4u) from the folder
this script is in, with the guest's serial console in this window and a copy of it in a log file.
The disk image is opened with snapshot=on, so nothing is written to it: what the guest writes is
gone when QEMU ends. Leave the console with Ctrl-A X.

The log's first lines say which binary, version and firmware ran and the whole command line, so
the log is enough to report a test.

.PARAMETER Machine
sun4u, or a sun4m machine: SS-5, SS-10, SS-20, SS-600MP, SS-4, LX, Voyager, SPARCClassic,
SPARCbook.

.PARAMETER Disk
An installed disk image (.qcow2, or anything else as raw). On sun4u it is the primary IDE master,
on sun4m SCSI target 0.

.PARAMETER Cdrom
A CD image. On sun4u it is the secondary IDE master, on sun4m SCSI target 2. With -Cdrom and no
-Boot, the machine boots from the CD.

.PARAMETER Boot
c (disk) or d (CD). Default: d with -Cdrom, c otherwise.

.PARAMETER Memory
In MB. Default: 1024 on sun4u, 256 on sun4m.

.PARAMETER MachineOptions
Added to -M after the machine name, for example "idle-halt=off" on sun4u.

.PARAMETER Display
Adds a window with this frame buffer (-vga): std on sun4u; tcx, cg3 on sun4m. Without it the
machine has no screen and the firmware uses the serial console.

.PARAMETER Log
The log file. Default: boot-<machine>-<date>-<time>.log in the current folder.

.PARAMETER ExtraArgs
Further QEMU arguments, added at the end.

.PARAMETER WhatIf
Prints the command line and starts nothing.

.EXAMPLE
.\boot-guest.ps1 -Machine sun4u -Disk C:\vm\solaris10.qcow2

.EXAMPLE
.\boot-guest.ps1 -Machine sun4u -Disk C:\vm\netbsd.qcow2 -MachineOptions idle-halt=off

.EXAMPLE
.\boot-guest.ps1 -Machine SS-5 -Cdrom C:\iso\NetBSD-11.1-sparc.iso -Display tcx
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('sun4u', 'SS-5', 'SS-10', 'SS-20', 'SS-600MP', 'SS-4', 'LX', 'Voyager',
                 'SPARCClassic', 'SPARCbook')]
    [string]$Machine,
    [string]$Disk,
    [string]$Cdrom,
    [ValidateSet('c', 'd')]
    [string]$Boot,
    [int]$Memory,
    [string]$MachineOptions,
    [string]$Display,
    [string]$Log,
    [string[]]$ExtraArgs = @(),
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'

if (-not $Disk -and -not $Cdrom) {
    throw 'Give -Disk, -Cdrom or both.'
}
$sun4u = $Machine -eq 'sun4u'
$name = if ($sun4u) { 'qemu-system-sparc64.exe' } else { 'qemu-system-sparc.exe' }
$qemu = Join-Path $PSScriptRoot $name
if (-not (Test-Path -LiteralPath $qemu)) {
    throw "$name is not in $PSScriptRoot. Keep this script in the folder of the build."
}

# QEMU splits -drive and -chardev options at commas: a comma in a path is doubled
function Get-DriveOption([string]$path, [string]$rest) {
    $full = (Resolve-Path -LiteralPath $path).Path
    $format = if ($full -match '\.qcow2$') { 'qcow2' } else { 'raw' }
    'file={0},format={1},{2}' -f $full.Replace(',', ',,'), $format, $rest
}

if (-not $Memory) { $Memory = if ($sun4u) { 1024 } else { 256 } }
if (-not $Boot) { $Boot = if ($Cdrom) { 'd' } else { 'c' } }
if (-not $Log) { $Log = 'boot-{0}-{1:yyyyMMdd-HHmmss}.log' -f $Machine, (Get-Date) }
$Log = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Log)

$machineArg = if ($MachineOptions) { "$Machine,$MachineOptions" } else { $Machine }
$qemuArgs = @('-M', $machineArg, '-m', "$Memory", '-nodefaults', '-monitor', 'none',
              '-chardev', ('stdio,id=con,mux=on,signal=off,logfile={0},logappend=on' -f
                           $Log.Replace(',', ',,')),
              '-serial', 'chardev:con', '-boot', $Boot)
if ($Display) {
    $qemuArgs += @('-vga', $Display)
} else {
    $qemuArgs += @('-display', 'none')
}
if ($sun4u) {
    if ($Disk) { $qemuArgs += @('-drive', (Get-DriveOption $Disk 'if=ide,index=0,snapshot=on')) }
    if ($Cdrom) { $qemuArgs += @('-drive', (Get-DriveOption $Cdrom 'if=ide,index=2,media=cdrom,readonly=on')) }
    $qemuArgs += @('-nic', 'user,model=sunhme')
} else {
    if ($Disk) { $qemuArgs += @('-drive', (Get-DriveOption $Disk 'if=scsi,index=0,snapshot=on')) }
    if ($Cdrom) { $qemuArgs += @('-drive', (Get-DriveOption $Cdrom 'if=scsi,index=2,media=cdrom,readonly=on')) }
    $qemuArgs += @('-nic', 'user,model=lance')
}
$qemuArgs += $ExtraArgs

$share = Join-Path $PSScriptRoot 'share'
$firmware = Join-Path $share $(if ($sun4u) { 'openbios-sparc64' } else { 'openbios-sparc32' })
$version = (& $qemu --version | Select-Object -First 1)
$header = @(
    "# $(Get-Date -Format o)"
    "# $version"
    "# $qemu"
    "# firmware $firmware sha256 $((Get-FileHash -Algorithm SHA256 -LiteralPath $firmware).Hash.ToLower())"
    "# $name $($qemuArgs -join ' ')"
    ''
)
$header | ForEach-Object { Write-Host $_ }
if ($WhatIf) { return }

[System.IO.File]::WriteAllLines($Log, $header)
Write-Host "Console log: $Log. Leave with Ctrl-A X."
& $qemu @qemuArgs
Write-Host "QEMU ended with exit code $LASTEXITCODE. Console log: $Log"
exit $LASTEXITCODE
