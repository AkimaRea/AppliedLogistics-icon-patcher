param(
    [string]$ConfigPath,
    [string]$OutputFile,
    [string[]]$AdditionalScanRoot = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
    $ConfigPath = Join-Path $PSScriptRoot 'icon_material_sources.psd1'
}

if ([string]::IsNullOrWhiteSpace($OutputFile)) {
    $OutputFile = Join-Path $repoRoot 'Data\TransparentMaterials.sbc'
}

function Get-ConfigValue($object, [string]$name, $defaultValue = $null) {
    if ($null -eq $object) {
        return $defaultValue
    }

    if ($object -is [System.Collections.IDictionary]) {
        if ($object.Contains($name)) {
            return $object[$name]
        }

        return $defaultValue
    }

    $property = $object.PSObject.Properties[$name]
    if ($null -ne $property) {
        return $property.Value
    }

    return $defaultValue
}

function Get-MaterialSubtypeId([string]$typeId, [string]$subtypeId) {
    if ([string]::IsNullOrWhiteSpace($typeId) -or [string]::IsNullOrWhiteSpace($subtypeId)) {
        return $null
    }

    $normalizedTypeId = $typeId.Trim()
    if ($normalizedTypeId.StartsWith("MyObjectBuilder_", [System.StringComparison]::Ordinal)) {
        $normalizedTypeId = $normalizedTypeId.Substring("MyObjectBuilder_".Length)
    }

    return "Icon_{0}_{1}" -f $normalizedTypeId, $subtypeId.Trim()
}

