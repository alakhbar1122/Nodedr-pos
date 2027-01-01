param()

$ErrorActionPreference = 'Stop'

function Require-Path($Path, $Description) {
    if (-not (Test-Path $Path)) {
        throw "Missing $Description : $Path"
    }
}

function Run-Npm($WorkingDirectory, [string[]]$Arguments) {
    Push-Location $WorkingDirectory
    try {
        & npm.cmd @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw "npm failed in $WorkingDirectory with exit code $LASTEXITCODE"
        }
    }
    finally {
        Pop-Location
    }
}

Write-Host "`n===== MECH GADGETS WINDOWS INSTALLER BUILD =====" -ForegroundColor Cyan

if ($env:OS -ne 'Windows_NT') {
    throw "This build must run on Windows x64, not Linux or Codespaces."
}

if (-not [Environment]::Is64BitOperatingSystem) {
    throw "A 64-bit Windows operating system is required."
}

$NodeArchitecture = (& node -p "process.arch").Trim()
if ($LASTEXITCODE -ne 0 -or $NodeArchitecture -ne 'x64') {
    throw "Install 64-bit Node.js before building. Detected: $NodeArchitecture"
}

$InstallerDir = $PSScriptRoot
$RepoRoot = (Resolve-Path (Join-Path $InstallerDir '..\..')).Path
$BuildRoot = Join-Path $InstallerDir 'build'
$ProjectRoot = Join-Path $BuildRoot 'installer-project'
$PayloadRoot = Join-Path $ProjectRoot 'build\payload'
$AppRoot = Join-Path $ProjectRoot 'build\app'
$OutputRoot = Join-Path $BuildRoot 'dist'

if (Test-Path $BuildRoot) {
    throw "Build workspace already exists: $BuildRoot. Nothing was deleted. Rename or move it yourself after checking its contents."
}

$Required = @(
    'backend\package.json',
    'backend\package-lock.json',
    'backend\prisma',
    'backend\src\desktop\dbtool.js',
    'frontend\package.json',
    'frontend\package-lock.json',
    'packaging\windows-store\shell\main.js',
    'packaging\windows-store\shell\preload.js',
    'packaging\windows-store\shell\lib',
    'packaging\windows-installer\package.json',
    'packaging\windows-installer\electron-builder.yml'
)

foreach ($Item in $Required) {
    Require-Path (Join-Path $RepoRoot $Item) $Item
}

New-Item -ItemType Directory -Path $BuildRoot | Out-Null

