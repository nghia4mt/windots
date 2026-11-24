# Async child-process execution and log-draining helpers for windots-gui.ps1.

function Test-GuiInstallerScriptPath {
    param([string] $ScriptPath)

    if ([string]::IsNullOrWhiteSpace($ScriptPath)) { return $false }
    try {
        $candidate = [System.IO.Path]::GetFullPath($ScriptPath)
        $real = [System.IO.Path]::GetFullPath($script:InstallScript)
        $scriptsDir = Split-Path $real -Parent
        foreach ($name in @('install.ps1', 'debloat-app.ps1', 'debloat-browser.ps1', 'backup.ps1', 'doctor.ps1', 'uninstall-app.ps1', 'tweaks.ps1')) {
            $protected = if ($name -eq 'install.ps1') { $real } else { Join-Path $scriptsDir $name }
            if ([string]::Equals($candidate, $protected, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        }
        return $false
    }
    catch { return $false }
}

function Start-GuiChild {
    param([string] $ScriptPath, [string] $ArgumentText)

    # Guard against accidental production execution during headless tests.
    if ($script:PromptHook -and (Test-GuiInstallerScriptPath -ScriptPath $ScriptPath)) {
        throw "Refusing to start $ScriptPath while a test prompt hook is installed: the hook is test-only, so the real installer must not run."
    }

    $exe = (Get-Process -Id $PID).Path
    if ([string]::IsNullOrWhiteSpace($exe)) {
        throw 'Cannot resolve the current pwsh executable path (Get-Process -Id $PID).Path was empty.'
    }
    if (-not (Assert-GuiLogDir)) {
        throw 'No writable log folder available.'
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $outFile = Join-Path -Path $script:LogDir -ChildPath "$stamp.out.log"
    $errFile = Join-Path -Path $script:LogDir -ChildPath "$stamp.err.log"

    $outWriter = $null
    $errWriter = $null
    $process = $null
    $drainCancel = $null
    try {
        $shared = [System.IO.FileShare]::ReadWrite
        $outWriter = [System.IO.FileStream]::new($outFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, $shared, 1)
        $errWriter = [System.IO.FileStream]::new($errFile, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, $shared, 1)

        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $exe
        $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $ScriptPath + '"'))
        if ($ArgumentText) { $arguments += $ArgumentText }
        $psi.Arguments = $arguments -join ' '
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.WorkingDirectory = (Split-Path -Path $ScriptPath -Parent)

        $process = [System.Diagnostics.Process]::Start($psi)

        $drainCancel = [System.Threading.CancellationTokenSource]::new()
        $outTask = $process.StandardOutput.BaseStream.CopyToAsync($outWriter, 4096, $drainCancel.Token)
        $errTask = $process.StandardError.BaseStream.CopyToAsync($errWriter, 4096, $drainCancel.Token)
    }
    catch {
        $startError = $_.Exception.Message
        if ($process) {
            $kill = Stop-GuiProcessTree -Process $process
            if (-not $kill.Ok) {
                $startError = "$startError (and the child could not be killed: $($kill.Message))"
            }
        }
        foreach ($writer in @($outWriter, $errWriter)) {
            try { if ($writer) { $writer.Dispose() } } catch { }
        }
        if ($drainCancel) {
            try { $drainCancel.Dispose() } catch { }
        }
        if ($process) {
            try { $process.Dispose() } catch { }
        }
        throw $startError
    }

    return @{
        Process      = $process
        OutFile      = $outFile
        ErrFile      = $errFile
        OutWriter    = $outWriter
        ErrWriter    = $errWriter
        OutTask      = $outTask
        ErrTask      = $errTask
        OutOffset    = [long]0
        ErrOffset    = [long]0
        OutPending   = ''
        ErrPending   = ''
        DrainCancel  = $drainCancel
        DrainAborted = $false
        OutDecoder   = [System.Text.Encoding]::UTF8.GetDecoder()
        ErrDecoder   = [System.Text.Encoding]::UTF8.GetDecoder()
    }
}

function Stop-GuiProcessTree {
    param([System.Diagnostics.Process] $Process)

    if (-not $Process) { return @{ Ok = $false; Message = 'no child process' } }
    $alreadyExited = $true
    try { $alreadyExited = $Process.HasExited } catch { $alreadyExited = $true }
    if ($alreadyExited) { return @{ Ok = $true; Message = 'process already exited' } }

    $text = ''
    $code = $null
    try {
        $text = (@(& taskkill.exe /PID $Process.Id /T /F 2>&1) -join ' ').Trim()
        $code = $LASTEXITCODE
    }
    catch {
        $text = $_.Exception.Message
    }

    if ($code -eq 0) { return @{ Ok = $true; Message = $text } }

    $exited = $false
    try { $exited = $Process.HasExited } catch { $exited = $false }
    if ($exited) { return @{ Ok = $true; Message = $text } }
    if ([string]::IsNullOrWhiteSpace($text)) { $text = "taskkill exit $code" }
    return @{ Ok = $false; Message = $text }
}

function Stop-GuiChild {
    param([hashtable] $Child)

    if (-not $Child) { return @{ Ok = $false; Message = 'no child process' } }
    return (Stop-GuiProcessTree -Process $Child.Process)
}

function Read-GuiStreamDelta {
    param([hashtable] $Child, [ValidateSet('Out', 'Err')] [string] $Stream)

    $path = [string]$Child["${Stream}File"]
    $offset = [long]$Child["${Stream}Offset"]
    $pending = [string]$Child["${Stream}Pending"]
    $text = ''

    if (Test-Path -LiteralPath $path) {
        $fileStream = $null
        try {
            $fileStream = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $length = $fileStream.Length
            if ($length -gt $offset) {
                [void]$fileStream.Seek($offset, [System.IO.SeekOrigin]::Begin)
                $buffer = [byte[]]::new($length - $offset)
                $read = $fileStream.Read($buffer, 0, $buffer.Length)
                if ($read -gt 0) {
                    $decoder = $Child["${Stream}Decoder"]
                    $charCount = $decoder.GetCharCount($buffer, 0, $read)
                    if ($charCount -gt 0) {
                        $chars = [char[]]::new($charCount)
                        [void]$decoder.GetChars($buffer, 0, $read, $chars, 0)
                        $text = [string]::new($chars)
                    }
                    $offset += $read
                }
            }
        }
        catch {
            $text = ''
        }
        finally {
            if ($fileStream) { $fileStream.Dispose() }
        }
    }

    $Child["${Stream}Offset"] = $offset

    $lines = [System.Collections.Generic.List[string]]::new()
    $buffer = $pending + $text
    while ($true) {
        $index = $buffer.IndexOf("`n")
        if ($index -lt 0) { break }
        $lines.Add($buffer.Substring(0, $index).TrimEnd("`r"))
        $buffer = $buffer.Substring($index + 1)
    }
    $Child["${Stream}Pending"] = $buffer

    return , $lines.ToArray()
}

function Get-GuiChildPendingLines {
    param([hashtable] $Child)

    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($stream in @('Out', 'Err')) {
        $value = [string]$Child["${stream}Pending"]
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            $lines.Add($value.TrimEnd("`r"))
        }
        $Child["${stream}Pending"] = ''
    }
    return , $lines.ToArray()
}

