# Sources and distribution

MHWIAutoBot keeps the runtime directory and copyright notice from the earlier OrangeAutoBot project. The MIT license applies to code and documentation authored by project contributors. Monster Hunter Wilds for Windows (Steam) and [REFramework](https://github.com/praydog/REFramework) are separate requirements and are distributed under their own terms.

`orange/quests.json` maps English quest and monster names to runtime identifiers and keeps Simplified Chinese and Japanese names for search. `orange/gs_windows.lua` and `orange/attack_routes.lua` contain compatibility data based on in-game action identifiers, timing observations, and fitted rules. `orange/instinct_priors.lua` contains aggregate transition counts from local hunts. In-game text and identifiers come from the corresponding game version. Game assets and third-party trademarks remain the property of their respective owners.

The GIFs in `docs/media/` are excerpts from the project author's own gameplay recordings. They show how the prototype behaves. The project's MIT license does not cover game footage or other CAPCOM content in those clips.

The gamepad backend uses the separately installed [ViGEmBus driver](https://github.com/nefarius/ViGEmBus/releases/tag/v1.22.0) and [Nefarius.ViGEm.Client 1.21.256](https://www.nuget.org/packages/Nefarius.ViGEm.Client/1.21.256). The upstream driver project is archived. The helper downloads the pinned NuGet package if a local copy is unavailable, verifies the package and client hashes and extracts the client on the user's machine. These components remain subject to their upstream licenses.

The source distribution excludes game installations, mod loaders, drivers, client binaries, build tools, raw extracted game data, personal saves, historical logs, and full gameplay recordings. The runtime does not call an online language model.
