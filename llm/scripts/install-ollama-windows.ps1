#Requires -Version 5.1
<#
.SYNOPSIS
Installs Ollama on a Windows x64 PC after verifying the download, and saves
Ollama's code-signing publisher so verify-ollama-gemma4-windows.ps1 can check
the signer on every later run.

.DESCRIPTION
The Windows counterpart of install-ollama-macos.sh, written for an Intel Core
Ultra (Meteor Lake) laptop with built-in Intel Arc graphics:

  1. Checks    Windows 10/11 x64 (not ARM), free disk, which Ollama is
               installed now
  2. Download  OllamaSetup.exe from the latest GitHub release (or -Version),
               and its sha256sum.txt; the SHA-256 must match
  3. Verify    Authenticode signature valid (unchanged since signing, chains
               to a trusted root, timestamped) and signed by the pinned
               publisher (Ollama Inc.)
  4. Install   quits Ollama, runs the installer silently (per-user, no admin;
               it upgrades in place), re-checks the signatures of the
               installed programs, opens Ollama and waits for the server
  5. Pin       saves the publisher to %LOCALAPPDATA%\ollama-gemma4\publisher.txt

Windows has no notarization: the Authenticode signature is the independent
check. KNOWN_PUBLISHER is the signer of the official v0.40.21 release
("CN=Ollama Inc., O=Ollama Inc.", DigiCert EV code signing). A saved
publisher, OLLAMA_EXPECTED_PUBLISHER or -Publisher wins.

If the installed Ollama already meets MIN_OLLAMA it is left alone (use -Force
to reinstall); its signatures are still checked and its publisher saved.
Runs in the Windows PowerShell 5.1 that ships with Windows, or PowerShell 7;
uses only built-in tools (curl.exe, Get-FileHash, Get-AuthenticodeSignature).

Exit status: 0 installed or already fine, 1 a check failed, 2 bad usage.

Sources (github.com/ollama/ollama): release assets and sha256sum.txt from
.github/workflows/release.yaml; the installer from app/ollama.iss (Inno Setup,
AppId {44E83376-CE68-45EB-8FC1-393500EB558C}, per-user install to
%LOCALAPPDATA%\Programs\Ollama, adds it to the user PATH, starts
"ollama app.exe" when done).

.PARAMETER Version
Release to install, X.Y.Z (default: the latest GitHub release; REC_OLLAMA if
GitHub cannot be reached). Must be MIN_OLLAMA or later.

.PARAMETER Force
Install even if the installed Ollama meets the minimum.

.PARAMETER Publisher
Code-signing publisher (certificate common name) the download must be signed
by. Default: -Publisher, OLLAMA_EXPECTED_PUBLISHER, the saved one, then
KNOWN_PUBLISHER.

.PARAMETER InstallDir
Folder to install into (default: the installer's own,
%LOCALAPPDATA%\Programs\Ollama).

.PARAMETER Trace
Print every line as it runs, to see exactly where and why something failed.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File llm\scripts\install-ollama-windows.ps1

.EXAMPLE
powershell -ExecutionPolicy Bypass -File llm\scripts\install-ollama-windows.ps1 -Version 0.40.21 -Force
#>
param(
  [string]$Version = "",
  [switch]$Force,
  [string]$Publisher = "",
  [string]$InstallDir = "",
  [switch]$Trace,
  [switch]$Help
)

Set-StrictMode -Version 1
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest's progress bar slows it down a lot in 5.1
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

if ($Help) { Get-Help $PSCommandPath -Detailed; exit 0 }

# ---------------------------------------------------------------- settings --

$MIN_OLLAMA  = "0.40.0"    # ollama pull takes a runner (used to pull the GGUF build)
$REC_OLLAMA  = "0.40.21"   # the release tested with these scripts; fallback if "latest" cannot be resolved
$MIN_FREE_GB = 6           # 2 GB installer + about 2.5 GB installed, with headroom
$MIN_BUILD   = 10240       # MinVersion=10.0.10240 in app/ollama.iss
$APP_GUID    = "{44E83376-CE68-45EB-8FC1-393500EB558C}"   # AppId in app/ollama.iss
$APP_EXE     = "ollama app.exe"
# The publisher and certificate of the official v0.40.21 OllamaSetup.exe
# (SHA-256 613c3d71...db5cd2): every .exe and .dll in it is signed
# "CN=Ollama Inc., O=Ollama Inc." (DigiCert EV, valid 2026-02-12 to 2029-02-13).
$KNOWN_PUBLISHER  = "Ollama Inc."
$KNOWN_THUMBPRINT = "716CD3BC8C02361431A18F56F98C72DE88066103"
$PUBLISHER_FILE   = [IO.Path]::Combine($env:LOCALAPPDATA, "ollama-gemma4", "publisher.txt")