function Test-GuiChildDrained {
    param([hashtable] $Child)

    foreach ($name in @('OutTask', 'ErrTask')) {
        $task = $Child[$name]
        if ($task -and -not $task.IsCompleted) { return $false }
    }
    return $true
}

function Get-GuiChildCopyFaults {
    param([hashtable] $Child)

    $faults = [System.Collections.Generic.List[string]]::new()
    foreach ($stream in @('Out', 'Err')) {
        $task = $Child["${stream}Task"]
        if (-not $task) { continue }
        if ($task.IsCanceled) {
            $faults.Add("${stream}: log capture stopped on request, the tail is incomplete")
            continue
        }
        if (-not $task.IsFaulted) { continue }
        $reason = 'copy task faulted'
        try {
            if ($task.Exception) { $reason = $task.Exception.GetBaseException().Message }
        }
        catch { }
        $faults.Add("${stream}: $reason")
    }
    return , $faults.ToArray()
}

function Stop-GuiLogDrain {
    param([hashtable] $Child)

    if (-not $Child) { return $false }
    $cts = $Child['DrainCancel']
    if (-not $cts) { return $false }
    if ($Child['DrainAborted']) { return $true }

    $Child['DrainAborted'] = $true
    try { $cts.Cancel() }
    catch {
        $Child['DrainAborted'] = $false
        Add-GuiLogLine -Line "[fail] could not cancel the log capture: $($_.Exception.Message)"
        return $false
    }
    return $true
}

function Request-GuiLogDrainAbort {
    param([hashtable] $Run, [string] $Reason)

    if (-not $Run) { return $false }
    $child = $Run['Child']
    if (-not $child) { return $false }
    if (Test-GuiChildDrained -Child $child) { return $false }
    if ($child['DrainAborted']) { return $true }

    $text = "$Reason`r`n`r`nThe process is gone, but something it started still holds its output pipe open, so the log capture can wait forever."
    $text += "`r`n`r`nStop the log capture now? The window can then finish, and the log will be reported as incomplete."
    $answer = Show-GuiPrompt -Text $text -Title 'windots' -Buttons 'YesNo' -Icon 'Warning'
    if ($answer -ne 'Yes') { return $false }

    if (-not (Stop-GuiLogDrain -Child $child)) { return $false }

    Add-GuiLogLine -Line '[warn] log capture stopped on request: the rest of the output is lost and the log is incomplete'
    Set-GuiStatus -Text 'Stopping log capture...' -Color ([System.Drawing.Color]::DarkOrange)
    return $true
}

