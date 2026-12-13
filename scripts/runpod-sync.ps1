<#
.SYNOPSIS
    Processes a local music folder with LyricLoom on a Runpod GPU Pod and brings the .lrc files back.

.DESCRIPTION
    1. Packs the folder as a ZIP and uploads it to the Pod over SSH (scp).
    2. Runs `lyricloom-pod process` on the Pod and shows its output.
    3. Downloads only the .lrc files LyricLoom wrote (main, .original, .japanese, .romaji) and puts
       them next to your audio files. A local .lrc that would change is kept first as .lrc.bak
       (.lrc.bak1, ... when a backup already exists), as LyricLoom itself does.

    Your audio is uploaded to the Pod. It stays in /workspace/music on the Pod (so a second run
    reuses LyricLoom's cache) unless you pass -RemoveRemoteAudio. Uses the OpenSSH client that ships
    with Windows 10/11. Files travel as ZIP archives with UTF-8 names: Windows' tar.exe crashes on
    Japanese file names. See docs/runpod.md.

.EXAMPLE
    .\scripts\runpod-sync.ps1 -PodHost 203.0.113.10 -Port 22044 -Path "D:\Music\Artist\Album"

.EXAMPLE
    .\scripts\runpod-sync.ps1 -PodHost 203.0.113.10 -Port 22044 -Path "D:\Music\Album" -IdentityFile ~\.ssh\id_ed25519 -Force -NoCloud
#>
[CmdletBinding()]
param(
    # The Pod's public IP (Runpod: Connect > "SSH over exposed TCP").
    [Parameter(Mandatory = $true)][string]$PodHost,
    # The public port mapped to the Pod's port 22.
    [Parameter(Mandatory = $true)][int]$Port,
    # A local folder with audio files (an album, an artist or a whole library).
    [Parameter(Mandatory = $true)][string]$Path,
    [string]$User = "root",
    # Private key for the public key you added to Runpod (default: ssh's own choice).
    [string]$IdentityFile = "",
    # Folder on the Pod that the uploads go into; must be the Pod's LyricLoom library.
    [string]$RemoteLibrary = "/workspace/music",
    # Reprocess tracks that already have LyricLoom lyrics.
    [switch]$Force,
    # Never upload audio to AssemblyAI from the Pod for this run.
    [switch]$NoCloud,
    # Delete this folder's audio from the Pod after the lyrics are downloaded.
    [switch]$RemoveRemoteAudio
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Quote-Sh([string]$s) {
    # One POSIX shell word: single quotes, with each ' written as '\''.
    return "'" + $s.Replace("'", "'\''") + "'"
}

function Invoke-Native([string]$exe, [string[]]$arguments) {
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "$exe failed with exit code $LASTEXITCODE." }
}

foreach ($tool in "ssh", "scp") {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool was not found. Install the Windows OpenSSH client (Settings > System > Optional features)."
    }
}

