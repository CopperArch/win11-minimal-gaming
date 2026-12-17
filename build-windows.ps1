<#
.SYNOPSIS
    Builds Win11-Minimal.iso — a heavily size-reduced, gaming-focused
    Windows 11 Pro install ISO.

.DESCRIPTION
    Fetches the official Windows 11 ISO straight from Microsoft (same
    official API sequence used by the sibling Win11-Install project's
    build script), mounts it, extracts it, runs slim-image.ps1 against the
    extracted install.wim (the actual size-reduction work — see that
    script's header for what it does and why), injects autounattend.xml
    and first-boot-tweaks.ps1, then rebuilds a bootable ISO with
    oscdimg.exe (Microsoft's own tool, part of the free Windows ADK
    "Deployment Tools" feature).

    Needs roughly 40GB of free scratch space: the downloaded ISO (~8.5GB),
    the extracted copy (~8GB), WIM export/mount working space (can grow
    several GB during servicing), the final ESD (~3.5-4.5GB, see
    slim-image.ps1's honest size-expectation note), and the final rebuilt
    ISO (~3.5-4.5GB).

    UNVERIFIED: written without a prior test run — same caveat as the
    sibling project's Windows scripts. The whole pipeline should be
    considered unproven until it has actually been run end-to-end and the
    resulting ISO boot-tested in a VM (see README.md's verification
    section) — do not flash this to physical install media or use on real
    hardware before that.

.PARAMETER OscdimgPath
    Full path to oscdimg.exe, if it's not at the standard Windows ADK
    install location. Get the ADK (free) from:
    https://learn.microsoft.com/windows-hardware/get-started/adk-install
    — you only need the "Deployment Tools" feature, not the whole ADK.

.PARAMETER Language
    ISO language, as Microsoft's download page names it. Default "English
    International" (the European/UK English ISO; matches autounattend.xml's
    en-GB settings). Resolved at runtime against the CURRENT release.

.PARAMETER WinSkuId
    Optional override: a raw Microsoft SKU id. Normally leave empty. SKU ids
    change with EVERY Windows release (the old default 20047 belonged to an
    earlier release), so by default the script reads the current release's
    edition id from microsoft.com/software-download/windows11 and looks up the
    SKU for -Language — always the newest Windows 11 Microsoft serves.

.PARAMETER SkipDownload
    If a previous run already downloaded build\windows11.iso, reuse it
    instead of fetching again (handshake links expire in ~24h, and
    re-running the whole build while iterating on slim-image.ps1 is slow
    otherwise).

.PARAMETER OutDir
    Directory to write the finished Win11-Minimal.iso into. Defaults to the
    repo root (next to this script). The directory is created if it doesn't
    exist — e.g. -OutDir "$env:USERPROFILE\Downloads" to drop it straight
    into Downloads.
#>
param(
    [string]$OscdimgPath = "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Deployment Tools\amd64\Oscdimg\oscdimg.exe",
    [string]$Language = "English International",
    [string]$WinSkuId,
    [switch]$SkipDownload,
    [string]$OutDir
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$BuildDir = Join-Path $ScriptDir "build"
if (-not $OutDir) { $OutDir = $ScriptDir }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$OutIso = Join-Path $OutDir "Win11-Minimal.iso"

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "[ERR] This script must run elevated — the slim-image.ps1 stage needs Mount-WindowsImage/DISM, which require Administrator." -ForegroundColor Red
    Write-Host "Re-launch an elevated PowerShell and try again." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path $OscdimgPath)) {
    Write-Host "[ERR] oscdimg.exe not found at $OscdimgPath" -ForegroundColor Red
    Write-Host "Install the free Windows ADK 'Deployment Tools' feature from:" -ForegroundColor Yellow
    Write-Host "  https://learn.microsoft.com/windows-hardware/get-started/adk-install" -ForegroundColor Yellow
    Write-Host "...or pass -OscdimgPath if it's installed somewhere else." -ForegroundColor Yellow
    exit 1
}

