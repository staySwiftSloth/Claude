#Requires -Version 5.1
<#
.SYNOPSIS
Checks that a Windows PC (Intel Core Ultra with built-in Arc graphics) is ready
to run Gemma 4 in Ollama, verifies where Ollama and the model came from, and
can pull and test the model.

.DESCRIPTION
The Windows counterpart of verify-ollama-gemma4-macos.sh. It only reads by
default: -Pull downloads the model and -Test loads it.

  1. System   Windows x64, CPU, RAM and the GPU memory it can share, the
              Intel Arc driver and the Vulkan loader, power, model folder
              and its free disk
  2. Tools    curl.exe, Get-AuthenticodeSignature, the ollama command
  3. Ollama   installed by Ollama's installer, every .exe and .dll validly
              signed (Authenticode) by the pinned publisher, version, the
              Vulkan engine present and not switched off
  4. Server   answering, not exposed to the network, and the GPU it found
              (from server.log: Vulkan on the Intel Arc iGPU, or CPU only)
  5. Model    pulled (or -Pull: downloads the GGUF build, runner llamacpp),
              family and engine, compared with the Ollama registry, every
              file re-hashed against its SHA-256 name
  6. Test     (-Test) generates 64 tokens: speed, share on the GPU, engine

Windows has no notarization and no MLX: the signature check is Authenticode
(publisher pinned by install-ollama-windows.ps1, default "Ollama Inc."), and
Gemma 4 runs as a GGUF build on llama.cpp, on the Arc iGPU through Vulkan.
The Arc iGPU shares system memory: Windows lets it use about half the RAM
(16 GB of 32), which limits the model sizes that fit on the GPU.

-VerifyFile checks a downloaded OllamaSetup.exe or ollama-windows-amd64.zip
before installing: SHA-256 against the release's sha256sum.txt, then the
Authenticode signature of the installer (or of every .exe and .dll in the zip).

Exit status: 0 no failures, 1 at least one FAIL, 2 bad usage.

.PARAMETER Model
Model to check (default gemma4:e4b). Others: gemma4:e2b, gemma4:12b,
gemma4:26b, gemma4:31b and the -it-qat tags.

.PARAMETER Pull
Download the model (GGUF build) if it is missing.

.PARAMETER Test
Load the model and generate a short answer.

.PARAMETER Quick
Skip re-hashing the model files and check only Ollama's two programs'
signatures.

.PARAMETER VerifyFile
Check a downloaded release file instead of the PC.