function Normalize-TexturePath([string]$iconPath) {
    if ([string]::IsNullOrWhiteSpace($iconPath)) {
        return $null
    }

    $normalizedPath = $iconPath.Trim().Replace('/', '\')
    if (-not $normalizedPath.StartsWith("Textures\", [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }

    $extension = [System.IO.Path]::GetExtension($normalizedPath)
    if ([string]::IsNullOrWhiteSpace($extension)) {
        return $null
    }

    if (-not $extension.Equals(".dds", [System.StringComparison]::OrdinalIgnoreCase) `
        -and -not $extension.Equals(".png", [System.StringComparison]::OrdinalIgnoreCase)) {
        return $null
    }

    return $normalizedPath.Substring(0, $normalizedPath.Length - $extension.Length) + $extension.ToLowerInvariant()
}

function Get-DefinitionEntries([string]$filePath) {
    try {
        [xml]$xml = Get-Content -LiteralPath $filePath
    }
    catch {
        return @()
    }

    $results = New-Object System.Collections.Generic.List[object]
    $nodes = $xml.SelectNodes("//*[Id and (Icon or Icons/string)]")
    if ($nodes -eq $null) {
        return @()
    }

    foreach ($node in $nodes) {
        $idNode = $node.SelectSingleNode("Id")
        if ($idNode -eq $null) {
            continue
        }

        $typeIdNode = $idNode.SelectSingleNode("TypeId")
        $subtypeIdNode = $idNode.SelectSingleNode("SubtypeId")
        if ($typeIdNode -eq $null -or $subtypeIdNode -eq $null) {
            continue
        }

        $iconNodes = $node.SelectNodes("Icon|Icons/string")
        if ($iconNodes -eq $null) {
            continue
        }

        foreach ($iconNode in $iconNodes) {
            $normalizedTexturePath = Normalize-TexturePath $iconNode.InnerText
            if ([string]::IsNullOrWhiteSpace($normalizedTexturePath)) {
                continue
            }

            $results.Add([pscustomobject]@{
                TypeId = $typeIdNode.InnerText.Trim()
                SubtypeId = $subtypeIdNode.InnerText.Trim()
                IconPath = $normalizedTexturePath
            })

            break
        }
    }

    return $results
}

function Resolve-PathFromRoot([string]$path, [string]$basePath) {
    if ([string]::IsNullOrWhiteSpace($path)) {
        return $null
    }

    if ([System.IO.Path]::IsPathRooted($path)) {
        return $path
    }

    return [System.IO.Path]::GetFullPath((Join-Path $basePath $path))
}

function Get-WorkshopModRoot([string]$workshopContentRoot, [string]$modId) {
    if ([string]::IsNullOrWhiteSpace($modId)) {
        return $null
    }

    return Join-Path $workshopContentRoot $modId.Trim()
}

function Get-LocalModRoot([string]$localModsRoot, [string]$modId) {
    if ([string]::IsNullOrWhiteSpace($modId)) {
        return $null
    }

    return Join-Path $localModsRoot $modId.Trim()
}

function Test-ModHasIconAssets([string]$rootPath) {
    if ([string]::IsNullOrWhiteSpace($rootPath) -or -not (Test-Path -LiteralPath $rootPath)) {
        return $false
    }

    $definitionRoot = Join-Path $rootPath 'Data'
    $textureRoot = Join-Path $rootPath 'Textures'
    return (Test-Path -LiteralPath $definitionRoot) -and (Test-Path -LiteralPath $textureRoot)
}

function Get-ExcludeSet($values) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($value in @($values)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) {
            [void]$set.Add(([string]$value).Trim())
        }
    }

    return $set
}

function Add-ModSourceFromRoot($sources, [string]$rootPath, [string]$sourceType, $excludeModIds) {
    if ([string]::IsNullOrWhiteSpace($rootPath) -or -not (Test-Path -LiteralPath $rootPath)) {
        return
    }

    Get-ChildItem -LiteralPath $rootPath -Directory | ForEach-Object {
        $modId = $_.Name
        if ($excludeModIds.Contains($modId)) {
            return
        }

        if (-not (Test-ModHasIconAssets $_.FullName)) {
            return
        }

        $sources.Add([pscustomobject]@{
            Name = "$sourceType $modId"
            Enabled = $true
            Type = 'DirectPath'
            ModId = $modId
            RootPath = $_.FullName
        }) | Out-Null
    }
}

function Get-AutoDiscoveredSources($config) {
    $sources = New-Object System.Collections.Generic.List[object]
    $autoDiscover = Get-ConfigValue $config 'AutoDiscover'
    $additionalRootValues = New-Object System.Collections.Generic.List[string]

    if ($null -ne $autoDiscover) {
        $workshopConfig = Get-ConfigValue $autoDiscover 'Workshop'
        if ([bool](Get-ConfigValue $workshopConfig 'Enabled' $false)) {
            $workshopRoot = [string](Get-ConfigValue $config 'WorkshopContentRoot')
            $excludeModIds = Get-ExcludeSet (Get-ConfigValue $workshopConfig 'ExcludeModIds' @())
            Add-ModSourceFromRoot $sources $workshopRoot 'Workshop' $excludeModIds
        }

        $localModConfig = Get-ConfigValue $autoDiscover 'LocalMod'
        if ([bool](Get-ConfigValue $localModConfig 'Enabled' $false)) {
            $localModsRoot = [string](Get-ConfigValue $config 'LocalModsRoot')
            $excludeModIds = Get-ExcludeSet (Get-ConfigValue $localModConfig 'ExcludeModIds' @())
            Add-ModSourceFromRoot $sources $localModsRoot 'LocalMod' $excludeModIds
        }

        foreach ($configuredRoot in @(Get-ConfigValue $autoDiscover 'AdditionalRoots' @())) {
            if (-not [string]::IsNullOrWhiteSpace([string]$configuredRoot)) {
                $additionalRootValues.Add([string]$configuredRoot) | Out-Null
            }
        }
    }

    foreach ($additionalRoot in $AdditionalScanRoot) {
        if (-not [string]::IsNullOrWhiteSpace($additionalRoot)) {
            $additionalRootValues.Add($additionalRoot) | Out-Null
        }
    }

    $additionalRootIndex = 0
    foreach ($additionalRoot in $additionalRootValues) {
        $resolvedRoot = Resolve-PathFromRoot $additionalRoot $repoRoot
        $excludeModIds = Get-ExcludeSet @()
        Add-ModSourceFromRoot $sources $resolvedRoot ("ExtraRoot{0}" -f $additionalRootIndex) $excludeModIds
        $additionalRootIndex++
    }

    return $sources
}

function Resolve-SourceRoots($config, $source) {
    $type = [string](Get-ConfigValue $source 'Type')
    switch ($type) {
        'BaseGame' {
            $textureModId = [string](Get-ConfigValue $source 'TextureModId')
            $textureRoot = Get-WorkshopModRoot (Get-ConfigValue $config 'WorkshopContentRoot') $textureModId
            $contentRoot = Split-Path -Parent (Get-ConfigValue $config 'SpaceEngineersContentData')
            return [pscustomobject]@{
                SourceType = $type
                DefinitionRoot = Get-ConfigValue $config 'SpaceEngineersContentData'
                ContentRoot = $contentRoot
                TextureRoot = $textureRoot
                TextureModId = $textureModId
            }
        }
        'Workshop' {
            $modId = [string](Get-ConfigValue $source 'ModId')
            $explicitTextureModId = [string](Get-ConfigValue $source 'TextureModId')
            $textureModId = if ([string]::IsNullOrWhiteSpace($explicitTextureModId)) { $modId } else { $explicitTextureModId }
            $definitionRoot = Join-Path (Get-WorkshopModRoot (Get-ConfigValue $config 'WorkshopContentRoot') $modId) 'Data'
            $textureRoot = Get-WorkshopModRoot (Get-ConfigValue $config 'WorkshopContentRoot') $textureModId
            $contentRoot = Split-Path -Parent (Get-ConfigValue $config 'SpaceEngineersContentData')
            return [pscustomobject]@{
                SourceType = $type
                DefinitionRoot = $definitionRoot
                ContentRoot = $contentRoot
                TextureRoot = $textureRoot
                TextureModId = $textureModId
            }
        }
        'LocalMod' {
            $modId = [string](Get-ConfigValue $source 'ModId')
            $explicitTextureModId = [string](Get-ConfigValue $source 'TextureModId')
            $textureModId = if ([string]::IsNullOrWhiteSpace($explicitTextureModId)) { $modId } else { $explicitTextureModId }
            $definitionRoot = Join-Path (Get-LocalModRoot (Get-ConfigValue $config 'LocalModsRoot') $modId) 'Data'
            $textureRoot = Get-LocalModRoot (Get-ConfigValue $config 'LocalModsRoot') $textureModId
            $contentRoot = Split-Path -Parent (Get-ConfigValue $config 'SpaceEngineersContentData')
            return [pscustomobject]@{
                SourceType = $type
                DefinitionRoot = $definitionRoot
                ContentRoot = $contentRoot
                TextureRoot = $textureRoot
                TextureModId = $textureModId
            }
        }
        'DirectPath' {
            $rootPath = Resolve-PathFromRoot ([string](Get-ConfigValue $source 'RootPath')) $repoRoot
            $modId = [string](Get-ConfigValue $source 'ModId')
            $contentRoot = Split-Path -Parent (Get-ConfigValue $config 'SpaceEngineersContentData')
            return [pscustomobject]@{
                SourceType = $type
                DefinitionRoot = Join-Path $rootPath 'Data'
                ContentRoot = $contentRoot
                TextureRoot = $rootPath
                TextureModId = $modId
            }
        }
        default {
            throw "Unsupported source type '$type' in $ConfigPath"
        }
    }
}

function Resolve-TextureLocation($resolvedRoots, [string]$iconPath) {
    $overrideTexturePath = Join-Path $resolvedRoots.TextureRoot $iconPath
    if (Test-Path -LiteralPath $overrideTexturePath) {
        return [pscustomobject]@{
            AbsoluteTexturePath = $overrideTexturePath
            OutputTexturePath = "..\{0}\{1}" -f $resolvedRoots.TextureModId, $iconPath
            ResolutionKind = 'OverrideMod'
        }
    }

    if (-not [string]::IsNullOrWhiteSpace([string]$resolvedRoots.ContentRoot)) {
        $vanillaTexturePath = Join-Path $resolvedRoots.ContentRoot $iconPath
        if (Test-Path -LiteralPath $vanillaTexturePath) {
            return [pscustomobject]@{
                AbsoluteTexturePath = $vanillaTexturePath
                OutputTexturePath = $iconPath
                ResolutionKind = 'VanillaContent'
            }
        }
    }

    return $null
}

function Convert-TransparentMaterialNodeToXml([xml]$ownerDocument, $node) {
    return $node.OuterXml
}

function Build-TransparentMaterialXml([string]$subtypeId, [string]$texturePath) {
@"
        <TransparentMaterial>
            <Id>
                <TypeId>TransparentMaterialDefinition</TypeId>
                <SubtypeId>$subtypeId</SubtypeId>
            </Id>
            <AlphaMistingEnable>false</AlphaMistingEnable>
            <AlphaSaturation>1</AlphaSaturation>
            <CanBeAffectedByOtherLights>false</CanBeAffectedByOtherLights>
            <IgnoreDepth>false</IgnoreDepth>
            <SoftParticleDistanceScale>1</SoftParticleDistanceScale>
            <Texture>$texturePath</Texture>
            <UseAtlas>false</UseAtlas>
            <Color>
                <X>1</X>
                <Y>1</Y>
                <Z>1</Z>
                <W>1</W>
            </Color>
            <UVOffset>
                <X>0</X>
                <Y>0</Y>
            </UVOffset>
            <UVSize>
                <X>1</X>
                <Y>1</Y>
            </UVSize>
        </TransparentMaterial>
"@
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "Config file not found: $ConfigPath"
}

$config = Import-PowerShellDataFile -Path $ConfigPath
$OutputFile = Resolve-PathFromRoot $OutputFile $repoRoot
$allSources = New-Object System.Collections.Generic.List[object]
foreach ($source in @(Get-ConfigValue $config 'Sources' @())) {
    $allSources.Add($source) | Out-Null
}
foreach ($source in Get-AutoDiscoveredSources $config) {
    $allSources.Add($source) | Out-Null
}

$materialXmlBySubtype = New-Object 'System.Collections.Generic.Dictionary[string, string]' ([System.StringComparer]::OrdinalIgnoreCase)
$generatedBySubtype = New-Object 'System.Collections.Generic.Dictionary[string, string]' ([System.StringComparer]::OrdinalIgnoreCase)

if (Test-Path -LiteralPath $OutputFile) {
    try {
        [xml]$existingXml = Get-Content -LiteralPath $OutputFile
        $existingNodes = $existingXml.SelectNodes('/Definitions/TransparentMaterials/TransparentMaterial')
        if ($existingNodes -ne $null) {
            foreach ($node in $existingNodes) {
                $subtypeNode = $node.SelectSingleNode('Id/SubtypeId')
                if ($subtypeNode -eq $null -or [string]::IsNullOrWhiteSpace($subtypeNode.InnerText)) {
                    continue
                }

                $materialXmlBySubtype[$subtypeNode.InnerText.Trim()] = Convert-TransparentMaterialNodeToXml $existingXml $node
            }
        }
    }
    catch {
        throw "Failed to parse existing TransparentMaterials file '$OutputFile': $($_.Exception.Message)"
    }
}

$sourceSummaries = New-Object System.Collections.Generic.List[object]

foreach ($source in $allSources) {
    if (-not [bool](Get-ConfigValue $source 'Enabled' $false)) {
        continue
    }

    $resolvedRoots = Resolve-SourceRoots $config $source
    if (-not (Test-Path -LiteralPath $resolvedRoots.DefinitionRoot)) {
        throw "Definition root not found for source '$([string](Get-ConfigValue $source 'Name' 'Unnamed source'))': $($resolvedRoots.DefinitionRoot)"
    }
    if (-not (Test-Path -LiteralPath $resolvedRoots.TextureRoot)) {
        throw "Texture root not found for source '$([string](Get-ConfigValue $source 'Name' 'Unnamed source'))': $($resolvedRoots.TextureRoot)"
    }

    $sourceAdded = 0
    $sourceReplaced = 0
    $sourceSkipped = 0

    Get-ChildItem -Path $resolvedRoots.DefinitionRoot -Recurse -Filter *.sbc | ForEach-Object {
        foreach ($entry in Get-DefinitionEntries $_.FullName) {
            $materialSubtypeId = Get-MaterialSubtypeId $entry.TypeId $entry.SubtypeId
            if ([string]::IsNullOrWhiteSpace($materialSubtypeId)) {
                $sourceSkipped++
                continue
            }

            $textureLocation = Resolve-TextureLocation $resolvedRoots $entry.IconPath
            if ($null -eq $textureLocation) {
                $sourceSkipped++
                continue
            }

            $materialXml = Build-TransparentMaterialXml $materialSubtypeId $textureLocation.OutputTexturePath

            if ($generatedBySubtype.ContainsKey($materialSubtypeId) -and $textureLocation.ResolutionKind -eq 'VanillaContent') {
                $sourceSkipped++
                continue
            }

            if ($generatedBySubtype.ContainsKey($materialSubtypeId)) {
                $sourceReplaced++
            }
            else {
                $sourceAdded++
            }

            $generatedBySubtype[$materialSubtypeId] = [string](Get-ConfigValue $source 'Name' 'Unnamed source')
            $materialXmlBySubtype[$materialSubtypeId] = $materialXml
        }
    }

    $sourceSummaries.Add([pscustomobject]@{
        Name = [string](Get-ConfigValue $source 'Name' 'Unnamed source')
        Added = $sourceAdded
        Replaced = $sourceReplaced
        Skipped = $sourceSkipped
    }) | Out-Null
}

$builder = New-Object System.Text.StringBuilder
[void]$builder.AppendLine('<?xml version="1.0"?>')
[void]$builder.AppendLine('<Definitions xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">')
[void]$builder.AppendLine('    <TransparentMaterials>')

foreach ($entry in ($materialXmlBySubtype.GetEnumerator() | Sort-Object Name)) {
    [void]$builder.AppendLine($entry.Value)
}

[void]$builder.AppendLine('    </TransparentMaterials>')
[void]$builder.AppendLine('</Definitions>')

$directory = Split-Path -Parent $OutputFile
if (-not (Test-Path -LiteralPath $directory)) {
    New-Item -ItemType Directory -Path $directory | Out-Null
}

[System.IO.File]::WriteAllText($OutputFile, $builder.ToString(), [System.Text.Encoding]::UTF8)

$summaryText = @($sourceSummaries | ForEach-Object {
    "{0}: +{1}, replaced {2}, skipped {3}" -f $_.Name, $_.Added, $_.Replaced, $_.Skipped
})

Write-Output ("Generated/merged {0} transparent icon materials into {1}" -f $materialXmlBySubtype.Count, $OutputFile)
if ($summaryText.Count -gt 0) {
    Write-Output ($summaryText -join [Environment]::NewLine)
}
