param (
    [string]$TargetDirectory = ".",
    [switch]$DeleteSafe,
    [switch]$PushUnpushed,
    [switch]$Quick
)

# Safety Guard
if ($Quick -and $DeleteSafe) {
    Write-Error "SAFETY VIOLATION: You cannot use -DeleteSafe with -Quick."
    return
}

$FullPath = Convert-Path $TargetDirectory

# 1. Scanning Phase
Write-Progress -Activity "Git Cleanup" -Status "Scanning for repositories in $FullPath..." -PercentComplete 0
$gitDirs = Get-ChildItem -Path $FullPath -Recurse -Filter ".git" -Directory -Force -ErrorAction SilentlyContinue

$results = @()
$count = 0
$total = $gitDirs.Count

foreach ($dir in $gitDirs) {
    $count++
    $repoPath = $dir.Parent.FullName
    
    Write-Progress -Activity "Git Cleanup" -Status "Processing ($count / $total): $repoPath" -PercentComplete (($count / $total) * 100)

    # Initialize variables
    $reasons = @()
    $state = "Unknown"
    $remoteUrl = "Unknown"
    $hasRemote = $false
    $actionLog = @() 

    try {
        Push-Location $repoPath -ErrorAction Stop
        
        try {
            $state = "Safe to delete"
            $global:LASTEXITCODE = 0

            # --- PHASE 1: HEALTH CHECK (Status) ---
            $status = git -c safe.directory=* status --porcelain 2>$null
            if ($LASTEXITCODE -ne 0) {
                $state = "Action Required"
                $reasons += "Git Error (Corrupt / Not a Repo)"
                continue
            }

            if ($status) { $reasons += "Uncommitted changes" }

            # --- PHASE 2: REMOTE CONFIGURATION ---
            $remoteUrl = git -c safe.directory=* config --get remote.origin.url 2>$null
            $hasRemote = -not [string]::IsNullOrWhiteSpace($remoteUrl)

            # --- PHASE 3: CHECK UNPUSHED ---
            $unpushed = $null
            
            if ($hasRemote) {
                $unpushed = git -c safe.directory=* log --branches --not --remotes --oneline 2>$null
                
                if ($PushUnpushed -and $unpushed) {
                    # UPDATED: Use --all to push every local branch, not just the current one
                    git -c safe.directory=* push --all 2>$null
                    
                    if ($LASTEXITCODE -eq 0) {
                        $actionLog += "Pushed Changes"
                    }
                    else {
                        $actionLog += "Push Failed"
                    }
                    
                    # Re-evaluate after push
                    $unpushed = git -c safe.directory=* log --branches --not --remotes --oneline 2>$null
                }

                if ($unpushed) { $reasons += "Unpushed commits" }
            }
            else {
                $reasons += "No Remote Configured"
            }

            # --- PHASE 4: REMOTE VERIFICATION (Network) ---
            if (-not $Quick -and $hasRemote -and $reasons.Count -eq 0) {
                try {
                    git -c safe.directory=* fetch -p -q 2>$null
                    $mergedRemotes = git -c safe.directory=* branch -r --contains HEAD 2>$null
                    
                    if (-not $mergedRemotes) {
                        $reasons += "Commit not found on remote"
                    }
                }
                catch {
                    $reasons += "Network Error"
                }
            }
            elseif ($Quick -and $reasons.Count -eq 0) {
                $state = "Clean (Not Verified)"
            }

            if ($reasons.Count -gt 0) {
                $state = "Action Required"
            }
        }
        catch {
            $state = "Script Error"
            $reasons += "Logic Error: $_"
        }
    }
    catch {
        $state = "Access Denied"
        continue
    }
    finally {
        # CRITICAL: Leave directory before delete
        Pop-Location
    }

    # --- PHASE 5: DELETE (Performed Outside the Folder) ---
    if ($state -eq "Safe to delete" -and $DeleteSafe) {
        try {
            Remove-Item -Path $repoPath -Recurse -Force -ErrorAction Stop
            $state = "Deleted"
        }
        catch {
            $state = "Delete Failed"
            $reasons += "File Locked/In Use"
        }
    }

    if ($actionLog.Count -gt 0) {
        $reasons += $actionLog
    }

    $results += [PSCustomObject]@{
        Path    = $repoPath
        Remote  = if ($hasRemote) { $remoteUrl } else { "No Remote" }
        State   = $state
        Details = $reasons -join ", "
    }
}

Write-Progress -Activity "Git Cleanup" -Completed
$results | Format-Table -AutoSize