New-Item -ItemType Directory -Path $BuildDir -Force | Out-Null
Set-Location $BuildDir

$isoDownloadPath = Join-Path $BuildDir "windows11.iso"
$isoDoneMarker   = "$isoDownloadPath.complete"   # written only after a full, successful download

# ── 1. Resolve a download link from Microsoft, unless reusing a prior download ──
if ($SkipDownload -and (Test-Path $isoDownloadPath) -and (Test-Path $isoDoneMarker)) {
    Write-Host "==> -SkipDownload set and $isoDownloadPath already exists — reusing it."
} else {
    Write-Host "==> Fetching a download link for the latest Windows 11 ($Language) from Microsoft..."
    # ═══════════════════════════════════════════════════════════════════════
    # WHEN WINDOWS 12 (or any future major release with its OWN download page)
    # SHIPS, UPDATE THESE FOUR VALUES — everything below them is generic and
    # doesn't need to change:
    #   $OrgId, $ProfileId, $InstanceId  — scoped to the CURRENT
    #     microsoft.com/software-download/windows11 page. A new major release
    #     gets its own page (e.g. .../windows12) with its own fresh IDs — find
    #     them the same way these were found: open that page's download flow
    #     in a browser with dev tools open and read the equivalent requests to
    #     vlscppe.microsoft.com/tags and ov-df.microsoft.com/mdt.js.
    #   $WinSkuId (the -WinSkuId param default, top of this file) — the SKU id
    #     for "English International, 64-bit" on that NEW page's SKU list.
    # A same-generation feature update (e.g. 24H2 -> 25H2 -> 26H2) does NOT
    # need any of this — it stays on the windows11 page under the same IDs,
    # and GetProductDownloadLinksBySku below already always resolves to
    # whatever Microsoft currently serves for this SKU, so those updates are
    # already picked up automatically with no script change. This project
    # deliberately does not attempt to auto-detect a next-generation release
    # switch: there is no page/API to point at until Microsoft actually
    # publishes one, so guessing at that ahead of time isn't something this
    # script can do reliably — update the four values above when it's real.
    # ═══════════════════════════════════════════════════════════════════════
    $OrgId = "y6jn8c31"
    $ProfileId = "606624d44113"
    $InstanceId = "560dc9f3-1aa5-4a2f-b63c-9e18f8d0e175"
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
    $pageUrl = "https://www.microsoft.com/en-us/software-download/windows11"

    # One full handshake attempt with a fresh session. Returns the download
    # Uri, or $null if Microsoft's anti-bot layer handed back an empty/soft
    # response (which it does intermittently — the layer is IP/session based).
    function Resolve-DownloadUrl {
        $SessionId = [guid]::NewGuid().ToString()
        $webSession = $null
        Invoke-WebRequest -UseBasicParsing -SessionVariable webSession -UserAgent $ua `
            -Uri "https://vlscppe.microsoft.com/tags?org_id=$OrgId&session_id=$SessionId" | Out-Null

        $mdt = Invoke-RestMethod -UseBasicParsing -WebSession $webSession -UserAgent $ua `
            -Uri "https://ov-df.microsoft.com/mdt.js?instanceId=$InstanceId&PageId=si&session_id=$SessionId"
        $w = $null; $rticks = $null
        if ($mdt -match '[?&]w=([A-F0-9]+)') { $w = $matches[1] }
        if ($mdt -match 'rticks="\+?(\d+)') { $rticks = $matches[1] }
        if (-not $w -or -not $rticks) {
            throw "Could not extract the w/rticks values from Microsoft's anti-bot handshake — their API may have changed since this script was written."
        }

        $mdtNow = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        Invoke-WebRequest -UseBasicParsing -WebSession $webSession -UserAgent $ua `
            -Uri "https://ov-df.microsoft.com/?session_id=$SessionId&CustomerId=$InstanceId&PageId=si&w=$w&mdt=$mdtNow&rticks=$rticks" | Out-Null

        # Resolve the CURRENT release's edition id + the SKU for $Language
        # (unless an explicit -WinSkuId override was given).
        $sku = $WinSkuId
        if (-not $sku) {
            $page = (Invoke-WebRequest -UseBasicParsing -UserAgent $ua -Uri $pageUrl).Content
            $ed = [regex]::Match($page, '<option value="(\d+)">Windows 11 \(multi-edition ISO')
            if (-not $ed.Success) { throw "Could not find the Windows 11 edition id on $pageUrl." }
            $skuRaw = Invoke-RestMethod -UseBasicParsing -WebSession $webSession -UserAgent $ua `
                -Headers @{ "Accept" = "application/json"; "Referer" = $pageUrl } `
                -Uri "https://www.microsoft.com/software-download-connector/api/getskuinformationbyproductedition?profile=$ProfileId&ProductEditionId=$($ed.Groups[1].Value)&SKU=undefined&friendlyFileName=undefined&Locale=en-US&sessionID=$SessionId"
            $skuInfo = if ($skuRaw -is [string]) { $skuRaw | ConvertFrom-Json } else { $skuRaw }
            $match = $skuInfo.Skus | Where-Object { $_.LocalizedLanguage -eq $Language -or $_.Language -eq $Language } | Select-Object -First 1
            if (-not $match) { throw "Language '$Language' not offered. Available: $(($skuInfo.Skus.LocalizedLanguage) -join ', ')" }
            $sku = $match.Id
            Write-Host "  Release edition $($ed.Groups[1].Value), SKU $sku ($($match.LocalizedLanguage))"
        }
        $linksRaw = Invoke-RestMethod -UseBasicParsing -WebSession $webSession -UserAgent $ua `
            -Headers @{ "Accept" = "application/json"; "Referer" = "https://www.microsoft.com/software-download/windows11" } `
            -Uri "https://www.microsoft.com/software-download-connector/api/GetProductDownloadLinksBySku?profile=$ProfileId&productEditionId=undefined&SKU=$sku&friendlyFileName=undefined&Locale=en-US&sessionID=$SessionId"
        # The body is often a JSON *string* containing JSON (double-encoded),
        # so ConvertFrom-Json may need a second pass to reach the object.
        $links = if ($linksRaw -is [string]) { $linksRaw | ConvertFrom-Json } else { $linksRaw }
        if ($links -is [string]) { $links = $links | ConvertFrom-Json }
        # Null-safe: a rate-limited response has no ProductDownloadOptions, so
        # don't index into it blindly (that was the old "Cannot index into a
        # null array" crash) — just return $null and let the caller retry.
        $opts = $links.ProductDownloadOptions
        if ($opts -and $opts.Count -gt 0) { return $opts[0].Uri }
        return $null
    }

    $url = $null
    $maxAttempts = 6
    for ($attempt = 1; $attempt -le $maxAttempts -and -not $url; $attempt++) {
        try {
            $url = Resolve-DownloadUrl
        } catch {
            Write-Host "  Attempt $attempt/$maxAttempts errored: $($_.Exception.Message)" -ForegroundColor Yellow
        }
        if (-not $url -and $attempt -lt $maxAttempts) {
            Write-Host "  Attempt $attempt/$maxAttempts got no link (Microsoft anti-bot throttling) — retrying in 15s..." -ForegroundColor Yellow
            Start-Sleep -Seconds 15
        }
    }
    if (-not $url) {
        throw "No download link after $maxAttempts attempts — Microsoft's anti-bot layer (IP/session based) is throttling this network. Wait ~15 min and retry, or download the ISO manually from https://www.microsoft.com/software-download/windows11 to build\windows11.iso and re-run with -SkipDownload."
    }

    Remove-Item $isoDoneMarker -Force -ErrorAction SilentlyContinue
    Write-Host "==> Got a link (expires in ~24h). Downloading..."
    # curl.exe (built into Windows 10/11): resumable + retries, and far faster
    # than Windows PowerShell 5.1's Invoke-WebRequest for an ~8 GB file.
    $curl = Join-Path $env:SystemRoot "System32\curl.exe"
    if (Test-Path $curl) {
        # curl writes progress/retry notices to stderr; under EAP=Stop PS 5.1
        # turns those into terminating errors whenever output is redirected
        # (GUI job, logging) — same issue as oscdimg below. Judge by exit code.
        $prevEAP = $ErrorActionPreference; $ErrorActionPreference = "Continue"
        & $curl -fL --retry 5 --retry-delay 10 --retry-all-errors -C - -o $isoDownloadPath $url 2>&1 |
            Where-Object { "$_" -match 'curl:|Warning' } | ForEach-Object { Write-Host "  $_" }
        $curlExit = $LASTEXITCODE; $ErrorActionPreference = $prevEAP
        if ($curlExit -ne 0) { throw "ISO download failed (curl exit $curlExit). Re-run to resume." }
    } else {
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -Uri $url -OutFile $isoDownloadPath -UseBasicParsing
    }
    Set-Content -Path $isoDoneMarker -Value (Get-Date -Format o)
}

# ── 2. Mount the ISO — Windows reads its UDF format natively ────────────
# Deliberately NOT using Get-Volume here to resolve the drive letter — it
# depends on the Storage Management CIM provider, which is unavailable in
# some remote/non-interactive PowerShell sessions (returns empty results
# even for pre-existing drives, not just the freshly mounted one). Diffing
# [System.IO.DriveInfo]'s CD-ROM list before/after mount works regardless.
Write-Host "==> Mounting and copying source files..."
$isoPath = (Resolve-Path $isoDownloadPath).Path
$cdromsBefore = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq "CDRom" } | ForEach-Object { $_.Name }
Mount-DiskImage -ImagePath $isoPath | Out-Null
Start-Sleep -Seconds 2
$cdromsAfter = [System.IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq "CDRom" -and $_.IsReady } | ForEach-Object { $_.Name }
$sourceRoot = $cdromsAfter | Where-Object { $cdromsBefore -notcontains $_ } | Select-Object -First 1
if (-not $sourceRoot) { $sourceRoot = $cdromsAfter | Select-Object -First 1 }
if (-not $sourceRoot) { throw "Could not find the drive letter Windows assigned to the mounted ISO — check Get-DiskImage/manually mounted drives." }
Write-Host "  Mounted at $sourceRoot"

$extractDir = Join-Path $BuildDir "extracted"
Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $extractDir | Out-Null
Copy-Item -Path "$sourceRoot*" -Destination $extractDir -Recurse -Force

Dismount-DiskImage -ImagePath $isoPath | Out-Null

# ── 2b. Report the actual OS edition/version/build being serviced ────────
# Read straight from the source image's own metadata rather than hardcoding
# "Windows 11" anywhere — if Microsoft ships a future "Windows 12/13" under
# this same SKU id, this reports whatever that image actually says it is.
# The GUI (Build-Iso.ps1) parses this exact "==> Detected: ..." line to show
# it near the top of the window. Non-fatal: a failure here doesn't block the
# build, it just means the GUI won't have a version line to show.
try {
    $sourceImage = Join-Path $extractDir "sources\install.esd"
    if (-not (Test-Path $sourceImage)) { $sourceImage = Join-Path $extractDir "sources\install.wim" }
    # Report the edition this build actually ships (Pro), not index 1 (usually Home).
    $proIdx  = (Get-WindowsImage -ImagePath $sourceImage -ErrorAction Stop | Where-Object { $_.ImageName -eq "Windows 11 Pro" } | Select-Object -First 1).ImageIndex
    if (-not $proIdx) { $proIdx = 1 }
    $wimInfo = Get-WindowsImage -ImagePath $sourceImage -Index $proIdx -ErrorAction Stop
    Write-Host "==> Detected: $($wimInfo.ImageName) - Build $($wimInfo.Version)"
} catch {
    Write-Host "==> Could not read source image version info (non-fatal): $_" -ForegroundColor Yellow
}

# ── 3. Slim install.wim down (offline DISM servicing) ───────────────────
# This is the actual size-reduction work — see slim-image.ps1's header.
# It's a separate script (not inlined) specifically so it can be re-run
# standalone against an already-extracted folder while iterating, without
# re-downloading/re-extracting the ~8.5GB source ISO every time.
Write-Host "==> Slimming install.wim (this is the slow part — see slim-image.ps1, expect 1-2+ hours)..."
& (Join-Path $ScriptDir "build-time\slim-image.ps1") -ExtractDir $extractDir
if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne $null) {
    throw "slim-image.ps1 failed (exit $LASTEXITCODE) — check the output above before continuing."
}

# ── 4. Inject autounattend.xml + $OEM$ first-boot script ─────────────────
Write-Host "==> Injecting autounattend.xml and `$OEM`$ first-boot script..."
Copy-Item (Join-Path $ScriptDir "autounattend.xml") (Join-Path $extractDir "autounattend.xml") -Force
$oemScripts = Join-Path $extractDir "sources\`$OEM`$\`$`$\Setup\Scripts"
New-Item -ItemType Directory -Path $oemScripts -Force | Out-Null
Copy-Item (Join-Path $ScriptDir "on-device\first-boot-tweaks.ps1") $oemScripts -Force
Copy-Item (Join-Path $ScriptDir "on-device\Start-GameMode.ps1") $oemScripts -Force
Copy-Item (Join-Path $ScriptDir "on-device\Show-BootLoader.ps1") $oemScripts -Force
Copy-Item (Join-Path $ScriptDir "on-device\Update-Drivers.ps1") $oemScripts -Force
Copy-Item (Join-Path $ScriptDir "on-device\Update-Windows.ps1") $oemScripts -Force

# ── 5. Rebuild with oscdimg ───────────────────────────────────────────────
# -m: ignore the (irrelevant here) max-image-size limit
# -o: dedupe identical files to save space
# -u2 -udfver102: UDF revision 1.02, matching what real Windows ISOs use —
#   lets install.esd sit as one file with no splitting needed
# -bootdata: dual boot catalog entries — platform 0 (BIOS, etfsboot.com)
#   and platform 0xEF (UEFI, efisys.bin — the "Press any key to boot from
#   CD/DVD" variant Microsoft's own media uses). NOT efisys_noprompt.bin:
#   with no prompt, every restart during Setup boots the installer again
#   while the USB stays plugged in (and first in boot order), so Setup loops
#   ("It looks like you started an upgrade..."). Found in the VM boot test.
Write-Host "==> Rebuilding as a hybrid BIOS+UEFI bootable ISO..."
$bootData = '2#p0,e,b"{0}\boot\etfsboot.com"#pEF,e,b"{0}\efi\microsoft\boot\efisys.bin"' -f $extractDir
# oscdimg writes its normal progress output to stderr, not just actual
# errors — with the global $ErrorActionPreference = "Stop" in effect,
# PowerShell 5.1 treats ANY stderr line from a native command as a
# terminating NativeCommandError regardless of exit code, which threw here
# even on a fully successful run (confirmed: the ISO was written correctly
# despite the reported "failure"). Relying on $LASTEXITCODE — already the
# actual failure check below — requires not treating stderr as fatal first.
$prevEAP = $ErrorActionPreference
$ErrorActionPreference = "Continue"
& $OscdimgPath -m -o -u2 -udfver102 "-bootdata:$bootData" -lCCCOMA_X64FRE_EN-GB_DV9 $extractDir $OutIso
$ErrorActionPreference = $prevEAP
if ($LASTEXITCODE -ne 0) {
    throw "oscdimg failed (exit $LASTEXITCODE) — check the output above."
}

$finalSizeGB = [math]::Round((Get-Item $OutIso).Length / 1GB, 2)
Remove-Item $extractDir -Recurse -Force

Write-Host ""
Write-Host "==> Done: $OutIso (${finalSizeGB}GB)" -ForegroundColor Green
Write-Host "==> Do NOT flash to physical media / use on real hardware yet — boot-test this in a VM first. See README.md's verification section." -ForegroundColor Yellow