try {
    Write-Host "`n[1/8] Preparing isolated workspace..." -ForegroundColor Cyan

    New-Item -ItemType Directory -Force -Path `
        (Join-Path $BuildRoot 'backend'), `
        (Join-Path $BuildRoot 'frontend'), `
        $PayloadRoot, $AppRoot | Out-Null

    $BackendWork = Join-Path $BuildRoot 'backend'
    $FrontendWork = Join-Path $BuildRoot 'frontend'

    foreach ($Item in @('package.json','package-lock.json','prisma','src')) {
        Copy-Item (Join-Path $RepoRoot "backend\$Item") $BackendWork -Recurse
    }

    foreach ($Config in @('prisma.config.js','prisma.config.ts')) {
        $ConfigPath = Join-Path $RepoRoot "backend\$Config"
        if (Test-Path $ConfigPath) {
            Copy-Item $ConfigPath $BackendWork
        }
    }

    Copy-Item (Join-Path $RepoRoot 'frontend\*') $FrontendWork -Recurse

    Write-Host "`n[2/8] Installing backend dependencies..." -ForegroundColor Cyan

    Run-Npm $BackendWork @('ci','--ignore-scripts','--no-audit','--no-fund')

    Write-Host "`n[3/8] Generating Prisma client and native modules..." -ForegroundColor Cyan

    Push-Location $BackendWork
    try {
        $env:DATABASE_URL = 'file:./build-generation-only.db'
        & npx.cmd prisma generate
        if ($LASTEXITCODE -ne 0) { throw "Prisma client generation failed." }

        & npm.cmd rebuild better-sqlite3 usb
        if ($LASTEXITCODE -ne 0) { throw "Native module rebuild failed." }
    }
    finally {
        Remove-Item Env:DATABASE_URL -ErrorAction SilentlyContinue
        Pop-Location
    }

    $GeneratedPrisma = Join-Path $BackendWork 'node_modules\.prisma'
    $PrismaBackup = Join-Path $BuildRoot 'generated-prisma'

    if (Test-Path $GeneratedPrisma) {
        Copy-Item $GeneratedPrisma $PrismaBackup -Recurse
    }

    Run-Npm $BackendWork @('prune','--omit=dev','--no-audit','--no-fund')

    if (Test-Path $PrismaBackup) {
        New-Item -ItemType Directory -Force -Path (Join-Path $BackendWork 'node_modules') | Out-Null
        Copy-Item $PrismaBackup (Join-Path $BackendWork 'node_modules\.prisma') -Recurse -Force
    }

    Write-Host "`n[4/8] Building frontend..." -ForegroundColor Cyan

    Run-Npm $FrontendWork @('ci','--no-audit','--no-fund')

    Push-Location $FrontendWork
    try {
        $env:NODEDR_STORE_BUILD = '1'
        & npm.cmd run build
        if ($LASTEXITCODE -ne 0) { throw "Frontend build failed." }
    }
    finally {
        Remove-Item Env:NODEDR_STORE_BUILD -ErrorAction SilentlyContinue
        Pop-Location
    }

    $Standalone = Join-Path $FrontendWork '.next\standalone'
    Require-Path (Join-Path $Standalone 'server.js') 'Next.js standalone server output'

    Write-Host "`n[5/8] Assembling application payload..." -ForegroundColor Cyan

    $BackendDestination = Join-Path $PayloadRoot 'backend'
    Copy-Item $BackendWork $BackendDestination -Recurse

    $FrontendDestination = Join-Path $PayloadRoot 'frontend'
    Copy-Item $Standalone $FrontendDestination -Recurse

    $StaticSource = Join-Path $FrontendWork '.next\static'
    if (Test-Path $StaticSource) {
        $StaticDestination = Join-Path $FrontendDestination '.next\static'
        New-Item -ItemType Directory -Force -Path $StaticDestination | Out-Null
        Copy-Item (Join-Path $StaticSource '*') $StaticDestination -Recurse -Force
    }

    $PublicSource = Join-Path $FrontendWork 'public'
    if (Test-Path $PublicSource) {
        Copy-Item $PublicSource (Join-Path $FrontendDestination 'public') -Recurse
    }

    $RuntimeDestination = Join-Path $PayloadRoot 'runtime'
    New-Item -ItemType Directory -Force -Path $RuntimeDestination | Out-Null

    $NodeCommand = Get-Command node.exe -ErrorAction Stop
    Copy-Item $NodeCommand.Source (Join-Path $RuntimeDestination 'node.exe')

    Write-Host "`n[6/8] Preparing Electron application..." -ForegroundColor Cyan

    $ShellSource = Join-Path $RepoRoot 'packaging\windows-store\shell'

    foreach ($Item in @('main.js','preload.js','splash.html','lib')) {
        Copy-Item (Join-Path $ShellSource $Item) $AppRoot -Recurse
    }

    $LogoSource = Join-Path $RepoRoot 'frontend\public\logo.png'
    if (!(Test-Path $LogoSource)) { throw "Mech Gadgets logo missing: $LogoSource" }
    Copy-Item $LogoSource (Join-Path $AppRoot 'logo.png') -Force

    $ShellPackage = Get-Content (Join-Path $ShellSource 'package.json') -Raw | ConvertFrom-Json
    $ShellPackage.name = 'mech-gadgets-desktop'
    $ShellPackage.productName = 'Mech Gadgets'
    $ShellPackage.author = 'SWIK TECH'
    $ShellPackage.main = 'main.js'
    $ShellPackage.version = '1.11.0'
    $ShellPackage.devDependencies = @{}
    $ShellPackage | ConvertTo-Json -Depth 20 | Set-Content (Join-Path $AppRoot 'package.json') -Encoding UTF8

    Copy-Item (Join-Path $InstallerDir 'package.json') $ProjectRoot
    Copy-Item (Join-Path $InstallerDir 'package-lock.json') $ProjectRoot
    Copy-Item (Join-Path $InstallerDir 'electron-builder.yml') $ProjectRoot

    Write-Host "`n[7/8] Installing installer tools..." -ForegroundColor Cyan

    Run-Npm $ProjectRoot @('ci','--no-audit','--no-fund')

    Write-Host "`n[8/8] Creating Windows x64 installer..." -ForegroundColor Cyan

    Push-Location $ProjectRoot
    try {
        & npm.cmd run build:win
        if ($LASTEXITCODE -ne 0) { throw "Electron Builder failed." }
    }
    finally {
        Pop-Location
    }

    Write-Host "`n===== BUILD FINISHED =====" -ForegroundColor Green
    Write-Host "Output folder: $OutputRoot"
    Get-ChildItem $OutputRoot -Recurse -File |
        Where-Object { $_.Name -like '*.exe' } |
        Select-Object FullName, Length
}
catch {
    Write-Host "`nBUILD STOPPED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Workspace preserved for inspection: $BuildRoot"
    throw
}
