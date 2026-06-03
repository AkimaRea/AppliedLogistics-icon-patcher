[CmdletBinding()]
param(
    [string]$ConfigPath,
    [string]$OutputFile,
    [string[]]$AdditionalScanRoot = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $PSScriptRoot 'tools\icon_material_sources.psd1'
}

if ([string]::IsNullOrWhiteSpace($OutputFile)) {
    $OutputFile = Join-Path $PSScriptRoot 'Data\TransparentMaterials.sbc'
}

$generatorPath = Join-Path $PSScriptRoot 'tools\generate_transparent_icon_materials.ps1'

if (-not (Test-Path -LiteralPath $generatorPath)) {
    throw "Generator script not found: $generatorPath"
}

& $generatorPath `
    -ConfigPath $ConfigPath `
    -OutputFile $OutputFile `
    -AdditionalScanRoot $AdditionalScanRoot
