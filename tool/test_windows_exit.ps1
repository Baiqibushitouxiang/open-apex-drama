# Native exit smoke test. Run only a locally built, trusted application.
param(
    [string]$ExePath = "",
    [int]$Repeat = 3,
    [int]$StartupSeconds = 10,
    [int]$ExitTimeoutSeconds = 20
)

$ErrorActionPreference = "Stop"
if (-not $ExePath) {
    $ExePath = Join-Path (Split-Path -Parent $PSScriptRoot) `
        "build\windows\x64\runner\Release\apexduanju.exe"
}
$ExePath = (Resolve-Path $ExePath).Path
if ($Repeat -lt 1 -or $StartupSeconds -lt 1 -or $ExitTimeoutSeconds -lt 1) {
    throw "Repeat and time limits must be positive."
}

$failed = $false
for ($run = 1; $run -le $Repeat; $run++) {
    $process = Start-Process -FilePath $ExePath `
        -WorkingDirectory (Split-Path -Parent $ExePath) -PassThru
    try {
        Start-Sleep -Seconds $StartupSeconds
        $process.Refresh()
        if ($process.HasExited) {
            Write-Output "FAIL run=$run startup exit=$($process.ExitCode)"
            $failed = $true
            continue
        }
        if (-not $process.CloseMainWindow()) {
            Write-Output "FAIL run=$run no closable main window pid=$($process.Id)"
            $failed = $true
            continue
        }
        if (-not $process.WaitForExit($ExitTimeoutSeconds * 1000)) {
            Write-Output "FAIL run=$run exit timeout pid=$($process.Id)"
            $failed = $true
            continue
        }
        $code = $process.ExitCode
        $hex = ([long]$code -band 0xffffffffL).ToString("X8")
        Write-Output "run=$run pid=$($process.Id) exit=$code hex=0x$hex"
        if ($code -ne 0) { $failed = $true }
    } finally {
        # Never kill by process name: another instance may belong to the user.
        $process.Refresh()
        if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}
if ($failed) { exit 1 }
Write-Output "PASS: $Repeat ordinary window closes returned exit code 0."
# This does not cover playback, next-episode preloading, or mini-player exit.