function Close-GuiChild {
    param([hashtable] $Child, [switch] $Wait)

    if (-not $Child) { return }
    if ($Wait) {
        foreach ($name in @('OutTask', 'ErrTask')) {
            $task = $Child[$name]
            try { if ($task) { [void]$task.Wait(5000) } } catch { }
        }
    }
    $stillCopying = $false
    foreach ($stream in @('Out', 'Err')) {
        $writer = $Child["${stream}Writer"]
        if (-not $writer) { continue }
        $task = $Child["${stream}Task"]
        if ($task -and -not $task.IsCompleted) {
            # Never dispose a writer while CopyToAsync is still active.
            $stillCopying = $true
            continue
        }
        try { $writer.Dispose() } catch { }
        $Child["${stream}Writer"] = $null
    }

    if (-not $stillCopying) {
        $cts = $Child['DrainCancel']
        if ($cts) {
            try { $cts.Dispose() } catch { }
            $Child['DrainCancel'] = $null
        }
    }
}

function Move-GuiChildLines {
    param([hashtable] $Child)

    foreach ($stream in @('Out', 'Err')) {
        foreach ($line in (Read-GuiStreamDelta -Child $Child -Stream $stream)) {
            Add-GuiLogLine -Line $line
        }
    }
}

function Finish-GuiRun {
    param([hashtable] $Child, [int] $ExitCode, [bool] $WasAborted)

    $copyFaults = Get-GuiChildCopyFaults -Child $Child
    foreach ($fault in $copyFaults) {
        Add-GuiLogLine -Line "[fail] log copy stopped before the tail was complete: $fault"
    }

    Move-GuiChildLines -Child $Child
    foreach ($line in (Get-GuiChildPendingLines -Child $Child)) {
        Add-GuiLogLine -Line $line
    }

    Close-GuiChild -Child $Child

    if ($script:Timer) { $script:Timer.Stop() }

    $text = Get-GuiResultText -ExitCode $ExitCode -Aborted:$WasAborted
    if ($script:Run -and $script:Run.ContainsKey('Kind') -and $script:Run.Kind -eq 'Debloat' -and $ExitCode -eq 0 -and (-not $WasAborted)) {
        $text = if ($script:Run.DryRun) { 'Preview completed (exit 0) - review the proposed changes and warnings in the log' } else { 'Cleanup process completed (exit 0) - review warnings for skipped or incomplete actions' }
    }
    if ($copyFaults.Count -gt 0) {
        Set-GuiStatus -Text "$text (log incomplete)" -Color ([System.Drawing.Color]::Red)
    }
    elseif ($WasAborted) {
        Set-GuiStatus -Text $text -Color ([System.Drawing.Color]::DarkOrange)
    }
    elseif ($ExitCode -eq 0) {
        Set-GuiStatus -Text $text -Color ([System.Drawing.Color]::DarkGreen)
    }
    else {
        Set-GuiStatus -Text $text -Color ([System.Drawing.Color]::Red)
    }

    try { $Child.Process.Dispose() } catch { }

    $script:Run = $null
    $script:Cancelling = $false
    Set-GuiBusyState -Busy $false
    if (Get-Command Update-GuiInstallInstalledStatus -ErrorAction SilentlyContinue) {
        Update-GuiInstallInstalledStatus
    }
    if (Get-Command Update-GuiTweakStatus -ErrorAction SilentlyContinue) {
        Update-GuiTweakStatus
    }
    Update-GuiPreview

    if ($script:ClosePending) {
        $script:ClosePending = $false
        $script:Ui.Form.Close()
    }
}

function Update-GuiRunTick {
    $run = $script:Run
    if (-not $run) { return }

    $child = $run['Child']
    Move-GuiChildLines -Child $child

    if (-not $run['Exited']) {
        $exited = $true
        try { $exited = $child.Process.HasExited } catch { $exited = $true }
        if ($exited) {
            $run['Exited'] = $true
            try { $run['ExitCode'] = $child.Process.ExitCode } catch { $run['ExitCode'] = -1 }
        }
    }

    if ($run['Exited']) {
        $run['DrainTicks'] = [int]$run['DrainTicks'] + 1
        if (Test-GuiChildDrained -Child $child) {
            Finish-GuiRun -Child $child -ExitCode ([int]$run['ExitCode']) -WasAborted ([bool]$script:Aborted)
            return
        }
        if ($child['DrainAborted']) {
            Set-GuiStatus -Text 'Stopping log capture...' -Color ([System.Drawing.Color]::DarkOrange)
            return
        }
        if ($run['DrainTicks'] -gt 40 -and -not $run['DrainWarned']) {
            $run['DrainWarned'] = $true
            Add-GuiLogLine -Line '[warn] the log tail is still copying after the drain budget; keeping the window open and the log files locked until it finishes'
            Add-GuiLogLine -Line '[warn] if it never finishes, Cancel offers to stop the log capture (the log will be incomplete)'
            Set-GuiStatus -Text 'Finishing... waiting for the log tail' -Color ([System.Drawing.Color]::DarkOrange)
        }
        return
    }

    if ($script:Cancelling) { return }

    $elapsed = (Get-Date) - $run['StartTime']
    Set-GuiStatus -Text ('Running... {0:00}:{1:00}' -f [int][math]::Floor($elapsed.TotalMinutes), $elapsed.Seconds) -Color ([System.Drawing.Color]::Blue)
}