.PARAMETER Release
Release tag to check -VerifyFile against, vX.Y.Z (default: the installed
Ollama's version, else the latest release).

.PARAMETER Publisher
Expected code-signing publisher (default: OLLAMA_EXPECTED_PUBLISHER, the one
the installer saved, then "Ollama Inc.").

.PARAMETER Offline
Make no internet requests (no registry or release comparison).

.PARAMETER Trace
Print every line as it runs.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File llm\scripts\verify-ollama-gemma4-windows.ps1 -Pull -Test

.EXAMPLE
powershell -ExecutionPolicy Bypass -File llm\scripts\verify-ollama-gemma4-windows.ps1 -VerifyFile $HOME\Downloads\OllamaSetup.exe
#>
param(
  [string]$Model = "",
  [switch]$Pull,
  [switch]$Test,
  [switch]$Quick,
  [string]$VerifyFile = "",
  [string]$Release = "",
  [string]$Publisher = "",
  [switch]$Offline,
  [switch]$Trace,
  [switch]$Help
)

Set-StrictMode -Version 1
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

if ($Help) { Get-Help $PSCommandPath -Detailed; exit 0 }

# ---------------------------------------------------------------- settings --

$MIN_OLLAMA       = "0.40.0"    # pull takes a runner; Gemma 4 manifest lists
$REC_OLLAMA       = "0.40.21"   # the release these scripts were tested with
$DEFAULT_MODEL    = "gemma4:e4b"
$PULL_RUNNER      = "llamacpp"  # the GGUF build (llama.cpp engine; runs on Vulkan, CUDA or CPU)
$DISK_HEADROOM_GB = 5
$SLOW_TOKS        = 5           # tokens/s below which the test warns (E4B on the Arc iGPU does well above this)
$GPU_OVERHEAD_GB  = 1.5         # context cache and buffers on top of the weights
$DRIVER_AGE_DAYS  = 365         # warn when the graphics driver is older than this
$KNOWN_PUBLISHER  = "Ollama Inc."
$APP_GUID         = "{44E83376-CE68-45EB-8FC1-393500EB558C}"
$APP_EXE          = "ollama app.exe"
$LOCALAPP         = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { [IO.Path]::Combine($HOME, 'AppData', 'Local') }
$PUBLISHER_FILE   = [IO.Path]::Combine($LOCALAPP, 'ollama-gemma4', 'publisher.txt')
$SERVER_LOG       = [IO.Path]::Combine($LOCALAPP, 'Ollama', 'server.log')
$REGISTRY  = if ($env:OLLAMA_REGISTRY_URL) { $env:OLLAMA_REGISTRY_URL } else { "https://registry.ollama.ai" }
$GH_DL     = if ($env:OLLAMA_GITHUB_DOWNLOAD) { $env:OLLAMA_GITHUB_DOWNLOAD } else { "https://github.com/ollama/ollama/releases/download" }
$GH_LATEST = if ($env:OLLAMA_GITHUB_LATEST) { $env:OLLAMA_GITHUB_LATEST } else { "https://github.com/ollama/ollama/releases/latest" }

$ExpectedPublisher = $Publisher; $PublisherSrc = "-Publisher"
if (-not $ExpectedPublisher -and $env:OLLAMA_EXPECTED_PUBLISHER) {
  $ExpectedPublisher = $env:OLLAMA_EXPECTED_PUBLISHER; $PublisherSrc = "OLLAMA_EXPECTED_PUBLISHER"
}
if (-not $ExpectedPublisher -and (Test-Path -LiteralPath $PUBLISHER_FILE)) {
  $ExpectedPublisher = (Get-Content -LiteralPath $PUBLISHER_FILE -TotalCount 1).Trim(); $PublisherSrc = "saved by the installer"
}
if (-not $ExpectedPublisher) { $ExpectedPublisher = $KNOWN_PUBLISHER; $PublisherSrc = "Ollama's known publisher" }

# ------------------------------------------------------------------ output --

$script:NPass = 0; $script:NWarn = 0; $script:NFail = 0
function Section([string]$t) { Write-Host ""; Write-Host "== $t ==" -ForegroundColor White }
function Pass([string]$m) { $script:NPass++; Write-Host "  [PASS] " -ForegroundColor Green -NoNewline; Write-Host $m }
function Info([string]$m) { Write-Host "  [INFO] " -ForegroundColor Cyan -NoNewline; Write-Host $m }
function Warn([string]$m, [string]$fix = "") {
  $script:NWarn++; Write-Host "  [WARN] " -ForegroundColor Yellow -NoNewline; Write-Host $m
  if ($fix) { Write-Host "         fix: $fix" }
}
function Fail([string]$m, [string]$fix = "") {
  $script:NFail++; Write-Host "  [FAIL] " -ForegroundColor Red -NoNewline; Write-Host $m
  if ($fix) { Write-Host "         fix: $fix" }
}

# ----------------------------------------------------------------- helpers --

function Get-Ver([string]$s) {
  $m = [regex]::Matches("$s", '\d+\.\d+\.\d+')
  if ($m.Count -gt 0) { return $m[$m.Count - 1].Value }
  return ""
}
function Test-VerGe([string]$a, [string]$b) { return ([version]$a -ge [version]$b) }
function Gb([double]$bytes) { return ("{0:N1}" -f ($bytes / 1GB)) }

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

function Get-UserEnv([string]$Name) {
  $v = [Environment]::GetEnvironmentVariable($Name, 'Process')
  if ($v) { return $v }
  foreach ($scope in 'User', 'Machine') {
    try { $v = [Environment]::GetEnvironmentVariable($Name, $scope) } catch { $v = "" }
    if ($v) { return $v }
  }
  return ""
}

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

# Test-Signed PATH: "" when the file is validly signed, timestamped, by the
# expected publisher; otherwise the reason.
function Test-Signed([string]$Path) {
  $s = Get-Signer $Path
  if ($s.Status -ne "Valid") { return "Authenticode status $($s.Status): $($s.Message)" }
  if (-not $s.Timestamped) { return "signature has no trusted timestamp" }
  if ($s.CN -ne $ExpectedPublisher -or ($s.O -and $s.O -ne $ExpectedPublisher)) {
    return "signed by '$($s.CN)' ($($s.Subject)), not '$ExpectedPublisher'"
  }
  return ""
}

# Check-Signatures LABEL FILES: every file must pass Test-Signed.
function Check-Signatures([string]$Label, [object[]]$Files, [string]$Fix) {
  $bad = @()
  foreach ($f in $Files) {
    $why = Test-Signed $f.FullName
    if ($why) { $bad += "$($f.Name): $why" }
  }
  if ($bad.Count -gt 0) {
    Fail "$($bad.Count) of $($Files.Count) $Label failed the signature check:" $Fix
    foreach ($b in ($bad | Select-Object -First 8)) { Write-Host "         $b" }
    return $false
  }
  Pass "All $($Files.Count) $Label validly signed and timestamped by $ExpectedPublisher ($PublisherSrc)"
  return $true
}

function Get-LatestRelease {
  $tmp = [IO.Path]::GetTempFileName()
  $r = Invoke-Native "curl.exe" @('-fsSL', '--max-time', '20', '-o', $tmp, '-w', '%{url_effective}', $GH_LATEST)
  Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
  if ($r.ExitCode -ne 0) { return "" }
  $v = ($r.Output.Trim() -split '/')[-1] -replace '^v', ''
  if ($v -match '^\d+\.\d+\.\d+$') { return $v }
  return ""
}

function Get-Json([string]$Path, [int]$Timeout = 10) {
  return Invoke-RestMethod -Uri "$script:URL$Path" -TimeoutSec $Timeout -UseBasicParsing
}
function Post-Json([string]$Path, [hashtable]$Body, [int]$Timeout = 30) {
  $json = $Body | ConvertTo-Json -Depth 5 -Compress
  return Invoke-RestMethod -Uri "$script:URL$Path" -Method Post -Body ([Text.Encoding]::UTF8.GetBytes($json)) `
    -ContentType 'application/json' -TimeoutSec $Timeout -UseBasicParsing
}

# The error text in an HTTP error reply from Ollama ({"error": "..."}).
function Get-HttpError($err) {
  $msg = ""
  try { if ($err.ErrorDetails -and $err.ErrorDetails.Message) { $msg = ($err.ErrorDetails.Message | ConvertFrom-Json).error } } catch { }
  if (-not $msg) { $msg = $err.Exception.Message }
  return "$msg"
}

# ------------------------------------------------------------------ model --

function Set-Model([string]$m) {
  $script:MODEL = $m
  $name = $m; $tag = "latest"
  $slash = $m.LastIndexOf('/'); $colon = $m.LastIndexOf(':')
  if ($colon -gt $slash) { $name = $m.Substring(0, $colon); $tag = $m.Substring($colon + 1) }
  $script:NS = "library"; $script:MNAME = $name
  if ($name.Contains('/')) { $script:NS = $name.Substring(0, $name.LastIndexOf('/')); $script:MNAME = $name.Substring($name.LastIndexOf('/') + 1) }
  $script:TAG = $tag
  $script:FULL = "${name}:$tag"
  $script:BASE = if ($tag -eq "latest") { $name } else { $script:FULL }
  # GGUF download GB, minimum RAM, recommended RAM; from ollama.com/library/gemma4/tags.
  $sizes = switch -Regex ($tag) {
    '^e2b'           { 5, 8, 16; break }
    '^(e4b|latest)'  { 7, 12, 16; break }
    '^12b'           { 8, 16, 24; break }
    '^26b'           { 17, 24, 32; break }
    '^31b'           { 20, 32, 48; break }
    default          { 7, 12, 16 }
  }
  $script:MODEL_GB = $sizes[0]; $script:MIN_RAM_GB = $sizes[1]; $script:REC_RAM_GB = $sizes[2]
  $script:SMALLER = if ($tag -match '^(26b|31b)') { "gemma4:12b-it-qat (7.2 GB) or gemma4:e4b (6.6 GB)" } elseif ($tag -match '^12b') { "gemma4:e4b" } else { "gemma4:e2b" }
}

function Pull-Cmd { return "ollama pull --runner $PULL_RUNNER $script:MODEL" }

function Find-Manifest {
  foreach ($d in 'manifests-v2\ollama.com', 'manifests-v2\registry.ollama.ai', 'manifests\registry.ollama.ai', 'manifests\ollama.com') {
    $p = [IO.Path]::Combine([string[]](@($script:MODELS_DIR) + ($d -split '\\') + ($script:NS -split '/') + @($script:MNAME, $script:TAG)))
    if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
  }
  return ""
}

function Fetch-Registry {
  $script:REG = ""; $script:REG_RUNNERS = @()
  if ($Offline) { return }
  $out = Join-Path $script:TMP "registry-manifest.json"
  $uri = "$REGISTRY/v2/$($script:NS)/$($script:MNAME)/manifests/$($script:TAG)"
  foreach ($accept in "application/vnd.ollama.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json",
                      "application/vnd.docker.distribution.manifest.v2+json") {
    try {
      Invoke-WebRequest -Uri $uri -Headers @{ Accept = $accept } -OutFile $out -TimeoutSec 20 -UseBasicParsing
      $script:REG = $out; break
    } catch { }
  }
  if ($script:REG) {
    $txt = [IO.File]::ReadAllText($script:REG)
    $script:REG_RUNNERS = @([regex]::Matches($txt, '"runner"\s*:\s*"([A-Za-z_.-]+)"') | ForEach-Object { $_.Groups[1].Value.ToLowerInvariant() } | Sort-Object -Unique)
  }
}

function Test-GgufRunner([string]$r) { return ($r -in @('llamacpp', 'llama.cpp', 'llama-cpp', 'llama_cpp', 'ggml')) }

function Pull-Room {
  $need = $script:MODEL_GB + $DISK_HEADROOM_GB
  if ($script:REG -and $script:REG_RUNNERS.Count -eq 0) {
    $txt = [IO.File]::ReadAllText($script:REG)
    $sum = 0.0
    foreach ($m in [regex]::Matches($txt, '"size"\s*:\s*(\d+)')) { $sum += [double]$m.Groups[1].Value }
    if ($sum -gt 1GB) { $need = [math]::Floor($sum / 1GB) + 1 + $DISK_HEADROOM_GB }
  }
  $script:NEED_GB = $need
  if ($null -ne $script:FREE_GB -and $script:FREE_GB -lt $need) {
    Fail "Not enough free disk to pull it: $($script:FREE_GB) GB free, about $need GB needed" "free up space, or set OLLAMA_MODELS to a folder on a bigger drive"
    return $false
  }
  return $true
}

# Pull-Model: streams /api/pull with runner llamacpp, so only the GGUF build
# is downloaded. Ollama checks every file's SHA-256 as it arrives and deletes
# one that does not match (server/images.go verifyBlob).
function Pull-Model {
  if (-not $script:SERVER_UP) { Fail "Cannot pull: the Ollama server is not running" "open Ollama from the Start menu, then run this again"; return $false }
  Info "Pulling $($script:MODEL) (GGUF build only, runner $PULL_RUNNER); same as: $(Pull-Cmd)"
  Info "Ollama checks the SHA-256 of every file as it downloads; this script re-checks them afterwards"
  Add-Type -AssemblyName System.Net.Http
  $client = New-Object System.Net.Http.HttpClient
  $client.Timeout = [TimeSpan]::FromHours(12)
  $json = @{ model = $script:MODEL; runner = $PULL_RUNNER; stream = $true } | ConvertTo-Json -Compress
  $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::Post), "$($script:URL)/api/pull"
  $req.Content = New-Object System.Net.Http.StringContent ($json, [Text.Encoding]::UTF8, "application/json")
  $err = ""; $ok = $false; $lastStatus = ""; $step = @{}
  try {
    $resp = $client.SendAsync($req, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
    $reader = New-Object IO.StreamReader ($resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult())
    while ($null -ne ($line = $reader.ReadLine())) {
      if (-not $line.Trim()) { continue }
      try { $ev = $line | ConvertFrom-Json } catch { $err = $line; continue }
      if ($ev.PSObject.Properties['error'] -and $ev.error) { $err = "$($ev.error)"; break }
      $st = "$($ev.status)"
      if ($st -eq 'success') { $ok = $true; continue }
      $total = 0.0; $done = 0.0
      if ($ev.PSObject.Properties['total'] -and $ev.total) { $total = [double]$ev.total }
      if ($ev.PSObject.Properties['completed'] -and $ev.completed) { $done = [double]$ev.completed }
      if ($total -gt 50MB) {
        $tenth = [math]::Floor(10 * $done / $total)
        if (-not $step.ContainsKey($st) -or $step[$st] -ne $tenth) {
          $step[$st] = $tenth
          Write-Host ("         {0} ({1} GB) {2,3}%" -f $st, (Gb $total), (10 * $tenth))
        }
      } elseif ($st -ne $lastStatus -and $st -notmatch '^pulling [0-9a-f]{12}') {
        Write-Host "         $st"
      }
      $lastStatus = $st
    }
    if (-not $ok -and -not $err -and -not $resp.IsSuccessStatusCode) { $err = "HTTP $([int]$resp.StatusCode)" }
  } catch {
    $err = "$($_.Exception.Message)"
  } finally { $client.Dispose() }

  if ($ok -and -not $err) { Pass "Pulled $($script:MODEL) (GGUF build)"; return $true }
  if (-not $err) { $err = "the download stopped before Ollama reported success" }
  $tags = "ollama.com/library/$($script:MNAME)/tags"
  switch -Regex ($err) {
    'no compatible manifest' { Fail "The registry has no GGUF build of $($script:FULL) that this Ollama can use (`"$err`")" "use a tag without -mlx (see $tags), such as $DEFAULT_MODEL"; break }
    'requires MLX|MLX runtime' { Fail "$($script:FULL) is an MLX-only build, which runs only on Apple silicon Macs" "use a GGUF tag (no -mlx), such as $DEFAULT_MODEL"; break }
    'digest mismatch' { Fail "A downloaded file did not match its SHA-256 (digest mismatch); Ollama deleted it" "run this again; if it repeats, check your network, VPN or proxy for something that alters downloads"; break }
    'requires ollama version|newer version' { Fail "This model needs a newer Ollama than $($script:OLL_VER)" "llm\scripts\install-ollama-windows.ps1 -Force"; break }
    'file does not exist|not found' { Fail "The registry has no tag $($script:FULL) ($err)" "check the name on $tags"; break }
    'runner' { Fail "Pull refused for runner ${PULL_RUNNER}: $err" "this tag may offer only an MLX build; use a GGUF tag such as $DEFAULT_MODEL"; break }
    default { Fail "Pull of $($script:MODEL) failed: $err" "run this again: the pull resumes where it stopped" }
  }
  return $false
}

