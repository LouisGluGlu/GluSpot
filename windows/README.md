# GluSpot for Windows 6.53 (C# + WinUI 3 rewrite)

The rewrite of the Windows app. Its pages, behaviour and features follow macOS 6.53
(`apple/GluSpotMac` and the shared `apple/GluSpot` core) and `docs/desktop-spec.md`. The Python app
in `local/` and `api/` stays as 6.52 and is not changed by this work.

| Project | Runs on | Role |
| --- | --- | --- |
| `src/GluSpot.Core` | any OS | Settings, and (later) sources, lyrics, sea colours, library, queue. Ported from the Swift core. |
| `src/GluSpot.Windows` | Windows | System integration: settings folders now; playback, SMTC, outputs, credentials and island placement later. |
| `src/GluSpot.App` | Windows | WinUI 3 windows: main window, player page, island, tray. |
| `tests/GluSpot.Core.Tests` | any OS | xUnit tests for the core. |

## Build

Needs the .NET 10 SDK. On Windows with Visual Studio 2022 or later (WinUI workload), open
`GluSpot.slnx`, or:

```
dotnet test tests/GluSpot.Core.Tests/GluSpot.Core.Tests.csproj
dotnet publish src/GluSpot.App/GluSpot.App.csproj -c Release -r win-x64 -p:Platform=x64 -o out
```

`out\GluSpot.exe` runs from its folder; no installer yet. The core and its tests also build on Linux
and macOS; the app needs Windows because the XAML compiler is Windows-only. CI
(`.github/workflows/windows-app.yml`) builds and uploads the app on every push that touches `windows/`.

## Settings

6.53 keeps its own file, `%APPDATA%\GluSpot\v6\settings.json`, so 6.52 keeps working beside it. On
first start it reads 6.52's `settings.json` once (only reading it) and carries over the theme,
background, island placement and appearance, immersive-bar face and position, 随栏隐藏, MyDockFinder
watching and the 纯色 fallback colour. Keys shared with the Apple app use its names.