$source = (Resolve-Path -LiteralPath $Path).ProviderPath
if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw "-Path must be a folder: $source" }
$source = $source.TrimEnd('\', '/')
$parent = Split-Path -Parent $source
$name = Split-Path -Leaf $source
if ([string]::IsNullOrEmpty($parent) -or [string]::IsNullOrEmpty($name)) {
    throw "Choose a folder inside a drive, not the drive root: $source"
}
if ($name.Contains("/")) { throw "The folder name contains '/': $name" }

$sshArgs = @("-p", "$Port")
$scpArgs = @("-P", "$Port")
if ($IdentityFile) {
    $key = (Resolve-Path -LiteralPath $IdentityFile).ProviderPath
    $sshArgs += @("-i", $key)
    $scpArgs += @("-i", $key)
}
$target = "$User@$PodHost"
$id = [guid]::NewGuid().ToString("N")
$temp = Join-Path ([IO.Path]::GetTempPath()) "lyricloom-runpod-$id"
New-Item -ItemType Directory -Path $temp | Out-Null
$upload = Join-Path $temp "upload.zip"
$lyrics = Join-Path $temp "lyrics.zip"
$extract = Join-Path $temp "lyrics"
$remoteDir = "$RemoteLibrary/$name"
$remoteUpload = "/tmp/lyricloom-upload-$id.zip"
$remoteLyrics = "/tmp/lyricloom-lyrics-$id.zip"
$transfer = "python3.11 /opt/lyricloom/pod_transfer.py"
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

try {
    Write-Host "Packing $source ..."
    # Audio is already compressed: store it. The ZIP keeps each file's time, so LyricLoom's cache on
    # the Pod still matches next time; names are UTF-8 (Japanese titles, accents).
    [IO.Compression.ZipFile]::CreateFromDirectory($source, $upload, [IO.Compression.CompressionLevel]::NoCompression,
                                                 $true, [Text.Encoding]::UTF8)

    Write-Host "Uploading to $target ..."
    Invoke-Native "scp" ($scpArgs + @($upload, "${target}:$remoteUpload"))
    $unpack = "$transfer unpack $(Quote-Sh $remoteUpload) $(Quote-Sh $RemoteLibrary); " +
              "status=`$?; rm -f $(Quote-Sh $remoteUpload); exit `$status"
    Invoke-Native "ssh" ($sshArgs + @($target, $unpack))

    Write-Host "Processing on the Pod (this can take a while) ..."
    $process = "lyricloom-pod process $(Quote-Sh $remoteDir)"
    if ($Force) { $process += " --force" }
    if ($NoCloud) { $process += " --no-cloud" }
    & ssh @sshArgs $target $process
    $processExit = $LASTEXITCODE
    if ($processExit -eq 2) { throw "lyricloom process refused the folder (exit 2); see the message above." }
    if ($processExit -eq 255) { throw "The SSH connection failed while processing." }
    if ($processExit -ne 0) { Write-Warning "Some tracks failed (exit $processExit). The lyrics that were written are still downloaded." }

    Write-Host "Downloading the lyrics ..."
    # Only *.lrc: LyricLoom's own .lrc.bak copies on the Pod are not brought back.
    $pack = "$transfer pack-lrc $(Quote-Sh $RemoteLibrary) $(Quote-Sh $name) $(Quote-Sh $remoteLyrics)"
    Invoke-Native "ssh" ($sshArgs + @($target, $pack))
    Invoke-Native "scp" ($scpArgs + @("${target}:$remoteLyrics", $lyrics))
    & ssh @sshArgs $target "rm -f $(Quote-Sh $remoteLyrics)" | Out-Null

    # ExtractToDirectory refuses entries that would land outside $extract.
    [IO.Compression.ZipFile]::ExtractToDirectory($lyrics, $extract, [Text.Encoding]::UTF8)

    $root = (Resolve-Path -LiteralPath $extract).ProviderPath
    $written = 0; $unchanged = 0; $backedUp = 0
    foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File -Filter "*.lrc") {
        $relative = $file.FullName.Substring($root.Length).TrimStart('\', '/')
        $destination = Join-Path $parent $relative
        # never write outside the folder that was sent (a crafted archive cannot escape it)
        $full = [IO.Path]::GetFullPath($destination)
        if (-not $full.StartsWith($source + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
            Write-Warning "Skipped a path outside the folder: $relative"
            continue
        }
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            if ((Get-FileHash -LiteralPath $full).Hash -eq (Get-FileHash -LiteralPath $file.FullName).Hash) {
                $unchanged++
                continue
            }
            $backup = "$full.bak"
            $n = 1
            while (Test-Path -LiteralPath $backup) { $backup = "$full.bak$n"; $n++ }
            Copy-Item -LiteralPath $full -Destination $backup
            $backedUp++
        }
        else {
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        }
        Copy-Item -LiteralPath $file.FullName -Destination $full -Force
        $written++
    }
    Write-Host "Lyrics: $written written, $unchanged unchanged, $backedUp previous files kept as .bak."

    if ($RemoveRemoteAudio) {
        Write-Host "Removing $remoteDir from the Pod ..."
        Invoke-Native "ssh" ($sshArgs + @($target, "rm -rf -- $(Quote-Sh $remoteDir)"))
    }
    exit $processExit
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