function Read-Entry {
  $script:ENTRY = $null; $script:PULLED_RUNNER = ""; $script:ALL_RUNNERS = @()
  if (-not $script:SERVER_UP) { return }
  try { $tags = Get-Json "/api/tags" } catch { return }
  $ms = @($tags.models | Where-Object { $_.name -eq $script:FULL -or $_.model -eq $script:FULL -or $_.name -eq $script:BASE -or $_.model -eq $script:BASE })
  if ($ms.Count -eq 0) { return }
  $rn = { param($x) if ($x.details -and $x.details.PSObject.Properties['runner']) { "$($x.details.runner)".ToLowerInvariant() } else { "" } }
  $pick = $ms | Where-Object { Test-GgufRunner (& $rn $_) } | Select-Object -First 1
  if (-not $pick) { $pick = $ms[0] }
  $script:ENTRY = $pick
  $script:PULLED_RUNNER = & $rn $pick
  $script:ALL_RUNNERS = @($ms | ForEach-Object { & $rn $_ } | Where-Object { $_ })
}

function Probe-Engine {
  $script:ENGINE = $script:PULLED_RUNNER; $script:AVAIL = @()
  $sel = ""
  if ($script:SERVER_UP) {
    try {
      $show = Post-Json "/api/show" @{ model = $script:FULL } 10
      if ($show.PSObject.Properties['manifests']) {
        $script:AVAIL = @($show.manifests | ForEach-Object { "$($_.runner)".ToLowerInvariant() } | Where-Object { $_ })
        $s = $show.manifests | Where-Object { $_.selected } | Select-Object -First 1
        if ($s) { $sel = "$($s.runner)".ToLowerInvariant() }
      }
    } catch { }
  }
  if (-not $script:ENGINE) { $script:ENGINE = $sel }
  if (-not $script:ENGINE -and $script:ENTRY -and $script:ENTRY.details) {
    switch ("$($script:ENTRY.details.format)".ToLowerInvariant()) {
      'gguf' { $script:ENGINE = 'gguf' }
      'safetensors' { $script:ENGINE = 'mlx' }
    }
  }
}

