[CmdletBinding()]
param(
    [string]$SbcPath,
    [string]$WorkshopContentRoot,
    [string]$CurrentModRoot,
    [string[]]$PreferredModIds = @(),
    [switch]$RewriteValidLinks,
    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot

function Normalize-SePath {
    param(
        [AllowNull()]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $null
    }

    return $Path.Trim().Replace('/', '\')
}

function Get-CurrentModId {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ModRoot
    )

    return Split-Path -Leaf $ModRoot
}

function Resolve-DefaultWorkshopContentRoot {
    param(
        [string]$ModRoot
    )

    if (-not [string]::IsNullOrWhiteSpace($ModRoot)) {
        $parent = Split-Path -Parent $ModRoot
        if (-not [string]::IsNullOrWhiteSpace($parent) -and (Test-Path -LiteralPath $parent)) {
            return $parent
        }
    }

    return 'F:\SteamLibrary\steamapps\workshop\content\244850'
}

function Parse-TextureReference {
    param(
        [AllowNull()]
        [string]$TextureValue
    )

    $normalized = Normalize-SePath $TextureValue
    if ([string]::IsNullOrWhiteSpace($normalized)) {
        return $null
    }

    $workshopPattern = '^\.\.\\(?<modId>\d+)\\(?<relative>Textures\\.+)$'
    $selfPattern = '^(?<relative>Textures\\.+)$'

    $workshopMatch = [regex]::Match($normalized, $workshopPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($workshopMatch.Success) {
        return [pscustomobject]@{
            ModId = $workshopMatch.Groups['modId'].Value
            RelativePath = $workshopMatch.Groups['relative'].Value
            NormalizedPath = $normalized
        }
    }

    $selfMatch = [regex]::Match($normalized, $selfPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($selfMatch.Success) {
        return [pscustomobject]@{
            ModId = $null
            RelativePath = $selfMatch.Groups['relative'].Value
            NormalizedPath = $normalized
        }
    }

    return [pscustomobject]@{
        ModId = $null
        RelativePath = $normalized
        NormalizedPath = $normalized
    }
}

function Get-AbsoluteTexturePath {
    param(
        [Parameter(Mandatory = $true)]
        [pscustomobject]$Reference,
        [Parameter(Mandatory = $true)]
        [string]$WorkshopRoot,
        [Parameter(Mandatory = $true)]
        [string]$CurrentRoot
    )

    if (-not [string]::IsNullOrWhiteSpace($Reference.ModId)) {
        return Join-Path (Join-Path $WorkshopRoot $Reference.ModId) $Reference.RelativePath
    }

    return Join-Path $CurrentRoot $Reference.RelativePath
}

function Get-CandidateModIds {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WorkshopRoot,
        [Parameter(Mandatory = $true)]
        [string]$CurrentModId,
        [AllowNull()]
        [string]$CurrentReferenceModId,
        [string[]]$PreferredIds
    )

    $ordered = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($candidate in @($CurrentModId) + @($CurrentReferenceModId) + @($PreferredIds)) {
        if (-not [string]::IsNullOrWhiteSpace($candidate) -and $seen.Add($candidate)) {
            $ordered.Add($candidate) | Out-Null
        }
    }

    Get-ChildItem -LiteralPath $WorkshopRoot -Directory | ForEach-Object {
        if ($seen.Add($_.Name)) {
            $ordered.Add($_.Name) | Out-Null
        }
    }

    return $ordered
}

function Find-ValidTextureReference {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RelativePath,
        [Parameter(Mandatory = $true)]
        [string]$WorkshopRoot,
        [Parameter(Mandatory = $true)]
        [string]$CurrentModId,
        [AllowNull()]
        [string]$CurrentReferenceModId,
        [string[]]$PreferredIds
    )

    foreach ($candidateModId in Get-CandidateModIds -WorkshopRoot $WorkshopRoot -CurrentModId $CurrentModId -CurrentReferenceModId $CurrentReferenceModId -PreferredIds $PreferredIds) {
        $candidateRoot = Join-Path $WorkshopRoot $candidateModId
        if (-not (Test-Path -LiteralPath $candidateRoot)) {
            continue
        }

        $candidateTexture = Join-Path $candidateRoot $RelativePath
        if (Test-Path -LiteralPath $candidateTexture) {
            return [pscustomobject]@{
                ModId = $candidateModId
                RelativePath = $RelativePath
                TexturePath = "..\{0}\{1}" -f $candidateModId, $RelativePath
                AbsolutePath = $candidateTexture
            }
        }
    }

    return $null
}

if ([string]::IsNullOrWhiteSpace($CurrentModRoot)) {
    $CurrentModRoot = $repoRoot
}

$CurrentModRoot = [System.IO.Path]::GetFullPath($CurrentModRoot)

if ([string]::IsNullOrWhiteSpace($WorkshopContentRoot)) {
    $WorkshopContentRoot = Resolve-DefaultWorkshopContentRoot -ModRoot $CurrentModRoot
}

$WorkshopContentRoot = [System.IO.Path]::GetFullPath($WorkshopContentRoot)

if ([string]::IsNullOrWhiteSpace($SbcPath)) {
    $SbcPath = Join-Path $CurrentModRoot 'Data\TransparentMaterials.sbc'
}

$SbcPath = [System.IO.Path]::GetFullPath($SbcPath)

if (-not (Test-Path -LiteralPath $SbcPath)) {
    throw "Transparent materials file not found: $SbcPath"
}

if (-not (Test-Path -LiteralPath $WorkshopContentRoot)) {
    throw "Workshop content root not found: $WorkshopContentRoot"
}

$currentModId = Get-CurrentModId -ModRoot $CurrentModRoot

[xml]$xml = Get-Content -LiteralPath $SbcPath
$nodes = $xml.SelectNodes('/Definitions/TransparentMaterials/TransparentMaterial')
if ($nodes -eq $null) {
    throw "No TransparentMaterial nodes found in $SbcPath"
}

$updatedCount = 0
$alreadyValidCount = 0
$missingCount = 0
$unchangedInvalidCount = 0
$samples = New-Object System.Collections.Generic.List[string]

foreach ($node in $nodes) {
    $textureNode = $node.SelectSingleNode('Texture')
    if ($textureNode -eq $null) {
        continue
    }

    $reference = Parse-TextureReference -TextureValue $textureNode.InnerText
    if ($null -eq $reference -or [string]::IsNullOrWhiteSpace($reference.RelativePath)) {
        $missingCount++
        continue
    }

    $currentAbsolutePath = Get-AbsoluteTexturePath -Reference $reference -WorkshopRoot $WorkshopContentRoot -CurrentRoot $CurrentModRoot
    $currentExists = Test-Path -LiteralPath $currentAbsolutePath

    if ($currentExists -and -not $RewriteValidLinks.IsPresent) {
        $alreadyValidCount++
        continue
    }

    $replacement = Find-ValidTextureReference `
        -RelativePath $reference.RelativePath `
        -WorkshopRoot $WorkshopContentRoot `
        -CurrentModId $currentModId `
        -CurrentReferenceModId $reference.ModId `
        -PreferredIds $PreferredModIds

    if ($null -eq $replacement) {
        if (-not $currentExists) {
            $unchangedInvalidCount++
        }
        else {
            $alreadyValidCount++
        }

        continue
    }

    $newPath = $replacement.TexturePath
    $oldPath = Normalize-SePath $textureNode.InnerText
    if ($oldPath -ieq $newPath) {
        $alreadyValidCount++
        continue
    }

    $textureNode.InnerText = $newPath
    $updatedCount++

    if ($samples.Count -lt 10) {
        $samples.Add("$oldPath -> $newPath") | Out-Null
    }
}

if ($updatedCount -gt 0) {
    if (-not $NoBackup.IsPresent) {
        Copy-Item -LiteralPath $SbcPath -Destination ($SbcPath + '.bak') -Force
    }

    $xml.Save($SbcPath)
}

Write-Output ("Patched file: {0}" -f $SbcPath)
Write-Output ("Updated links: {0}" -f $updatedCount)
Write-Output ("Already valid: {0}" -f $alreadyValidCount)
Write-Output ("Missing/unsupported texture tags: {0}" -f $missingCount)
Write-Output ("Still unresolved: {0}" -f $unchangedInvalidCount)

if ($samples.Count -gt 0) {
    Write-Output 'Examples:'
    $samples | ForEach-Object { Write-Output $_ }
}
