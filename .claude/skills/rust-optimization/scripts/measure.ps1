<#
.SYNOPSIS
Runs a program several times and reports median wall time, CPU time and peak working set.
.EXAMPLE
pwsh measure.ps1 -Runs 5 -Exe target/release/effectcraft-cli.exe -Arguments bench,--n,10
#>
param(
    [Parameter(Mandatory)][string]$Exe,
    [string[]]$Arguments = @(),
    [ValidateRange(1, 1000)][int]$Runs = 5
)
$ErrorActionPreference = 'Stop'

# `pwsh -File` passes "a,b,c" as one string.
if ($Arguments.Count -eq 1) { $Arguments = $Arguments[0] -split ',' }

$path = (Get-Command $Exe).Source

$results = foreach ($i in 1..$Runs) {
    $info = [Diagnostics.ProcessStartInfo]::new($path)
    $info.WorkingDirectory = (Get-Location).Path
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($a in $Arguments) { $info.ArgumentList.Add($a) }

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($info)
    $stdout = $p.StandardOutput.ReadToEndAsync()
    $stderr = $p.StandardError.ReadToEndAsync()
    # The peak can't be read after exit, so keep the last value seen.
    $peak = 0
    do {
        try { $p.Refresh(); $peak = [Math]::Max($peak, $p.PeakWorkingSet64) } catch { }
    } until ($p.WaitForExit(10))
    $watch.Stop()
    $p.WaitForExit()

    if ($p.ExitCode -ne 0) {
        Write-Host $stdout.Result
        Write-Host $stderr.Result
        throw "run $i failed with exit code $($p.ExitCode)"
    }
    [pscustomobject]@{
        Wall_s  = $watch.Elapsed.TotalSeconds
        CPU_s   = $p.TotalProcessorTime.TotalSeconds
        Peak_MB = $peak / 1MB
    }
}

foreach ($metric in 'Wall_s', 'CPU_s', 'Peak_MB') {
    $v = @($results.$metric | Sort-Object)
    $mid = [Math]::Floor($v.Count / 2)
    $median = if ($v.Count % 2) { $v[$mid] } else { ($v[$mid - 1] + $v[$mid]) / 2 }
    [pscustomobject]@{
        Metric = $metric
        Median = [Math]::Round($median, 3)
        Min    = [Math]::Round($v[0], 3)
        Max    = [Math]::Round($v[-1], 3)
        Runs   = $v.Count
    }
}