# Check-Engine STRICT: the stored copy should be the GGUF build; the MLX build
# cannot run on Windows. STRICT (right after a pull) makes that a failure.
function Check-Engine([bool]$Strict) {
  if ($script:AVAIL.Count -gt 0) { Info "Engine variants this tag offers: $($script:AVAIL -join ', ')" }
  $e = $script:ENGINE
  if (-not $e) { Info "Engine not reported by this Ollama; -Test shows it once the model is loaded"; return }
  if ((Test-GgufRunner $e) -or $e -eq 'gguf') {
    Pass "You have the GGUF build: Ollama runs it on llama.cpp (Vulkan on the Intel Arc GPU, or CUDA on an NVIDIA one)"
    return
  }
  $msg = "You have the $e build, which does not run on Windows (MLX is for Apple silicon)"
  $fix = "ollama rm $($script:MODEL); then $(Pull-Cmd), or use a GGUF tag such as $DEFAULT_MODEL"
  if ($Strict) { Fail $msg $fix } else { Warn $msg $fix }
}

# Verify-Blobs MANIFEST: re-hash every content-addressed file the manifest
# leads to (list -> child manifest -> config and weights).
function Verify-Blobs([string]$Manifest) {
  $queue = New-Object System.Collections.Queue
  $seen = @{}
  $ok = 0; $bad = @(); $missing = @(); $absent = 0; $bytes = 0.0; $n = 0
  $enqueue = {
    param($path)
    $txt = [IO.File]::ReadAllText($path)
    $kind = if ($txt -match '"manifests"\s*:') { 'c' } else { 'l' }
    foreach ($m in [regex]::Matches($txt, 'sha256:([0-9a-f]{64})')) { $queue.Enqueue(@($kind, $m.Groups[1].Value)) }
  }
  & $enqueue $Manifest
  $blobs = Join-Path $script:MODELS_DIR "blobs"
  while ($queue.Count -gt 0) {
    $item = $queue.Dequeue(); $kind = $item[0]; $d = $item[1]
    if ($seen.ContainsKey($d)) { continue }
    $seen[$d] = $true
    $blob = Join-Path $blobs "sha256-$d"
    if (-not (Test-Path -LiteralPath $blob -PathType Leaf)) {
      if ($kind -eq 'c') { $absent++ } else { $missing += "sha256-$($d.Substring(0,12))" }
      continue
    }
    $size = (Get-Item -LiteralPath $blob).Length
    if ($Quick) {
      $ok++; $bytes += $size
    } else {
      if ($size -gt 100MB) { Write-Host "         hashing sha256-$($d.Substring(0,12))... ($(Gb $size) GB)" }
      if ((Get-Sha256 $blob) -eq $d) { $ok++; $bytes += $size } else { $bad += "sha256-$($d.Substring(0,12))" }
      $n++
      if ($n % 250 -eq 0) { Write-Host "         ...$n files hashed" }
    }
    if ($size -lt 1MB) {
      $fs = [IO.File]::OpenRead($blob)
      try { $first = $fs.ReadByte() } finally { $fs.Close() }
      if ($first -eq 123 -and ([IO.File]::ReadAllText($blob) -match '"schemaVersion"')) { & $enqueue $blob }
    }
  }
  if ($bad.Count -gt 0) {
    Fail "$($bad.Count) model file(s) do not match their SHA-256 name: $($bad -join ' ')" "ollama rm $($script:MODEL); then $(Pull-Cmd)"
  } elseif ($missing.Count -gt 0) {
    Fail "$($missing.Count) file(s) the manifest lists are missing, so the download is incomplete: $($missing -join ' ')" "$(Pull-Cmd)   (it resumes where it stopped)"
  } elseif ($ok -eq 0) {
    Fail "None of the model's files were found in $blobs" (Pull-Cmd)
  } elseif ($Quick) {
    Pass "All $ok model files present ($(Gb $bytes) GB); hashing skipped (-Quick)"
  } else {
    Pass "All $ok model files re-hashed ($(Gb $bytes) GB): each matches its SHA-256 name"
  }
  if ($absent -gt 0 -and $bad.Count -eq 0 -and $missing.Count -eq 0) {
    Info "$absent other engine variant(s) named by the manifest list are not stored here (normal: a pull downloads only one)"
  }
}

function Compare-Registry([string]$Manifest) {
  if ($Offline) { Info "Registry comparison skipped (-Offline)"; return }
  $d1 = ""; $d2 = ""
  if ($script:ENTRY) { $d1 = "$($script:ENTRY.digest)" -replace '^sha256:', '' }
  if ($Manifest) { $d2 = Get-Sha256 $Manifest }
  $shown = if ($d1) { $d1 } else { $d2 }
  if (-not $shown) { Warn "Could not read the local model ID, so it was not compared with the registry"; return }
  if (-not $script:REG) { Info "Could not reach the Ollama registry to compare digests"; return }
  $r1 = Get-Sha256 $script:REG
  $txt = [IO.File]::ReadAllText($script:REG)
  $matched = ($d1 -and ($d1 -eq $r1 -or $txt.Contains($d1))) -or ($d2 -and ($d2 -eq $r1 -or $txt.Contains($d2)))
  $id = $shown.Substring(0, [math]::Min(12, $shown.Length))
  if ($matched) {
    Pass "Matches the Ollama registry's current $($script:FULL) (ID $id)"
  } else {
    Warn "Local copy (ID $id) differs from the registry's current $($script:FULL) (the tag may have been updated since you pulled)" (Pull-Cmd)
  }
}

