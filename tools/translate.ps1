<#
Translates a Prince of Persia: Warrior Within exe into C for a native build (Windows, no macOS needed).

  1. Ghidra (headless) analyses the exe and exports the function list  -> work/functions.json
  2. translator/x86toc.py turns every function into C                 -> out_all/*.c
  3. tools/patch_generated.py applies the post-processing patches     -> out_all/*
  4. tools/upx_stub.py translates the packed exe's unpacker stub      -> out_upx/upx_stub.c

Inputs:
  -Exe      the *unpacked* pop2.exe (PrepareGame.bat or upx -d produces it)
  -Packed   the exe as shipped (UPX-packed), optional: lets the app start a packed copy directly
  -Ghidra   Ghidra install folder (ghi_12.x_PUBLIC). Needs Java 25 (Ghidra 12.2's minimum)
  -JavaHome JDK 25 folder; exported as JAVA_HOME for Ghidra

Example:
  .\tools\translate.ps1 -Exe work\pop2.exe -Packed work\pop2_packed.exe `
      -Ghidra C:\tools\ghidra_12.2_PUBLIC -JavaHome C:\tools\jdk-25
#>
param(
    [Parameter(Mandatory = $true)][string]$Exe,
    [string]$Packed,
    [Parameter(Mandatory = $true)][string]$Ghidra,
    [string]$JavaHome,
    [string]$Python = "python",
    [switch]$Retranslate
)

$ErrorActionPreference = "Stop"
$Repo = Split-Path $PSScriptRoot -Parent
$Work = Join-Path $Repo "work"
$OutAll = Join-Path $Repo "out_all"
$OutUpx = Join-Path $Repo "out_upx"
$Funcs = Join-Path $Work "functions.json"
New-Item -ItemType Directory -Force $Work, $OutAll, $OutUpx | Out-Null

function Step($msg) { Write-Host ""; Write-Host "== $msg" -ForegroundColor Cyan }
function Run($exe, [string[]]$argv) {
    $old = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $exe @argv 2>&1 | ForEach-Object { "$_" }
    $ErrorActionPreference = $old
    if ($LASTEXITCODE -ne 0) { throw "$(Split-Path $exe -Leaf) failed (exit code $LASTEXITCODE)" }
}

$Exe = (Resolve-Path $Exe).Path
if ($JavaHome) { $env:JAVA_HOME = (Resolve-Path $JavaHome).Path; $env:PATH = "$env:JAVA_HOME\bin;$env:PATH" }

Step "Ghidra analysis -> functions.json"
if ((Test-Path $Funcs) -and -not $Retranslate) {
    Write-Host "  functions.json exists, keeping it (-Retranslate to redo)"
} else {
    $proj = Join-Path $Work "ghidra_project"
    New-Item -ItemType Directory -Force $proj | Out-Null
    Run (Join-Path $Ghidra "support\analyzeHeadless.bat") @(
        $proj, "recomp", "-import", $Exe, "-overwrite",
        "-scriptPath", (Join-Path $Repo "ghidra"),
        "-postScript", "NameFromAsserts.java", (Join-Path $Work "assert_names.csv"),
        "-postScript", "RecoverRttiClasses.java", (Join-Path $Work "rtti_classes.csv"),
        "-postScript", "ExportFunctions.java", $Funcs)
}

Step "Translate to C"
$stamp = Join-Path $OutAll ".stamp"
$hash = (Get-FileHash $Exe -Algorithm SHA256).Hash.Substring(0, 16).ToLower()
if ((Test-Path $stamp) -and ((Get-Content $stamp -Raw).Trim() -eq $hash) -and -not $Retranslate) {
    Write-Host "  out_all is up to date for this exe"
} else {
    Run $Python @("-I", (Join-Path $Repo "translator\x86toc.py"), $Exe, $Funcs, $OutAll, "--all", "--per-file", "300")
    Run $Python @("-I", (Join-Path $Repo "tools\patch_generated.py"), $OutAll)
    Set-Content -Path $stamp -Value $hash -Encoding ascii
}
Write-Host "  $((Get-ChildItem $OutAll -Filter *.c).Count) generated C files in out_all\"

Step "UPX unpacker stub"
$upxC = Join-Path $OutUpx "upx_stub.c"
$upxNew = "$upxC.new"
if ($Packed) {
    Run $Python @("-I", (Join-Path $Repo "tools\upx_stub.py"), (Resolve-Path $Packed).Path, $Exe, $upxNew)
} else {
    Run $Python @("-I", (Join-Path $Repo "tools\upx_stub.py"), "--none", $upxNew)
}
Move-Item -Force $upxNew $upxC

Write-Host ""
Write-Host "Done." -ForegroundColor Green
Write-Host "  functions.json : $Funcs"
Write-Host "  generated C    : $OutAll"
Write-Host "  upx stub       : $upxC"
Write-Host "Next: build with ios/CMakeLists.txt (see ios/README.md)."
