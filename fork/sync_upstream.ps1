#!/usr/bin/env pwsh
[CmdletBinding()]
param(
    [ValidateSet('main', 'dev')]
    [string]$Branch = 'main',
    [string]$TargetBranch = 'main',
    [string]$UpstreamUrl = 'https://github.com/teikengstudio/XMPlus',
    [switch]$Push,
    [switch]$DryRun,
    [switch]$TriggerIosBuild
)

$ErrorActionPreference = 'Stop'

$ForkOwnedPaths = @(
    '.github/workflows/upstream-sync.yml',
    '.github/workflows/build-ios17-ipa.yml',
    'fork/.gitattributes',
    'fork/sync_upstream.ps1',
    'fork/sync_upstream.sh',
    'fork/ios/configure_ios17.py',
    'fork/ios/patch_ios_runtime.py'
)

function Invoke-Git {
    param([Parameter(Mandatory)][string[]]$ArgsList)
    & git @ArgsList
    if ($LASTEXITCODE -ne 0) {
        throw "git $($ArgsList -join ' ') failed with exit code $LASTEXITCODE"
    }
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$rawRoot = (& git -C $scriptDir rev-parse --show-toplevel 2>$null)
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($rawRoot)) {
    throw 'Must be executed inside the XMPlus git repository.'
}
$repoRoot = $rawRoot.Trim()
Set-Location -LiteralPath $repoRoot

# 1. Check working tree cleanliness (strict for real merge; warn-only for read-only -DryRun)
$status = & git status --porcelain
if ($status) {
    if (-not $DryRun) {
        throw "Working tree is not clean. Commit or stash local changes first.`n$status"
    }
    Write-Host "[DryRun] Note: working tree has uncommitted/untracked entries (read-only check will not modify working tree or index)." -ForegroundColor Yellow
}

# 2. Ensure upstream remote exists
$remotes = & git remote
if ($remotes -notcontains 'upstream') {
    Write-Host "Adding upstream remote -> $UpstreamUrl"
    Invoke-Git @('remote', 'add', 'upstream', $UpstreamUrl)
}

# 3. Fetch latest refs without pushing or pulling upstream v* tags
Write-Host "Fetching origin/$TargetBranch and upstream/$Branch (excluding v* tags)..."
Invoke-Git @('fetch', '--no-tags', 'origin', $TargetBranch)
Invoke-Git @('fetch', '--no-tags', 'upstream', $Branch)

$baseRef = $TargetBranch
if (-not $DryRun) {
    $currentBranch = (& git rev-parse --abbrev-ref HEAD).Trim()
    if ($currentBranch -ne $TargetBranch) {
        Write-Host "Switching branch $currentBranch -> $TargetBranch"
        Invoke-Git @('checkout', $TargetBranch)
    }

    $originBehind = [int](& git rev-list --count "HEAD..origin/$TargetBranch").Trim()
    if ($originBehind -gt 0) {
        Write-Host "Fast-forwarding local $TargetBranch with origin/$TargetBranch ($originBehind commits)..."
        Invoke-Git @('merge', '--ff-only', "origin/$TargetBranch")
    }
    $baseRef = 'HEAD'
}

# 4. Inspect upstream divergence
$behind = [int](& git rev-list --count "$baseRef..upstream/$Branch").Trim()
$ahead  = [int](& git rev-list --count "upstream/$Branch..$baseRef").Trim()
$upstreamSha = (& git rev-parse --short "upstream/$Branch").Trim()

Write-Host "Status vs upstream/$Branch ($upstreamSha): ahead=$ahead, behind=$behind"
if ($behind -eq 0) {
    Write-Host "Already up to date with upstream/$Branch." -ForegroundColor Green
    exit 0
}

Write-Host "`nIncoming upstream commits:" -ForegroundColor Cyan
& git log --oneline "$baseRef..upstream/$Branch"

$workflowChanges = & git diff --name-only "$baseRef...upstream/$Branch" -- .github/workflows/
if ($workflowChanges) {
    Write-Host "`nNote: upstream updated workflow files:" -ForegroundColor Yellow
    $workflowChanges | ForEach-Object { Write-Host "  - $_" }
}

if ($DryRun) {
    Write-Host "`n[DryRun] Testing in-memory 3-way merge via git merge-tree (index & working tree untouched)..." -ForegroundColor Yellow
    $mergeOut = & git merge-tree --write-tree --name-only $baseRef "upstream/$Branch"
    $mergeCode = $LASTEXITCODE
    if ($mergeCode -ne 0) {
        Write-Host "[DryRun] Conflicts detected:" -ForegroundColor Red
        $mergeOut | ForEach-Object { Write-Host "  $_" }
        exit 1
    }
    Write-Host "[DryRun] Clean merge verified (0 conflicts)." -ForegroundColor Green
    exit 0
}

# 5. Perform non-destructive merge
Write-Host "`nMerging upstream/$Branch ($upstreamSha) into $TargetBranch..." -ForegroundColor Cyan
& git merge --no-ff --no-edit -m "chore(sync): merge upstream/$Branch ($upstreamSha)" "upstream/$Branch"
if ($LASTEXITCODE -ne 0) {
    Write-Host "`nMerge conflicts detected in:" -ForegroundColor Red
    & git diff --name-only --diff-filter=U
    Write-Host "Resolve conflicts manually, verify fork/ and .github/workflows/build-ios17-ipa.yml, then run 'git commit'." -ForegroundColor Yellow
    exit 1
}

# 6. Verify all 7 fork-owned files remain intact
foreach ($f in $ForkOwnedPaths) {
    if (-not (Test-Path -LiteralPath $f)) {
        throw "Integrity check failed: fork-owned file missing after merge: $f"
    }
}
Write-Host "Merge succeeded and all $($ForkOwnedPaths.Count) fork-owned files verified intact." -ForegroundColor Green

# 7. Optional push & CI dispatch (never pushes upstream v* tags)
if ($Push) {
    Write-Host "Pushing $TargetBranch to origin (without v* tags)..." -ForegroundColor Cyan
    Invoke-Git @('push', 'origin', $TargetBranch)
    Write-Host "Pushed origin/$TargetBranch successfully." -ForegroundColor Green

    if ($TriggerIosBuild -and (Test-Path -LiteralPath '.github/workflows/build-ios17-ipa.yml')) {
        Write-Host "Dispatching build-ios17-ipa.yml on $TargetBranch..." -ForegroundColor Cyan
        & gh workflow run build-ios17-ipa.yml --ref $TargetBranch
        if ($LASTEXITCODE -ne 0) {
            throw "gh workflow run build-ios17-ipa.yml failed with exit code $LASTEXITCODE"
        }
    }
} else {
    Write-Host "Local merge complete. Review with 'git show --stat HEAD' and run 'git push origin $TargetBranch' when ready." -ForegroundColor Yellow
}