function Report-Model([string]$Manifest, [bool]$Strict) {
  $e = $script:ENTRY
  if ($e) {
    $t = $e.details
    Pass ("Pulled: {0}, {1} GB, {2} parameters, {3}, format {4}" -f $e.name, (Gb $e.size), $t.parameter_size, $t.quantization_level, $t.format)
    if ($script:MNAME -like 'gemma4*') {
      if ("$($t.family)" -like 'gemma4*') { Pass "Model family reported by Ollama: $($t.family)" }
      else { Warn "Ollama reports family '$($t.family)', not gemma4" "check that $($script:MODEL) is the model you meant" }
    }
    if ($script:ALL_RUNNERS.Count -gt 1) { Info "Variants stored locally: $($script:ALL_RUNNERS -join ', ') (each takes its own disk space)" }
    Probe-Engine
    Check-Engine $Strict
  } elseif ($Manifest) {
    if ($script:SERVER_UP) {
      Warn "A manifest for $($script:FULL) is under $($script:MODELS_DIR), but the running server does not list it" `
        "the server may use another model folder: set OLLAMA_MODELS (user environment variable) to the folder Ollama uses, quit and reopen Ollama"
    } else {
      Info "Found the manifest under $($script:MODELS_DIR); start Ollama for the model details"
    }
  }
  Compare-Registry $Manifest
  if ($Manifest) { Verify-Blobs $Manifest }
  else { Info "No manifest file under $($script:MODELS_DIR), so the files were not re-hashed (is OLLAMA_MODELS set for the app but not here?)" }
}

function After-Pull {
  $m = Find-Manifest
  Read-Entry
  if (-not $script:ENTRY -and -not $m) {
    Fail "The pull finished, but $($script:FULL) is not under $($script:MODELS_DIR) and the server does not list it" `
      "the server may use another model folder: set OLLAMA_MODELS to the folder Ollama uses, then run this again"
    return
  }
  $script:MODEL_PRESENT = $true
  Report-Model $m $true
}

# --------------------------------------------------------------- sections --

function Check-System {
  Section "1. System"
  $os = Get-CimInstance Win32_OperatingSystem
  $build = [int]$os.BuildNumber
  if ($build -ge 10240) { Pass "$($os.Caption) (build $build)" } else { Fail "$($os.Caption) (build $build) is older than Ollama supports" "update to Windows 10 or 11" }
  $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
  $cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1)
  if ($arch -eq 'AMD64') { Pass "x64: $("$($cpu.Name)".Trim()) ($($cpu.NumberOfCores) cores, $($cpu.NumberOfLogicalProcessors) threads)" }
  else { Fail "This PC is $arch; these scripts are for x64 PCs" }

  $ramGb = [math]::Round(((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory) / 1GB)
  $script:RAM_GB = $ramGb
  if ($ramGb -ge $script:REC_RAM_GB) { Pass "$ramGb GB RAM (recommended for $($script:MODEL): $($script:REC_RAM_GB) GB)" }
  elseif ($ramGb -ge $script:MIN_RAM_GB) { Warn "$ramGb GB RAM: enough for $($script:MODEL), below the recommended $($script:REC_RAM_GB) GB" "close memory-heavy apps before running it, or use $($script:SMALLER)" }
  else { Fail "$ramGb GB RAM is below the $($script:MIN_RAM_GB) GB $($script:MODEL) needs" "use $($script:SMALLER)" }

  # Graphics: the Arc iGPU shares system memory; Windows lets a GPU use up to
  # half of RAM as shared memory.
  $gpus = @(Get-CimInstance Win32_VideoController)
  $arc = $gpus | Where-Object { $_.Name -match 'Intel' -and $_.Name -match 'Arc' } | Select-Object -First 1
  $anyIntel = $gpus | Where-Object { $_.Name -match 'Intel' } | Select-Object -First 1
  $nvidia = $gpus | Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1
  $script:SHARED_GB = [math]::Floor($ramGb / 2)
  $script:HAS_NVIDIA = [bool]$nvidia
  $igpu = if ($arc) { $arc } else { $anyIntel }
  if ($arc) { Pass "GPU: $($arc.Name), driver $($arc.DriverVersion)" }
  elseif ($anyIntel) { Warn "GPU: $($anyIntel.Name) (not reported as Intel Arc)" "install the latest Intel graphics driver (Intel Driver & Support Assistant): Core Ultra 'Arc' graphics show as 'Intel(R) Arc(TM) Graphics' with it" }
  else { Warn "No Intel GPU found ($(($gpus | ForEach-Object { $_.Name }) -join ', '))" "Ollama will run on the CPU unless it finds a Vulkan or CUDA GPU" }
  if ($igpu -and $igpu.DriverDate) {
    $age = ((Get-Date) - [datetime]$igpu.DriverDate).Days
    if ($age -gt $DRIVER_AGE_DAYS) { Warn "Intel graphics driver is $age days old ($(([datetime]$igpu.DriverDate).ToString('yyyy-MM-dd')))" "update it from intel.com/support (Intel Driver & Support Assistant): newer drivers fix Vulkan speed and memory use" }
    else { Pass "Intel graphics driver dated $(([datetime]$igpu.DriverDate).ToString('yyyy-MM-dd'))" }
  }
  if ($igpu) { Info "The integrated GPU can use about $($script:SHARED_GB) GB of the $ramGb GB as shared GPU memory (half of RAM)" }
  if ($nvidia) { Info "NVIDIA GPU present: $($nvidia.Name). Ollama prefers it (CUDA) over the Arc iGPU" }

  $vk = [IO.Path]::Combine($env:SystemRoot, 'System32', 'vulkan-1.dll')
  if ($env:SystemRoot -and (Test-Path -LiteralPath $vk)) { Pass "Vulkan loader installed (vulkan-1.dll, version $((Get-Item -LiteralPath $vk).VersionInfo.ProductVersion))" }
  else { Warn "Vulkan loader (System32\vulkan-1.dll) not found, so Ollama cannot use the Arc GPU" "reinstall the Intel graphics driver; it installs the Vulkan runtime" }

  $fit = $script:MODEL_GB + $GPU_OVERHEAD_GB
  if ($igpu -and -not $nvidia) {
    if ($fit -le $script:SHARED_GB) { Pass "$($script:MODEL) (about $($script:MODEL_GB) GB) fits in the shared GPU memory with room for the context" }
    else { Warn "$($script:MODEL) (about $($script:MODEL_GB) GB + context) is larger than the ~$($script:SHARED_GB) GB the iGPU can use: part of it will run on the CPU (slower)" "use $($script:SMALLER) for full GPU speed" }
  }

  try {
    $bat = Get-CimInstance Win32_Battery -ErrorAction Stop | Select-Object -First 1
    if ($bat) {
      if ($bat.BatteryStatus -eq 2) { Pass "Running on mains power (battery $($bat.EstimatedChargeRemaining)%)" }
      else { Warn "Running on battery ($($bat.EstimatedChargeRemaining)%): Windows slows the GPU and CPU" "plug in the charger for full speed" }
    }
  } catch { }
  $plan = Invoke-Native "powercfg.exe" @('/getactivescheme')
  if ($plan.ExitCode -eq 0 -and $plan.Output -match '\((.+)\)') { Info "Power plan: $($Matches[1]) (Settings > System > Power: 'Best performance' is fastest)" }

  $md = Get-UserEnv "OLLAMA_MODELS"
  $script:MODELS_SRC = "OLLAMA_MODELS"
  if (-not $md) { $md = [IO.Path]::Combine($HOME, '.ollama', 'models'); $script:MODELS_SRC = "default" }
  $script:MODELS_DIR = $md
  $probe = $md
  while ($probe -and -not (Test-Path -LiteralPath $probe)) { $probe = Split-Path -Parent $probe }
  $script:FREE_GB = $null
  if ($probe) {
    try {
      $root = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($probe))
      $script:FREE_GB = [math]::Floor((New-Object IO.DriveInfo $root).AvailableFreeSpace / 1GB)
    } catch { }
  }
  $need = $script:MODEL_GB + $DISK_HEADROOM_GB
  $freeTxt = if ($null -ne $script:FREE_GB) { "$($script:FREE_GB) GB free" } else { "free space unknown" }
  Info "Model folder: $md ($($script:MODELS_SRC); $freeTxt)"
  if ($null -ne $script:FREE_GB -and $script:FREE_GB -lt $need) {
    $present = Test-Path -LiteralPath (Join-Path $md 'blobs')
    if ($present) { Warn "Only $($script:FREE_GB) GB free on the model drive" "keep about $need GB free to pull $($script:MODEL)" }
    else { Fail "Only $($script:FREE_GB) GB free on the model drive; $($script:MODEL) needs about $need GB" "free up space, or set OLLAMA_MODELS to a folder on a bigger drive" }
  }
}

function Check-Tools {
  Section "2. Tools"
  if (Get-Command curl.exe -ErrorAction SilentlyContinue) { Pass "curl.exe (built into Windows)" } else { Fail "curl.exe not found" "it ships with Windows 10 1803 and later; update Windows" }
  if (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue) { Pass "Get-AuthenticodeSignature (PowerShell $($PSVersionTable.PSVersion))" }
  else { Fail "Get-AuthenticodeSignature is not available" "run this in Windows PowerShell or PowerShell 7 on Windows" }
}