$ExpectedPublisher = $Publisher; $PublisherSrc = "-Publisher"
if (-not $ExpectedPublisher -and $env:OLLAMA_EXPECTED_PUBLISHER) {
  $ExpectedPublisher = $env:OLLAMA_EXPECTED_PUBLISHER; $PublisherSrc = "OLLAMA_EXPECTED_PUBLISHER"
}
if (-not $ExpectedPublisher -and (Test-Path -LiteralPath $PUBLISHER_FILE)) {
  $ExpectedPublisher = (Get-Content -LiteralPath $PUBLISHER_FILE -TotalCount 1).Trim(); $PublisherSrc = "saved in $PUBLISHER_FILE"
}
if (-not $ExpectedPublisher) { $ExpectedPublisher = $KNOWN_PUBLISHER; $PublisherSrc = "Ollama's known publisher" }

# Overridable for mirrors and testing.
$GH_DL     = if ($env:OLLAMA_GITHUB_DOWNLOAD) { $env:OLLAMA_GITHUB_DOWNLOAD } else { "https://github.com/ollama/ollama/releases/download" }
$GH_LATEST = if ($env:OLLAMA_GITHUB_LATEST) { $env:OLLAMA_GITHUB_LATEST } else { "https://github.com/ollama/ollama/releases/latest" }

# ------------------------------------------------------------------ output --

function Section([string]$t) { Write-Host ""; Write-Host "== $t ==" -ForegroundColor White }
function Pass([string]$m) { Write-Host "  [PASS] " -ForegroundColor Green -NoNewline; Write-Host $m }
function Info([string]$m) { Write-Host "  [INFO] " -ForegroundColor Cyan -NoNewline; Write-Host $m }
function Warn([string]$m, [string]$fix = "") {
  Write-Host "  [WARN] " -ForegroundColor Yellow -NoNewline; Write-Host $m
  if ($fix) { Write-Host "         fix: $fix" }
}
function Die([string]$m, [string]$fix = "") {
  Write-Host "  [FAIL] " -ForegroundColor Red -NoNewline; Write-Host $m
  if ($fix) { Write-Host "         fix: $fix" }
  exit 1
}

# ----------------------------------------------------------------- helpers --

function Get-Ver([string]$s) {
  $m = [regex]::Matches("$s", '\d+\.\d+\.\d+')
  if ($m.Count -gt 0) { return $m[$m.Count - 1].Value }
  return ""
}
function Test-VerGe([string]$a, [string]$b) { return ([version]$a -ge [version]$b) }

# Run a program and return its output as one string (stderr included) and its
# exit code. Windows PowerShell 5.1 turns redirected stderr into errors, which
# would stop the script, so errors are not fatal while it runs.
function Invoke-Native([string]$Exe, [string[]]$Arguments) {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try {
    $out = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
    $code = $LASTEXITCODE
  } catch {
    $out = "$_"; $code = 1
  } finally { $ErrorActionPreference = $old }
  return [pscustomobject]@{ Output = ($out -join "`n"); ExitCode = $code }
}

function Get-Sha256([string]$Path) { return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant() }

# Get-Signer PATH: the Authenticode verdict and signer of a file.
function Get-Signer([string]$Path) {
  $sig = Get-AuthenticodeSignature -FilePath $Path
  $cert = $sig.SignerCertificate
  $cn = ""; $org = ""; $thumb = ""; $subject = ""
  if ($cert) {
    $subject = $cert.Subject; $thumb = $cert.Thumbprint
    $cn = $cert.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
    if ($subject -match '(?:^|,\s*)O=(?:"([^"]*)"|([^,]*))') { $org = if ($Matches[1]) { $Matches[1] } else { $Matches[2] } }
  }
  return [pscustomobject]@{
    Status = "$($sig.Status)"; Message = "$($sig.StatusMessage)"
    CN = "$cn".Trim(); O = "$org".Trim(); Thumbprint = "$thumb"; Subject = $subject
    Timestamped = [bool]$sig.TimeStamperCertificate
  }
}

