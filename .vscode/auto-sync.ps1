$ErrorActionPreference = 'Stop'

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location -LiteralPath $repositoryRoot

$gitDirectory = (Join-Path $repositoryRoot '.git') + [System.IO.Path]::DirectorySeparatorChar
$watcher = New-Object System.IO.FileSystemWatcher
$watcher.Path = $repositoryRoot
$watcher.IncludeSubdirectories = $true
$watcher.NotifyFilter = [System.IO.NotifyFilters]'FileName, DirectoryName, LastWrite'
$watcher.InternalBufferSize = 32768

$eventNames = @('Changed', 'Created', 'Deleted', 'Renamed')
$sourceIdentifiers = @()
foreach ($eventName in $eventNames) {
    $sourceIdentifier = "BrokiAutoSync.$eventName"
    Register-ObjectEvent -InputObject $watcher -EventName $eventName -SourceIdentifier $sourceIdentifier | Out-Null
    $sourceIdentifiers += $sourceIdentifier
}

function Sync-Changes {
    $status = & git status --porcelain --untracked-files=normal 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git status failed: $($status -join [Environment]::NewLine)"
    }
    if (-not $status) {
        Write-Host 'No versioned changes to sync.'
        return
    }

    $addOutput = & git add --all 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git add failed: $($addOutput -join [Environment]::NewLine)"
    }

    & git diff --cached --quiet
    $diffExitCode = $LASTEXITCODE
    if ($diffExitCode -eq 0) {
        Write-Host 'No staged changes to sync.'
        return
    }
    if ($diffExitCode -ne 1) {
        throw 'git diff --cached failed.'
    }

    Write-Host 'Creating an automatic commit...'
    $commitOutput = & git commit -m 'Auto-sync changes' 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git commit failed: $($commitOutput -join [Environment]::NewLine)"
    }

    Write-Host 'Pushing changes to GitHub...'
    $pushOutput = & git push 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "git push failed: $($pushOutput -join [Environment]::NewLine)"
    }
    Write-Host ($pushOutput -join [Environment]::NewLine)
}

try {
    $watcher.EnableRaisingEvents = $true
    Write-Output 'Auto-sync watcher running.'

    $lastChange = Get-Date
    while ($true) {
        Wait-Event -Timeout 1 | Out-Null
        $events = Get-Event | Where-Object { $sourceIdentifiers -contains $_.SourceIdentifier }
        foreach ($event in $events) {
            $eventPath = $event.SourceEventArgs.FullPath
            if (-not $eventPath.StartsWith($gitDirectory, [System.StringComparison]::OrdinalIgnoreCase)) {
                $lastChange = Get-Date
            }
            Remove-Event -EventIdentifier $event.EventIdentifier
        }

        if ($lastChange -and ((Get-Date) - $lastChange).TotalSeconds -ge 5) {
            $lastChange = $null
            Sync-Changes
        }
    }
}
finally {
    $watcher.EnableRaisingEvents = $false
    $watcher.Dispose()
    foreach ($sourceIdentifier in $sourceIdentifiers) {
        Unregister-Event -SourceIdentifier $sourceIdentifier -ErrorAction SilentlyContinue
    }
    Write-Output 'Auto-sync watcher stopped.'
}