function Check-Install {
  Section "3. Ollama"
  $script:INSTALL_DIR = ""; $script:OLL_EXE = ""; $script:OLL_VER = ""
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_GUID}_is1"
  $regVer = ""
  try {
    $p = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
    $script:INSTALL_DIR = "$($p.InstallLocation)".TrimEnd('\'); $regVer = Get-Ver "$($p.DisplayVersion)"
  } catch { }
  if (-not $script:INSTALL_DIR) { $script:INSTALL_DIR = [IO.Path]::Combine($LOCALAPP, 'Programs', 'Ollama') }
  $exe = Join-Path $script:INSTALL_DIR "ollama.exe"
  if (-not (Test-Path -LiteralPath $exe)) {
    Fail "Ollama is not installed for this user (no $exe)" "powershell -ExecutionPolicy Bypass -File llm\scripts\install-ollama-windows.ps1"
    $script:INSTALL_DIR = ""
    return
  }
  $script:OLL_EXE = $exe
  Pass "Installed by Ollama's installer in $($script:INSTALL_DIR)"

  $cmd = Get-Command ollama -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cmd) {
    Info "'ollama' is not on this window's PATH yet: open a new terminal (the installer added $($script:INSTALL_DIR) to your user PATH)"
  } elseif ([IO.Path]::GetFullPath($cmd.Source) -ne [IO.Path]::GetFullPath($exe)) {
    Warn "'ollama' on PATH is $($cmd.Source), not the installed $exe" "remove the other copy, or put $($script:INSTALL_DIR) first in your PATH"
  } else {
    Pass "'ollama' on PATH is the installed one"
  }

  if ($Quick) {
    $files = @(Get-Item -LiteralPath $exe)
    $app = Join-Path $script:INSTALL_DIR $APP_EXE
    if (Test-Path -LiteralPath $app) { $files += Get-Item -LiteralPath $app }
    [void](Check-Signatures "programs (ollama.exe, $APP_EXE; -Quick skips the libraries)" $files "reinstall: llm\scripts\install-ollama-windows.ps1 -Force")
  } else {
    $files = @(Get-ChildItem -LiteralPath $script:INSTALL_DIR -Recurse -File -Include *.exe, *.dll -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -notmatch '^unins\d+\.exe$' })
    $unins = @(Get-ChildItem -LiteralPath $script:INSTALL_DIR -File -Filter 'unins*.exe' -ErrorAction SilentlyContinue)
    Info "Checking the signatures of $($files.Count) programs and libraries (excluding the uninstaller Inno Setup generates)..."
    [void](Check-Signatures "programs and libraries" $files "reinstall: llm\scripts\install-ollama-windows.ps1 -Force (a file was changed or replaced after install)")
    if ($unins.Count -gt 0) { Info "Uninstaller $($unins[0].Name) is written at install time and not signed by Ollama (normal for Inno Setup)" }
  }

  $v = Get-Ver (Invoke-Native $exe @('--version')).Output
  if (-not $v) { $v = $regVer }
  $script:OLL_VER = $v
  if (-not $v) { Warn "Could not read the Ollama version" }
  elseif (-not (Test-VerGe $v $MIN_OLLAMA)) { Fail "Ollama $v is older than $MIN_OLLAMA, which Gemma 4 and this script need" "llm\scripts\install-ollama-windows.ps1 -Force" }
  elseif (-not (Test-VerGe $v $REC_OLLAMA)) { Warn "Ollama $v works; $REC_OLLAMA is the release tested with these scripts" "llm\scripts\install-ollama-windows.ps1 -Force" }
  else { Pass "Ollama $v" }

  $vkDll = [IO.Path]::Combine($script:INSTALL_DIR, 'lib', 'ollama', 'vulkan', 'ggml-vulkan.dll')
  if (Test-Path -LiteralPath $vkDll) { Pass "Vulkan engine present (lib\ollama\vulkan\ggml-vulkan.dll): Ollama's path to the Intel Arc GPU" }
  else { Fail "Ollama's Vulkan engine (lib\ollama\vulkan\ggml-vulkan.dll) is missing, so it cannot use the Arc GPU" "llm\scripts\install-ollama-windows.ps1 -Force" }
  $vkEnv = Get-UserEnv "OLLAMA_VULKAN"
  if ($vkEnv -match '^(0|false|no|off)$') { Warn "OLLAMA_VULKAN=$vkEnv switches off the Vulkan engine (the Arc GPU)" "remove the OLLAMA_VULKAN environment variable, then quit and reopen Ollama" }
  $vis = Get-UserEnv "GGML_VK_VISIBLE_DEVICES"
  if ($vis -eq '-1') { Warn "GGML_VK_VISIBLE_DEVICES=-1 hides every Vulkan GPU from Ollama" "remove that environment variable, then quit and reopen Ollama" }
  foreach ($n in 'OLLAMA_LLM_LIBRARY', 'CUDA_VISIBLE_DEVICES') {
    $val = Get-UserEnv $n
    if ($val) { Info "$n=$val is set (it changes which engine or GPU Ollama uses)" }
  }

  if (-not $Offline -and $v) {
    $latest = Get-LatestRelease
    if ($latest -and -not (Test-VerGe $v $latest)) { Info "Newer Ollama available: $latest (llm\scripts\install-ollama-windows.ps1 -Force)" }
    elseif ($latest) { Pass "Up to date with the latest release ($latest)" }
  }
}

