param(
    [string]$OutputDirectory = 'native\\adwaita\\out\\preferences-runtime'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\\..')).Path
$outRoot = (Resolve-Path (Join-Path $PSScriptRoot 'out')).Path
$sourceExe = Join-Path $outRoot 'fedorawin-preferences.exe'
if (-not (Test-Path -LiteralPath $sourceExe)) {
    throw "Preferences executable is missing: $sourceExe"
}
if (-not $env:MSYS2_ROOT) {
    throw 'MSYS2_ROOT must come from setup-msys2 output.'
}

$ucrtRoot = Join-Path $env:MSYS2_ROOT 'ucrt64'
$ucrtBin = Join-Path $ucrtRoot 'bin'
$ntldd = Join-Path $ucrtBin 'ntldd.exe'
if (-not (Test-Path -LiteralPath $ntldd)) {
    throw "ntldd is unavailable: $ntldd"
}

$runtime = if ([IO.Path]::IsPathRooted($OutputDirectory)) {
    [IO.Path]::GetFullPath($OutputDirectory)
} else {
    [IO.Path]::GetFullPath((Join-Path $repoRoot $OutputDirectory))
}
if (Test-Path -LiteralPath $runtime) {
    Remove-Item -LiteralPath $runtime -Recurse -Force
}
New-Item -ItemType Directory -Path $runtime -Force | Out-Null
Copy-Item -LiteralPath $sourceExe -Destination (Join-Path $runtime 'fedorawin-preferences.exe') -Force

function Convert-MsysDependencyPath {
    param([Parameter(Mandatory)][string]$Path)

    $candidate = $Path.Trim().Trim('"')
    if ($candidate -match '^/ucrt64/(.+)$') {
        return Join-Path $ucrtRoot ($Matches[1] -replace '/', '\\')
    }
    if ($candidate -match '^/([A-Za-z])/(.+)$') {
        return ('{0}:\\{1}' -f $Matches[1].ToUpperInvariant(), ($Matches[2] -replace '/', '\\'))
    }
    return $candidate
}

# Do not let unrelated runner toolchains (for example Java's UCRT shims)
# influence dependency discovery. Keep the strict origin checks below.
$originalPath = $env:Path
try {
    $env:Path = @($ucrtBin, (Join-Path $env:SystemRoot 'System32'), $env:SystemRoot) -join ';'
    $dependencyOutput = @(& $ntldd -R $sourceExe 2>&1)
    $dependencyExitCode = $LASTEXITCODE
} finally {
    $env:Path = $originalPath
}
if ($dependencyExitCode -ne 0) {
    throw "ntldd failed for Preferences with exit code $dependencyExitCode. Output: $($dependencyOutput -join ' | ')"
}

$systemRoot = [IO.Path]::GetFullPath($env:SystemRoot).TrimEnd('\\')
$ucrtRootFull = [IO.Path]::GetFullPath($ucrtRoot).TrimEnd('\\')
$runtimeDlls = [ordered]@{}
$unresolved = [System.Collections.Generic.List[string]]::new()

foreach ($line in $dependencyOutput) {
    $text = [string]$line
    if ($text -match '^\s*([^\s]+\.dll)\s+=>\s+not found\s*$' -or
        $text -match '<MODULE MISSING>') {
        # ntldd follows optional/delay-load Windows paths that may legitimately
        # be absent on the runner. Record them for evidence; the isolated launch
        # below is the authoritative check for hard runtime dependencies.
        $unresolved.Add($text.Trim())
        continue
    }
    if ($text -notmatch '=>\s+(.+?\.dll)(?:\s+\(0x[0-9A-Fa-f]+\))?\s*$') {
        continue
    }

    $resolved = Convert-MsysDependencyPath -Path $Matches[1]
    if (-not [IO.Path]::IsPathRooted($resolved)) {
        continue
    }
    $full = [IO.Path]::GetFullPath($resolved)
    if ($full.StartsWith(($systemRoot + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        continue
    }
    if (-not $full.StartsWith(($ucrtRootFull + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        throw "Preferences depends on an unexpected non-system runtime outside UCRT64: $full"
    }
    if (-not (Test-Path -LiteralPath $full)) {
        throw "Resolved UCRT64 dependency disappeared during staging: $full"
    }
    $name = [IO.Path]::GetFileName($full)
    $runtimeDlls[$name.ToLowerInvariant()] = $full
}

if (-not $runtimeDlls.Contains('libadwaita-1-0.dll')) {
    throw 'Portable dependency scan did not include libadwaita-1-0.dll.'
}
if (-not $runtimeDlls.Contains('libgtk-4-1.dll')) {
    throw 'Portable dependency scan did not include libgtk-4-1.dll.'
}

foreach ($entry in $runtimeDlls.GetEnumerator()) {
    Copy-Item -LiteralPath $entry.Value -Destination (Join-Path $runtime ([IO.Path]::GetFileName($entry.Value))) -Force
}

$resourceCopies = @(
    @{ Source = Join-Path $ucrtRoot 'share\\glib-2.0\\schemas'; Destination = 'share\\glib-2.0\\schemas'; Required = $true },
    @{ Source = Join-Path $ucrtRoot 'share\\icons\\Adwaita'; Destination = 'share\\icons\\Adwaita'; Required = $true },
    @{ Source = Join-Path $ucrtRoot 'share\\icons\\hicolor'; Destination = 'share\\icons\\hicolor'; Required = $false }
)
foreach ($copy in $resourceCopies) {
    if (-not (Test-Path -LiteralPath $copy.Source)) {
        if ($copy.Required) { throw "Required GTK runtime data is missing: $($copy.Source)" }
        continue
    }
    $destination = Join-Path $runtime $copy.Destination
    New-Item -ItemType Directory -Path (Split-Path $destination) -Force | Out-Null
    Copy-Item -LiteralPath $copy.Source -Destination $destination -Recurse -Force
}

$schema = Join-Path $runtime 'share\\glib-2.0\\schemas\\gschemas.compiled'
if (-not (Test-Path -LiteralPath $schema)) {
    throw 'Portable Preferences runtime is missing gschemas.compiled.'
}

$files = @(Get-ChildItem -LiteralPath $runtime -File -Recurse)
$totalBytes = ($files | Measure-Object -Property Length -Sum).Sum
$manifest = [ordered]@{
    generated_utc = [DateTime]::UtcNow.ToString('o')
    source_executable = 'fedorawin-preferences.exe'
    layout = 'preferences-runtime'
    runtime_dll_count = $runtimeDlls.Count
    file_count = $files.Count
    total_bytes = [int64]$totalBytes
    total_mb = [Math]::Round($totalBytes / 1MB, 1)
    msys2_root_used_for_staging = $env:MSYS2_ROOT
    verification = 'CI staging only; isolated launch is the authoritative hard-dependency gate; not a beta distribution artifact.'
    unresolved_ntldd_count = $unresolved.Count
    unresolved_ntldd = @($unresolved)
    dlls = @($runtimeDlls.Keys | Sort-Object)
}
$manifestPath = Join-Path $outRoot 'portable-runtime.json'
$manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
Write-Host "PORTABLE STAGE: $($runtimeDlls.Count) UCRT64 DLLs, $($files.Count) files, $($manifest.total_mb) MB."
