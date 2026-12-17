<#
.SYNOPSIS
    One-line bootstrap: downloads this repo and builds Win11-Minimal.iso.

.DESCRIPTION
    Paste into PowerShell on any Windows 10/11 PC:

        irm https://raw.githubusercontent.com/CopperArch/win11-minimal-gaming/master/get.ps1 | iex

    It elevates itself (one UAC prompt), downloads the latest copy of this
    repository, installs the one prerequisite (Windows ADK Deployment Tools,
    for oscdimg.exe) if missing, then builds the ISO from Microsoft's newest
    Windows 11 release in English International (en-GB) and writes it to
    your Downloads folder as Win11-Minimal.iso.

    Needs ~40 GB free on the system drive and 1.5-2.5 hours (mostly CPU-bound
    image servicing). Safe to re-run: the downloaded Windows ISO is resumed /
    reused from the work folder.

    Environment overrides (optional, set before running the one-liner):
      $env:W11MG_BRANCH   repo branch to build from     (default: master)
      $env:W11MG_WORKDIR  scratch folder for the build  (default: C:\Win11-Minimal-Build)
      $env:W11MG_OUTDIR   where the finished ISO goes   (default: your Downloads)
#>
$ErrorActionPreference = "Stop"
$ProgressPreference    = "SilentlyContinue"

$Repo    = "CopperArch/win11-minimal-gaming"
$Branch  = if ($env:W11MG_BRANCH)  { $env:W11MG_BRANCH }  else { "master" }
$WorkDir = if ($env:W11MG_WORKDIR) { $env:W11MG_WORKDIR } else { Join-Path $env:SystemDrive "Win11-Minimal-Build" }
$OutDir  = if ($env:W11MG_OUTDIR)  { $env:W11MG_OUTDIR }  else { Join-Path $env:USERPROFILE "Downloads" }
$SelfUrl = "https://raw.githubusercontent.com/$Repo/$Branch/get.ps1"

function Write-Step([string]$m) { Write-Host "==> $m" -ForegroundColor Cyan }

# -- Elevate (DISM image servicing requires Administrator) --------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Step "Requesting administrator rights..."
    # Carry the overrides across the elevation boundary, then re-run this same one-liner.
    $envPrefix = ""
    foreach ($n in "W11MG_BRANCH", "W11MG_WORKDIR") {
        $v = [Environment]::GetEnvironmentVariable($n)
        if ($v) { $envPrefix += "`$env:$n='$($v -replace "'", "''")'; " }
    }
    # Pin the output folder to THIS user's Downloads (elevation can switch profiles).
    $envPrefix += "`$env:W11MG_OUTDIR='$($OutDir -replace "'", "''")'; "
    $cmd = "$envPrefix irm '$SelfUrl' | iex"
    Start-Process powershell.exe -Verb RunAs -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-NoExit", "-Command", $cmd)
    return
}

Write-Host ""
Write-Host "  Win11 Minimal Gaming - ISO builder" -ForegroundColor White
Write-Host "  Latest Windows 11, English International  ->  $OutDir\Win11-Minimal.iso" -ForegroundColor DarkGray
Write-Host ""

# -- Pre-flight: free space ---------------------------------------------------
$drive = (Split-Path -Qualifier $WorkDir).TrimEnd(':')
$freeGB = [math]::Round((Get-PSDrive -Name $drive).Free / 1GB)
if ($freeGB -lt 40) {
    Write-Host "[WARN] Only $freeGB GB free on ${drive}: - the build needs ~40 GB. Set `$env:W11MG_WORKDIR to a bigger drive if it fails." -ForegroundColor Yellow
}

# -- Fetch the repo (zip; no git needed) -------------------------------------
New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
$zip = Join-Path $WorkDir "repo.zip"
$src = Join-Path $WorkDir "src"
Write-Step "Downloading $Repo ($Branch)..."
Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/$Repo/zip/refs/heads/$Branch" -OutFile $zip
Remove-Item $src -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive -Path $zip -DestinationPath $src -Force
$repoDir = Get-ChildItem $src -Directory | Select-Object -First 1 -ExpandProperty FullName
Get-ChildItem $repoDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

# Keep the multi-GB Windows ISO download in the work folder (not inside the
# re-extracted source tree) so a re-run resumes/reuses it.
$cacheBuild = Join-Path $WorkDir "build"
New-Item -ItemType Directory -Path $cacheBuild -Force | Out-Null
$linkPath = Join-Path $repoDir "build"
if (-not (Test-Path $linkPath)) { New-Item -ItemType Junction -Path $linkPath -Target $cacheBuild | Out-Null }

# -- Build (console mode; installs the ADK automatically if needed) ----------
Write-Step "Starting the build (1.5-2.5 hours)..."
$buildArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $repoDir "Build-Iso.ps1"), "-NoGui", "-OutDir", $OutDir)
if (Test-Path (Join-Path $cacheBuild "windows11.iso.complete")) { $buildArgs += "-SkipDownload" }
# Continue, not Stop: the build's console output includes native stderr lines
# (curl, DISM), which PS 5.1 would otherwise turn into a terminating error here.
$ErrorActionPreference = "Continue"
& powershell.exe @buildArgs