function Check-Server {
  Section "4. Ollama server"
  $script:SERVER_UP = $false
  $h = Get-UserEnv "OLLAMA_HOST"
  $raw = $h
  if (-not $h) { $h = "127.0.0.1:11434" }
  $h = $h -replace '^https?://', ''
  $exposed = $h -match '^(0\.0\.0\.0|\[::\]|::)'
  $h = $h -replace '^0\.0\.0\.0', '127.0.0.1' -replace '^\[::\]', '127.0.0.1'
  if ($h -notmatch ':\d+$') { $h = "${h}:11434" }
  $script:URL = "http://$h"
  try {
    $v = Get-Json "/api/version" 5
    $script:SERVER_UP = $true
    $sv = Get-Ver $v.version
    Pass "Server answering at $($script:URL) (version $sv)"
    if ($script:OLL_VER -and $sv -and $sv -ne $script:OLL_VER) {
      Warn "The server is version $sv but the installed Ollama is $($script:OLL_VER)" "quit Ollama from the system tray icon and open it again"
    }
  } catch {
    Fail "No Ollama server at $($script:URL)" "open Ollama from the Start menu (it runs in the system tray), then run this again"
  }
  if ($exposed) { Warn "OLLAMA_HOST=$raw makes Ollama listen on every network interface: anyone on your network can use it" "remove OLLAMA_HOST (or set it to 127.0.0.1), then quit and reopen Ollama" }
  elseif ($raw) { Info "OLLAMA_HOST=$raw" }

  # GPUs Ollama found when it last started (discover/types.go "inference compute").
  if (-not (Test-Path -LiteralPath $SERVER_LOG)) { Info "No server log at $SERVER_LOG yet, so the GPU Ollama uses is unknown"; return }
  $lines = @(Get-Content -LiteralPath $SERVER_LOG -Tail 3000)
  $start = -1
  for ($i = $lines.Count - 1; $i -ge 0; $i--) { if ($lines[$i] -match 'Listening on ') { $start = $i; break } }
  if ($start -lt 0) { Info "server.log has no startup line yet"; return }
  $devs = @()
  for ($i = $start; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -notmatch 'msg="inference compute"') { continue }
    $kv = @{}
    foreach ($m in [regex]::Matches($lines[$i], '(\w+)=(?:"([^"]*)"|(\S+))')) {
      $kv[$m.Groups[1].Value] = if ($m.Groups[2].Success) { $m.Groups[2].Value } else { $m.Groups[3].Value }
    }
    $devs += [pscustomobject]@{
      Library = "$($kv['library'])"; Name = if ($kv['description']) { $kv['description'] } else { "$($kv['name'])" }
      Type = "$($kv['type'])"; Total = "$($kv['total'])"; Available = "$($kv['available'])"; Driver = "$($kv['driver'])"
    }
  }
  $script:GPU_DEVS = $devs
  if ($devs.Count -eq 0) { Info "server.log lists no compute devices since the last start"; return }
  foreach ($d in $devs) { Info ("Ollama found: {0} {1} ({2}; {3} total, {4} free)" -f $d.Library, $d.Name, $(if ($d.Type) { $d.Type } else { 'device' }), $d.Total, $d.Available) }
  $vk = $devs | Where-Object { $_.Library -match 'vulkan' -and $_.Name -match 'Intel' } | Select-Object -First 1
  $cuda = $devs | Where-Object { $_.Library -match 'cuda' } | Select-Object -First 1
  $gpu = $devs | Where-Object { $_.Library -and $_.Library -notmatch '^cpu$' } | Select-Object -First 1
  if ($vk) { Pass "Ollama uses the Intel Arc GPU through Vulkan ($($vk.Name), $($vk.Total))" }
  elseif ($cuda) { Pass "Ollama uses an NVIDIA GPU through CUDA ($($cuda.Name), $($cuda.Total))" }
  elseif ($gpu) { Pass "Ollama uses a GPU: $($gpu.Library) $($gpu.Name)" }
  else {
    Warn "Ollama found no GPU and runs on the CPU only (much slower)" `
      "update the Intel graphics driver, make sure OLLAMA_VULKAN is not 0, then quit and reopen Ollama; details in $SERVER_LOG"
  }
}

function Check-Model {
  Section "5. Model $($script:MODEL)"
  $script:MODEL_PRESENT = $false
  if ($script:MODEL -match '-mlx$|-mlx-') {
    Fail "$($script:MODEL) is an MLX build, which runs only on Apple silicon Macs" "use a GGUF tag (without -mlx), such as $DEFAULT_MODEL"
    return
  }
  $m = Find-Manifest
  Read-Entry
  if ($script:ENTRY -or $m) { $script:MODEL_PRESENT = $true }
  Fetch-Registry
  $ggufMissing = $false
  if ($script:REG_RUNNERS.Count -gt 0) {
    Info "The registry lists these engine variants for $($script:FULL): $($script:REG_RUNNERS -join ', ')"
    $ggufMissing = -not ($script:REG_RUNNERS | Where-Object { Test-GgufRunner $_ })
  }

  if (-not $script:MODEL_PRESENT) {
    if ($ggufMissing) {
      Fail "The registry has no GGUF build of $($script:FULL) (it lists: $($script:REG_RUNNERS -join ', '))" "use a tag that has one, such as $DEFAULT_MODEL"
      return
    }
    if (-not (Pull-Room)) { return }
    if ($Pull) {
      if (Pull-Model) { After-Pull }
      return
    }
    $freeTxt = if ($null -ne $script:FREE_GB) { "$($script:FREE_GB)" } else { "?" }
    Warn "$($script:MODEL) is not pulled yet (about $($script:NEED_GB) GB with headroom; $freeTxt GB free)" "$(Pull-Cmd)   (or run this script with -Pull)"
    return
  }

  # Pulled. With -Pull, a copy on an engine Windows cannot run is replaced by the GGUF build.
  if ($script:ENTRY -and $Pull -and -not $ggufMissing) {
    Probe-Engine
    if ($script:ENGINE -and -not (Test-GgufRunner $script:ENGINE) -and $script:ENGINE -ne 'gguf') {
      Info "The stored copy of $($script:MODEL) is the $($script:ENGINE) build: pulling the GGUF build now (-Pull)"
      if (-not (Pull-Room)) { return }
      if (Pull-Model) { After-Pull }
      return
    }
  }
  Report-Model $m $false
}

function Check-Test {
  Section "6. Test run"
  if (-not $script:SERVER_UP -or -not $script:MODEL_PRESENT) { Info "Skipped: needs a running server and the model pulled"; return }
  Info "Loading $($script:MODEL) and generating 64 tokens (the first load can take a minute)..."
  try {
    $r = Post-Json "/api/generate" @{ model = $script:MODEL; prompt = "Answer in one short sentence: why is the sky blue?"; stream = $false; keep_alive = "10m"; options = @{ num_predict = 64 } } 900
  } catch {
    Fail "Generation failed: $(Get-HttpError $_)" "see $SERVER_LOG"
    return
  }
  $count = 0; $dur = 0.0; $load = 0.0
  if ($r.PSObject.Properties['eval_count']) { $count = [int]$r.eval_count }
  if ($r.PSObject.Properties['eval_duration']) { $dur = [double]$r.eval_duration }
  if ($r.PSObject.Properties['load_duration']) { $load = [double]$r.load_duration }
  $text = "$($r.response)"
  if (-not $text -and $r.PSObject.Properties['thinking']) { $text = "$($r.thinking)" }
  if ($count -gt 0 -and $dur -gt 0) {
    $toks = $count / ($dur / 1e9)
    Pass ("Generated {0} tokens at {1:N1} tokens/s (load {2:N1} s)" -f $count, $toks, ($load / 1e9))
    if ($toks -lt $SLOW_TOKS) { Warn "Slower than expected (below $SLOW_TOKS tokens/s)" "plug in the charger, pick the 'Best performance' power mode, close memory-heavy apps, and see GPU use below" }
  } elseif ($text) { Pass "Model answered (no timing data returned)" }
  else { Fail "Model returned an empty answer" "see $SERVER_LOG" }
  if ($text) { Info ("Answer: " + ($text.Trim() -replace '\s+', ' ')) }

  $pct = $null; $engine = ""
  try {
    $ps = Get-Json "/api/ps"
    $mm = $ps.models | Where-Object { $_.name -eq $script:FULL -or $_.model -eq $script:FULL -or $_.name -eq $script:BASE -or $_.model -eq $script:BASE } | Select-Object -First 1
    if ($mm) {
      if ($mm.size) { $pct = [math]::Round(100 * [double]$mm.size_vram / [double]$mm.size) }
      if ($mm.PSObject.Properties['runner']) { $engine = "$($mm.runner)".ToLowerInvariant() }
    }
  } catch { }
  if ($null -eq $pct) { Info "Could not read GPU use from /api/ps" }
  elseif ($pct -ge 99) { Pass "Runs 100% on the GPU" }
  elseif ($pct -le 0) { Warn "The model runs entirely on the CPU (much slower)" "update the Intel graphics driver and check section 4; see $SERVER_LOG" }
  else { Warn "Only $pct% of the model is on the GPU; the rest runs on the CPU (slower)" "close memory-heavy apps, use a shorter context, or use $($script:SMALLER)" }
  if ($engine) {
    if ((Test-GgufRunner $engine)) { Pass "Engine: $engine (GGUF)" } else { Warn "Engine: $engine" "$(Pull-Cmd)" }
  }

  if (Test-Path -LiteralPath $SERVER_LOG) {
    $tail = @(Get-Content -LiteralPath $SERVER_LOG -Tail 400)
    $off = $tail | Where-Object { $_ -match 'offloaded (\d+)/(\d+) layers to GPU' } | Select-Object -Last 1
    if ($off -and $off -match 'offloaded (\d+)/(\d+) layers to GPU') { Info "server.log: offloaded $($Matches[1])/$($Matches[2]) layers to the GPU" }
  }
}

function Verify-Download {
  Section "Verify download: $VerifyFile"
  if (-not (Test-Path -LiteralPath $VerifyFile -PathType Leaf)) { Fail "File not found: $VerifyFile"; return }
  if ($Offline) { Fail "-VerifyFile needs the internet to fetch sha256sum.txt"; return }
  $tag = $Release
  if ($tag -and $tag -notmatch '^v') { $tag = "v$tag" }
  if (-not $tag) {
    $c = Get-Command ollama -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { $v = Get-Ver (Invoke-Native $c.Source @('--version')).Output; if ($v) { $tag = "v$v" } }
  }
  if (-not $tag) { $l = Get-LatestRelease; if ($l) { $tag = "v$l" } }
  if (-not $tag) { Fail "Could not work out which release to check against" "pass -Release vX.Y.Z"; return }

  $r = Invoke-Native "curl.exe" @('-fsSL', '--max-time', '30', "$GH_DL/$tag/sha256sum.txt")
  if ($r.ExitCode -ne 0 -or -not $r.Output) { Fail "Could not download sha256sum.txt for $tag" "check the tag name, or pass -Release vX.Y.Z"; return }
  Info "Hashing $(Split-Path -Leaf $VerifyFile) ($(Gb (Get-Item -LiteralPath $VerifyFile).Length) GB)..."
  $h = Get-Sha256 $VerifyFile
  $asset = ""
  foreach ($line in ($r.Output -split "`r?`n")) {
    $f = $line.Trim() -split '\s+'
    if ($f.Count -ge 2 -and $f[0].ToLowerInvariant() -eq $h) { $asset = $f[1] -replace '^\./', ''; break }
  }
  if ($asset) { Pass "SHA-256 matches $asset in the $tag sha256sum.txt" }
  else { Fail "SHA-256 $h is not listed in the $tag sha256sum.txt" "download again from github.com/ollama/ollama/releases/tag/$tag, or pass the right -Release" }
  Info "The checksum and the download both come from GitHub; the Authenticode signature below is the independent check"

  switch -Regex ($VerifyFile) {
    '\.exe$' {
      $s = Get-Signer $VerifyFile
      $why = Test-Signed $VerifyFile
      if ($why) { Fail "Installer signature: $why" "do not run it" }
      else { Pass "Installer validly signed and timestamped by $($s.CN) ($PublisherSrc); certificate $($s.Thumbprint)" }
      $fv = Get-Ver (Get-Item -LiteralPath $VerifyFile).VersionInfo.ProductVersion
      if ($fv) { if ("v$fv" -eq $tag) { Pass "Installer version $fv" } else { Warn "Installer version $fv, not $tag" } }
      break
    }
    '\.zip$' {
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      $dir = Join-Path $script:TMP "unzipped"
      New-Item -ItemType Directory -Force -Path $dir | Out-Null
      $zip = [IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $VerifyFile).Path)
      $files = @()
      try {
        $i = 0
        foreach ($e in $zip.Entries) {
          if ($e.FullName -notmatch '\.(exe|dll)$') { continue }
          $i++
          $dest = Join-Path $dir ("{0:D4}-{1}" -f $i, $e.Name)
          [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
          $files += Get-Item -LiteralPath $dest
        }
      } finally { $zip.Dispose() }
      if ($files.Count -eq 0) { Fail "No programs or libraries found in the zip" }
      else { [void](Check-Signatures "programs and libraries in the zip" $files "do not use this zip; download it again") }
      break
    }
    default { Warn "Not a Windows release file (.exe or .zip); only the checksum was checked" }
  }
}

function Show-Summary {
  Section "Summary"
  Write-Host "  " -NoNewline
  Write-Host "PASS $($script:NPass)" -ForegroundColor Green -NoNewline; Write-Host "   " -NoNewline
  Write-Host "WARN $($script:NWarn)" -ForegroundColor Yellow -NoNewline; Write-Host "   " -NoNewline
  Write-Host "FAIL $($script:NFail)" -ForegroundColor Red
  if ($VerifyFile) {
    if ($script:NFail -eq 0) { Write-Host "  The download checks out." } else { Write-Host "  Do not install this file." }
  } elseif ($script:NFail -gt 0) {
    Write-Host "  Not ready: fix the FAIL items above, then run this again."
  } elseif ($script:MODEL_PRESENT) {
    Write-Host "  Ready. Start chatting with: ollama run $($script:MODEL)"
    if (-not $Test) { Write-Host "  Add -Test to measure speed and GPU use." }
  } else {
    Write-Host "  Ready to pull: $(Pull-Cmd) (or run this with -Pull)"
  }
}

# ------------------------------------------------------------------- main --

if ($Model -and $Model -notmatch '^[A-Za-z0-9._/-]+(:[A-Za-z0-9._-]+)?$') { Write-Host "Invalid model name: $Model"; exit 2 }
if ($Release -and $Release -notmatch '^v?\d+\.\d+\.\d+$') { Write-Host "Invalid release: $Release (use vX.Y.Z)"; exit 2 }
if ($env:OS -ne "Windows_NT" -and -not $env:OLLAMA_VERIFY_TEST) { Write-Host "This script is for Windows."; exit 2 }
Set-Model $(if ($Model) { $Model } else { $DEFAULT_MODEL })
$script:SERVER_UP = $false; $script:MODEL_PRESENT = $false; $script:OLL_VER = ""; $script:URL = "http://127.0.0.1:11434"
$script:FREE_GB = $null; $script:MODELS_DIR = [IO.Path]::Combine($HOME, '.ollama', 'models'); $script:GPU_DEVS = @()
$script:TMP = Join-Path ([IO.Path]::GetTempPath()) ("verify-ollama." + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $script:TMP | Out-Null
if ($Trace) { Set-PSDebug -Trace 1 }
try {
  Write-Host ("Ollama + $($script:MODEL) check for Windows (" + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ")") -ForegroundColor White
  if ($VerifyFile) {
    Verify-Download
  } else {
    Check-System
    Check-Tools
    Check-Install
    Check-Server
    Check-Model
    if ($Test) { Check-Test }
  }
  Show-Summary
} finally {
  if ($Trace) { Set-PSDebug -Off }
  Remove-Item -LiteralPath $script:TMP -Recurse -Force -ErrorAction SilentlyContinue
}
if ($script:NFail -gt 0) { exit 1 }
exit 0