# Assert-Signed PATH LABEL: valid Authenticode signature, timestamped, by the
# expected publisher; dies otherwise.
function Assert-Signed([string]$Path, [string]$Label) {
  $s = Get-Signer $Path
  if ($s.Status -ne "Valid") {
    Die "$Label is not validly signed (Authenticode status: $($s.Status). $($s.Message))" "do not run it; download it again from github.com/ollama/ollama/releases"
  }
  if (-not $s.Timestamped) {
    Die "$Label has no trusted timestamp on its signature" "do not run it; download it again"
  }
  if ($s.CN -ne $ExpectedPublisher -or ($s.O -and $s.O -ne $ExpectedPublisher)) {
    Die "$Label is signed by '$($s.CN)' ($($s.Subject)), not '$ExpectedPublisher' ($PublisherSrc)" `
      "do not install it. If Ollama announced a new signer, check that first, then pass -Publisher '$($s.CN)'"
  }
  return $s
}

function Server-Url {
  $h = $env:OLLAMA_HOST
  if (-not $h) { $h = (Get-UserEnv "OLLAMA_HOST") }
  if (-not $h) { $h = "127.0.0.1:11434" }
  $h = $h -replace '^https?://', ''
  $h = $h -replace '^0\.0\.0\.0', '127.0.0.1' -replace '^\[::\]', '127.0.0.1'
  if ($h -notmatch ':\d+$') { $h = "${h}:11434" }
  return "http://$h"
}

# A variable from the user's (then the machine's) environment in the
# registry: the Ollama app reads these when it starts, so they can differ from
# this window's.
function Get-UserEnv([string]$Name) {
  foreach ($scope in 'User', 'Machine') {
    $v = [Environment]::GetEnvironmentVariable($Name, $scope)
    if ($v) { return $v }
  }
  return ""
}

function Get-InstalledOllama {
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_GUID}_is1"
  $r = [pscustomobject]@{ Dir = ""; Version = ""; Exe = "" }
  try {
    $p = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
    $r.Dir = "$($p.InstallLocation)".TrimEnd('\'); $r.Version = Get-Ver "$($p.DisplayVersion)"
  } catch { }
  if (-not $r.Dir) { $r.Dir = [IO.Path]::Combine($env:LOCALAPPDATA, "Programs", "Ollama") }
  $exe = Join-Path $r.Dir "ollama.exe"
  if (Test-Path -LiteralPath $exe) {
    $r.Exe = $exe
    if (-not $r.Version) { $r.Version = Get-Ver (Invoke-Native $exe @('--version')).Output }
  } else {
    $r.Dir = ""
  }
  return $r
}

function Save-Publisher([string]$Name) {
  $cur = ""
  if (Test-Path -LiteralPath $PUBLISHER_FILE) { $cur = (Get-Content -LiteralPath $PUBLISHER_FILE -TotalCount 1).Trim() }
  if ($cur -eq $Name) {
    Pass "Publisher '$Name' already saved in $PUBLISHER_FILE"
    return
  }
  New-Item -ItemType Directory -Force -Path (Split-Path -Parent $PUBLISHER_FILE) | Out-Null
  Set-Content -LiteralPath $PUBLISHER_FILE -Value $Name -Encoding ASCII
  Pass "Publisher '$Name' saved to $PUBLISHER_FILE"
  Info "verify-ollama-gemma4-windows.ps1 reads it; a change of signer will then fail"
}

function Wait-Server([string]$Url, [int]$Seconds) {
  for ($i = 0; $i -lt $Seconds; $i++) {
    try {
      $v = Invoke-RestMethod -Uri "$Url/api/version" -TimeoutSec 2 -UseBasicParsing
      if ($v.version) { return (Get-Ver $v.version) }
    } catch { }
    Start-Sleep -Seconds 1
  }
  return ""
}

# -------------------------------------------------------------- arguments --

if ($Trace) { Set-PSDebug -Trace 1 }

$VersionNote = ""
$Version = $Version -replace '^v', ''
if (-not $Version) {
  # /releases/latest redirects to /releases/tag/vX.Y.Z (pre-releases are skipped).
  $latestUrl = ""
  $tmpPage = [IO.Path]::GetTempFileName()
  $r = Invoke-Native "curl.exe" @('-fsSL', '--max-time', '20', '-o', $tmpPage, '-w', '%{url_effective}', $GH_LATEST)
  Remove-Item -LiteralPath $tmpPage -Force -ErrorAction SilentlyContinue
  if ($r.ExitCode -eq 0) { $latestUrl = $r.Output.Trim() }
  $latest = ($latestUrl -split '/')[-1] -replace '^v', ''
  if ($latest -match '^\d+\.\d+\.\d+$') {
    $Version = $latest; $VersionNote = "latest release from $GH_LATEST"
  } else {
    $Version = $REC_OLLAMA; $VersionNote = "could not read the latest release from GitHub; using the tested $REC_OLLAMA"
  }
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { Write-Host "Invalid version: $Version"; exit 2 }
if (-not (Test-VerGe $Version $MIN_OLLAMA)) {
  Write-Host "Version $Version is below the minimum $MIN_OLLAMA for this setup."; exit 2
}
if ($env:OS -ne "Windows_NT" -and -not $env:OLLAMA_INSTALL_TEST) { Write-Host "This script is for Windows."; exit 2 }

$TMP = Join-Path ([IO.Path]::GetTempPath()) ("install-ollama." + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $TMP | Out-Null
$exitCode = 0
try {

Write-Host ("Install Ollama $Version for Windows (" + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ")") -ForegroundColor White

# ------------------------------------------------------------- 1. Checks --

Section "1. Checks"
if ($VersionNote) { Info "Version ${Version}: $VersionNote" }
$os = Get-CimInstance Win32_OperatingSystem
$build = [int]$os.BuildNumber
if ($build -lt $MIN_BUILD) { Die "$($os.Caption) (build $build) is older than Ollama supports (Windows 10, build $MIN_BUILD)" "update Windows" }
Pass "$($os.Caption) (build $build)"

$arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
if ($arch -ne "AMD64") { Die "This PC is $arch; this setup is for x64 PCs (Intel Core Ultra)" }
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim()
Pass "x64 processor: $cpu"

foreach ($t in 'curl.exe') {
  if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { Die "Missing built-in tool: $t" "it ships with Windows 10 1803 and later; update Windows" }
}
if (-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)) {
  Die "Get-AuthenticodeSignature is not available in this PowerShell" "run this in Windows PowerShell or PowerShell 7 on Windows"
}

$target = if ($InstallDir) { $InstallDir } else { [IO.Path]::Combine($env:LOCALAPPDATA, "Programs", "Ollama") }
$drive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($target))
$freeGb = [math]::Floor((New-Object IO.DriveInfo $drive).AvailableFreeSpace / 1GB)
$tmpDrive = [IO.Path]::GetPathRoot($TMP)
$tmpFree = [math]::Floor((New-Object IO.DriveInfo $tmpDrive).AvailableFreeSpace / 1GB)
if ($freeGb -lt $MIN_FREE_GB -or $tmpFree -lt 3) {
  Die "Not enough free disk: $freeGb GB free on $drive, $tmpFree GB on $tmpDrive (about $MIN_FREE_GB GB needed)" "free up space"
}

$inst = Get-InstalledOllama
if ($inst.Dir) {
  Info "Installed now: Ollama $(if ($inst.Version) { $inst.Version } else { '(version unknown)' }) in $($inst.Dir)"
} else {
  Info "Ollama is not installed for this user"
  $other = Get-Command ollama -ErrorAction SilentlyContinue
  if ($other) { Info "Another ollama is on PATH: $($other.Source) (not from the Ollama installer; left alone)" }
}
Info "Expected publisher: $ExpectedPublisher ($PublisherSrc)"

if ($inst.Version -and (Test-VerGe $inst.Version $MIN_OLLAMA) -and -not $Force) {
  Pass "Ollama $($inst.Version) meets the minimum ${MIN_OLLAMA}: not reinstalling (use -Force to install $Version)"
  Section "Pin the installed app's publisher"
  $s = Assert-Signed (Join-Path $inst.Dir $APP_EXE) "Installed $APP_EXE"
  [void](Assert-Signed $inst.Exe "Installed ollama.exe")
  Pass "Installed programs are intact and validly signed by $($s.CN)"
  Save-Publisher $s.CN
  if (-not (Test-VerGe $inst.Version $Version)) { Info "Newer: $Version. Run with -Force to install it" }
  Write-Host ""
  Write-Host "Done. Next: powershell -ExecutionPolicy Bypass -File llm\scripts\verify-ollama-gemma4-windows.ps1 -Pull"
  return
}

# ----------------------------------------------------------- 2. Download --

Section "2. Download Ollama $Version"
$setup = Join-Path $TMP "OllamaSetup.exe"
Info "From $GH_DL/v$Version/"
& curl.exe -fL --progress-bar --max-time 3600 -o $setup "$GH_DL/v$Version/OllamaSetup.exe"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $setup)) {
  Die "Download of OllamaSetup.exe failed" "check the version exists on github.com/ollama/ollama/releases"
}
$r = Invoke-Native "curl.exe" @('-fsSL', '--max-time', '60', "$GH_DL/v$Version/sha256sum.txt")
if ($r.ExitCode -ne 0) { Die "Could not download sha256sum.txt for v$Version" }
$want = ""
foreach ($line in ($r.Output -split "`r?`n")) {
  $f = $line.Trim() -split '\s+'
  if ($f.Count -ge 2 -and $f[1] -match '(^|/)OllamaSetup\.exe$') { $want = $f[0].ToLowerInvariant(); break }
}
if (-not $want) { Die "sha256sum.txt for v$Version does not list OllamaSetup.exe" }
$h = Get-Sha256 $setup
if ($h -ne $want) { Die "SHA-256 of the download ($h) does not match sha256sum.txt ($want)" "download again" }
Pass "SHA-256 matches the v$Version sha256sum.txt ($h)"
Info "Both came from GitHub; the Authenticode signature below is the independent check"

# ------------------------------------------------------------- 3. Verify --

Section "3. Verify the installer"
$s = Assert-Signed $setup "OllamaSetup.exe"
Pass "Signature valid and timestamped, signed by $($s.CN) ($PublisherSrc)"
if ($s.Thumbprint -eq $KNOWN_THUMBPRINT) {
  Pass "Same signing certificate as the v0.40.21 release ($KNOWN_THUMBPRINT)"
} else {
  Info "Signing certificate $($s.Thumbprint) differs from the one on v0.40.21 (normal after a renewal; the publisher matches)"
}
$fileVer = Get-Ver (Get-Item -LiteralPath $setup).VersionInfo.ProductVersion
if ($fileVer -and $fileVer -ne $Version) { Die "The installer says version $fileVer, not $Version" }
if ($fileVer) { Pass "Installer version $fileVer" }

# ------------------------------------------------------------ 4. Install --

Section "4. Install"
foreach ($n in 'ollama app', 'ollama', 'llama-server') {
  $procs = Get-Process -Name $n -ErrorAction SilentlyContinue
  if ($procs) { Info "Quitting $n"; $procs | Stop-Process -Force -ErrorAction SilentlyContinue }
}
Start-Sleep -Seconds 2
$log = Join-Path $TMP "setup.log"
$setupArgs = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', "/LOG=`"$log`"")
if ($InstallDir) { $setupArgs += "/DIR=`"$InstallDir`"" }
Info "Running OllamaSetup.exe silently (per-user, no admin needed; this takes a minute or two)"
$p = Start-Process -FilePath $setup -ArgumentList $setupArgs -Wait -PassThru
if ($p.ExitCode -ne 0) {
  $keep = Join-Path ([IO.Path]::GetTempPath()) "ollama-setup-$Version.log"
  if (Test-Path -LiteralPath $log) { Copy-Item -LiteralPath $log -Destination $keep -Force }
  Die "OllamaSetup.exe failed (exit code $($p.ExitCode); 2 or 5 = cancelled, 7 = preparing failed, 8 = restart needed)" `
    "read the setup log: $keep"
}
$inst = Get-InstalledOllama
if (-not $inst.Dir) { Die "The installer finished, but ollama.exe is not where its uninstall entry points" "read the setup log, or run OllamaSetup.exe by hand" }
[void](Assert-Signed (Join-Path $inst.Dir $APP_EXE) "Installed $APP_EXE")
[void](Assert-Signed $inst.Exe "Installed ollama.exe")
Pass "Installed programs validly signed by $ExpectedPublisher"
if ($inst.Version -ne $Version) { Die "Installed version is $($inst.Version), not $Version" }
Pass "Installed Ollama $Version to $($inst.Dir)"
Info "The installer added $($inst.Dir) to your user PATH: open a new terminal to use 'ollama'"

$url = Server-Url
$srv = Wait-Server $url 20
if (-not $srv) {
  Info "Starting $APP_EXE"
  Start-Process -FilePath (Join-Path $inst.Dir $APP_EXE)
  $srv = Wait-Server $url 40
}
if ($srv -eq $Version) {
  Pass "Server answering at $url with version $srv"
} elseif ($srv) {
  Warn "Server at $url reports $srv, not $Version" "quit Ollama from the system tray icon and open it again, or stop other 'ollama serve' processes"
} else {
  Warn "Server did not answer at $url within a minute" "open Ollama from the Start menu, then run the verify script"
}

# --------------------------------------------------------------- 5. Pin --

Section "5. Pin the publisher"
Save-Publisher $ExpectedPublisher
Write-Host ""
Write-Host "Done. Next: powershell -ExecutionPolicy Bypass -File llm\scripts\verify-ollama-gemma4-windows.ps1 -Pull"

} finally {
  if ($Trace) { Set-PSDebug -Off }
  Remove-Item -LiteralPath $TMP -Recurse -Force -ErrorAction SilentlyContinue
}
exit $exitCode
