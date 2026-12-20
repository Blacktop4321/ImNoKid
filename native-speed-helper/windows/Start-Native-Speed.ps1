param(
    [string]$RunnerBundleId = "",
    [switch]$CheckOnly
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-NativeSpeedPythonCandidates {
    # Prefer a private installation to changing a user's system Python.
    $privatePaths = @(
        (Join-Path $PSScriptRoot ".venv\Scripts\python.exe")
        (Join-Path $PSScriptRoot "runtime\python.exe")
    )
    if ($env:LOCALAPPDATA) {
        $privatePaths += Join-Path $env:LOCALAPPDATA "RimoSpoof\Python\python.exe"
    }
    foreach ($path in $privatePaths) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { $path }
    }
    foreach ($name in "py.exe", "python.exe", "python3.exe") {
        foreach ($command in @(Get-Command $name -CommandType Application -All -ErrorAction SilentlyContinue)) {
            $command.Path
        }
    }
}

function Find-NativeSpeedPython {
    # py.exe can exist even when its default runtime is missing or too old.
    $probe = "import sys; print('.'.join(map(str, sys.version_info[:3]))); sys.exit(sys.version_info < (3, 12))"
    $versions = @()
    foreach ($path in Get-NativeSpeedPythonCandidates) {
        $selectors = @("")
        if ((Split-Path -Leaf $path) -eq "py.exe") { $selectors = @("-3", "-3.12", "-3.13", "-3.14", "-3.15") }
        foreach ($selector in $selectors) {
            $arguments = @()
            if ($selector) { $arguments = @($selector) }
            try {
                $version = & $path @arguments -I -S -c $probe 2>$null
                if ($LASTEXITCODE -eq 0 -and $version -match '^\d+\.\d+\.\d+$') {
                    return [pscustomobject]@{ Path = $path; Arguments = $arguments; Version = $version }
                }
                if ($version) { $versions += $version }
            } catch {
                # A broken launcher must not prevent checking other installations.
                continue
            }
        }
    }
    $found = ($versions | Sort-Object -Unique) -join ", "
    if ($found) { Write-Host "Unsupported Python version(s): $found" }
    throw "No working Python 3.12 or newer found. Install it from python.org and reopen this launcher."
}

$finder = Join-Path $PSScriptRoot "Find-Speed-Helper.py"
if (-not (Test-Path -LiteralPath $finder -PathType Leaf)) {
    throw "Keep Find-Speed-Helper.py next to Start-Native-Speed.ps1. Extract the complete Windows kit."
}

# Prevent version probes from requesting automatic installs on recent launchers.
$oldInstall = $env:PYTHON_MANAGER_AUTOMATIC_INSTALL
$oldAllow = $env:PYLAUNCHER_ALLOW_INSTALL
$oldAlways = $env:PYLAUNCHER_ALWAYS_INSTALL
try {
    $env:PYTHON_MANAGER_AUTOMATIC_INSTALL = "false"
    $env:PYLAUNCHER_ALLOW_INSTALL = $null
    $env:PYLAUNCHER_ALWAYS_INSTALL = $null
    $python = Find-NativeSpeedPython
    Write-Host "Using Python $($python.Version)"
    $pythonArgs = $python.Arguments
    $options = @("--launch")
    if ($CheckOnly) { $options = @("--check-only") }
    if ($RunnerBundleId) { $options += @("--runner-bundle-id", $RunnerBundleId) }
    & $python.Path @pythonArgs -P -B $finder @options
    $result = $LASTEXITCODE
} finally {
    $env:PYTHON_MANAGER_AUTOMATIC_INSTALL = $oldInstall
    $env:PYLAUNCHER_ALLOW_INSTALL = $oldAllow
    $env:PYLAUNCHER_ALWAYS_INSTALL = $oldAlways
}
exit $result
