@{
    SpaceEngineersContentData = 'F:\SteamLibrary\steamapps\common\SpaceEngineers\Content\Data'
    WorkshopContentRoot = 'F:\SteamLibrary\steamapps\workshop\content\244850'
    LocalModsRoot = 'C:\Users\Akima\AppData\Roaming\SpaceEngineers\Mods'

    Sources = @(
        @{
            Name = 'Vanilla via Colorful Icons'
            Enabled = $true
            Type = 'BaseGame'
            TextureModId = '801185519'
        }
    )

    AutoDiscover = @{
        Workshop = @{
            Enabled = $true
            ExcludeModIds = @(
                '801185519'
            )
        }

        LocalMod = @{
            Enabled = $false
            ExcludeModIds = @(
                'AppliedLogistics'
            )
        }

        AdditionalRoots = @(
            # '..\SomeFolderWithModMirrors'
        )
    }
}
