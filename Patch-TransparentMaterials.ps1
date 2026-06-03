[CmdletBinding()]
param(
    [string]$SbcPath,
    [string]$WorkshopContentRoot,
    [string]$CurrentModRoot,
    [string[]]$PreferredModIds = @('801185519'),
    [switch]$RewriteValidLinks,
    [switch]$NoBackup
)

$scriptPath = Join-Path $PSScriptRoot 'tools\patch_transparent_material_links.ps1'

& $scriptPath `
    -SbcPath $SbcPath `
    -WorkshopContentRoot $WorkshopContentRoot `
    -CurrentModRoot $CurrentModRoot `
    -PreferredModIds $PreferredModIds `
    -RewriteValidLinks:$RewriteValidLinks `
    -NoBackup:$NoBackup
