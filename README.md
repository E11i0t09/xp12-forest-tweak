# XP12 Forest Tweak

**Denser forests, smaller trees if you like, and real 3D hedges, tree rows and copses for X-Plane 12. Windows, macOS and Linux.**

> **Free community project – not for sale.** Free to use for everyone, including companies and flight schools. See [License](#license).

Even with the vegetation slider at maximum, X-Plane 12 forests often look thin: the slider can never go above the density written in the forest files (`.for`). This tool changes those files – safely, and you can undo it at any time. *Dense* ≈ twice as many trees.

## Screenshots

Same view over the Inn valley near Innsbruck, with simHeaven X-World and Global Forests v2.

| Before | After |
|---|---|
| ![Original X-Plane 12 forest: single trees standing apart on the slope](screenshots/before.jpg) | ![Forest Tweak applied: closed, dense forest on the same slope](screenshots/after.jpg) |

| Before | After |
|---|---|
| ![Original X-Plane 12 autumn forest from altitude: trees with visible ground in between](screenshots/before_autumn.jpg) | ![Forest Tweak applied: closed autumn forest canopy over the same area](screenshots/after_autumn.jpg) |

![Forest Tweak applied: dense mixed autumn forest along a motorway](screenshots/autumn_forest.jpg)

Knicks (hedgebanks) in northern Germany:

| Near the ground | From the air |
|---|---|
| ![Knicks option: rows of bushes with single trees between the fields](screenshots/knicks.jpg) | ![Knicks option from a Cessna: field pattern framed by Knicks](screenshots/knicks_air.jpg) |

![Hedgerow map: dense Knicks along the real field boundaries in Schleswig-Holstein, low evening sun](screenshots/knicks_map.jpg)

![Forest Tweak window in X-Plane 12 with density buttons 1.0x to 2.8x over a dense forest slope](screenshots/window.jpg)

The tool (Windows; on macOS and Linux the same window opens in your browser):

![XP12 Forest Tweak 1.7.1 window: step 1 Forests with density, tree height and a world map to choose where forests come from; side panel shows what is active](screenshots/tool_window.jpg)

| Hedges & trees | Profiles |
|---|---|
| ![Step 2 Hedges & trees: map of Europe with the countries that have official hedge maps in green](screenshots/tool_hedges.jpg) | ![Profiles page: saved settings VFR low and Airliner with Load, Save current as and Reset](screenshots/tool_profiles.jpg) |

---

## Features

- **Denser forests:** *Natural* (≈ 1.5× trees), *Dense* (≈ 2×), *Very dense* (≈ 2.8×) or *Custom*
- **Smaller trees (optional):** realistic height profile, the 3D tree models are scaled too
- **Hedges & Knicks (optional):** 3D hedges 4–5 m with the four seasons, tree rows and field copses – from official maps, with or without simHeaven
- **Official maps** for 7 countries – see [Countries](#countries)
- **Works with** X-Plane default scenery, simHeaven X-World / X-WORLD Pro and Global Forests v2
- **A window** with a live preview before anything changes (macOS/Linux: in your web browser)
- **Fully reversible:** *Restore original* puts back every original byte; *Quick switch* compares tweak and original in seconds
- **In-sim window (optional):** switch the density in flight (FlyWithLua)

## Countries

With official maps (whole country unless noted):

- **Germany** (11 of 16 states): hedges, tree rows, copses
- **Denmark:** hedges (hedgebanks)
- **Netherlands:** hedges, tree rows, single trees
- **Austria:** hedges, copses, single trees
- **France:** hedges
- **Czech Republic** (new in 1.7.1): hedges, tree rows, copses, single trees
- **England and Wales:** copses, single trees, optional trees in towns

Knick look (bushes with single tall trees) in northern Germany and Denmark. With simHeaven X-World / X-WORLD Pro also its OpenStreetMap hedges in other countries, e.g. Switzerland, Belgium, Luxembourg and Scotland.

## Installation

1. **Quit X-Plane.**
2. Download from [Releases](../../releases): Windows `…_Setup.exe`, macOS `…_macOS.zip`, Linux `…_Linux.zip`.
3. Start it and press **Apply recommended**. Done.

Want other settings? Go through steps 1–3 in the window instead – nothing changes before you press *Apply*.

More: [Starting on each system](#starting-on-each-system).

## What you can set

- **Forest density** (worldwide): *Natural* (≈ 1.5× trees), *Dense* (≈ 2×, recommended), *Very dense* (≈ 2.8×) or *Custom*.
- **Tree height:** *Original*, 20 / 30 / 40 % smaller (30 % recommended) or *Custom*.
- **Hedges & Knicks:** on or off, countries on a map. Official maps for Germany (11 of 16 states), Denmark, the Netherlands, Austria, France, the Czech Republic, and single trees in England and Wales; with simHeaven also its OpenStreetMap hedges.
- **Trees in towns** (England and Wales): off by default.
- **Forests from** simHeaven or Global Forests v2, per continent – only if you have both.
- **Profiles:** save your settings under a name and load them again (*VFR low* and *Airliner* are ready-made and can be changed). Loading fills in steps 1–2; nothing changes before *Apply*.

## I don't see a difference

- Set the **vegetation slider** to maximum (*Settings → Graphics*).
- Trees only grow where the scenery has **forest areas**.
- **Other scenery** with its own forests (e.g. Orbx TrueEarth) wins there – *Status* lists it.
- After an **X-Plane or GFv2 update**, apply again.

## Performance

More trees = more GPU load, mostly low over large forests. If needed, choose *Natural*. Very dense hedge maps (England, parts of France) cost some FPS when flying low – switch off countries you don't need. The first hedge build with all countries takes about 10 minutes on a fast PC, longer with fewer CPU cores (the window shows an estimate first), and needs up to about 3 GB of disk space.

## Undo

- **Restore original** puts back the exact original files.
- **Quick switch** compares tweak and original in seconds; your tweak is kept.
- Keep the folder `X-Plane 12/ForestDensityTweak` while the tweak is active (backups).
- `ForestDensityTweak/tool.log` lists what the tool did – please attach it to bug reports.

## Starting on each system

- **Windows:** the setup puts a shortcut *Forest Tweak* into your X-Plane 12 folder. *"Windows protected your PC"*: *More info → Run anyway* (not code-signed).
- **macOS:** double-click `Start_ForestTweak_macOS.command` (first time: right-click → *Open*). Needs Python 3.8+. The window opens in your browser – keep the Terminal open.
- **Linux:** `sh start_forest_tweak_linux.sh`. Needs Python 3.8+. The window opens in your browser.
- Not a plugin – don't copy it into `Resources/plugins`.
- After an X-Plane or Global Forests update, start it again: it offers to apply your settings again.

## In-sim window (optional)

Needs [FlyWithLua NG+](https://github.com/X-Friese/FlyWithLua). Copy `FlyWithLua/ForestDensityToggle.lua` to `X-Plane 12/Resources/plugins/FlyWithLua/Scripts/`. In the sim: *Plugins → Forest Tweak → Show / hide window*. Choose 1.0x to 2.8x trees (up to the tool setting) and press *Apply*.

## Antivirus warning (Windows)

Some antivirus programs flag a file when the tool starts for the first time. False positive: Windows PowerShell compiles a small part of the script (C#, readable in `XP12_ForestTweak.ps1`) once into `%LOCALAPPDATA%\ForestDensityTweak\bin`. If your antivirus blocks it, add this folder as an exception (or report the false positive to the vendor). Since 1.7.1 this happens only once, not at every start.

## Compatibility

- Tested with X-Plane 12.4.x, simHeaven X-World and X-WORLD Pro Europe, Global Forests v2, FlyWithLua NG 2.8.12
- Windows, macOS and Linux give the same result and share one backup log
- Forests of other add-ons are not touched

## Repository layout

| Folder | Content |
|---|---|
| `Windows/` | window, tool, start files |
| `setup/` | Inno Setup script of the Windows setup |
| `macOS/`, `Linux/` | tool, browser window, start file |
| `FlyWithLua/` | in-sim window |
| `data/` | official maps + `DATA_LICENSES.txt` (Austria, France and England and Wales only in the downloads: too large for the repository) |

## Credits

Inspired by the `.for` spacing approach discussed on the X-Plane.org forums.

The official maps in `data/` keep the license of their source (not the tool license). Only outlines and type are kept, in a compact format. Full details: [data/DATA_LICENSES.txt](data/DATA_LICENSES.txt).

- **Schleswig-Holstein:** LLUR SH, [Biotopkartierung SH4](https://opendata.schleswig-holstein.de/dataset/sh4-biotopkartierung-der-alleen-knicks-feldhecken-und-baumreihen), CC BY 4.0
- **Lower Saxony, Bremen, Hamburg:** © ML/SLA Niedersachsen/CC BY 4.0 – [Landschaftselemente](https://www.geoportal.de/info/c0f447eb-151b-42a7-bdd0-e99b1062f67c)
- **North Rhine-Westphalia:** Land NRW – [Landschaftselemente in NRW](https://www.geoportal.de/info/20b65205-78b3-4b36-8482-5e40a24010ff) (retrieved 2026-11-07), [dl-de/by-2-0](https://www.govdata.de/dl-de/by-2-0)
- **Bavaria:** Bayerisches Staatsministerium für Ernährung, Landwirtschaft, Forsten und Tourismus – [InVeKoS Landschaftselemente](https://www.geoportal.de/info/2bf51905-de03-4a56-93c4-1bea034b3a4d), CC BY 4.0
- **Brandenburg:** ©MLEUV, dl-de/by-2-0, Daten verändert – Ministerium für Land- und Ernährungswirtschaft, Umwelt und Verbraucherschutz – [InVeKoS Landschaftselemente BB](https://www.geoportal.de/info/72ed0323-7f32-400f-8bc1-7f0bb6cb83ba)
- **Hesse:** WIBank Hessen – [Invekos Geodaten, Landschaftselemente 2025](https://www.geoportal.de/info/e1405d54-b792-f518-0a75-d03deee1dce2), CC BY 4.0
- **Thuringia:** © GDI-Th – [INSPIRE TH InVeKoS LPIS Landschaftselement](https://data.europa.eu/data/datasets/698a37a6-d765-4f12-bf8b-6a433aee888f), CC BY 4.0
- **Saxony-Anhalt:** Ministerium für Wirtschaft, Tourismus, Landwirtschaft und Forsten des Landes Sachsen-Anhalt – [INSPIRE ST Bodenbedeckung InVeKoS](https://www.geoportal.de/info/8EE3BF04-F131-4C48-8940-338B9C81D8C1), dl-de/by-2-0
- **Saarland:** © GDI-SL 2026 – [INSPIRE SL Bodenbedeckung Landschaftselemente](https://www.geoportal.de/info/fab55608-b1af-4672-bbd6-4ddd44853ed2), CC BY 4.0
- **Denmark:** Slots- og Kulturstyrelsen – [Beskyttede sten- og jorddiger](https://arealdata.miljoeportal.dk/datasets/urn:dmp:ds:beskyttede-sten-og-jorddiger), CC0 1.0
- **Netherlands:** CC-BY Kadaster 2026 – [BRT TOP10NL](https://www.pdok.nl/introductie/-/article/basisregistratie-topografie-brt-topnl); Kadaster, [Basisregistratie Grootschalige Topografie (BGT)](https://www.nationaalgeoregister.nl/geonetwork/srv/api/records/2cb4769c-b56e-48fa-8685-c48f61b9a319), CC BY 4.0
- **Austria:** Datenquelle: Agrarmarkt Austria (AMA) – [INVEKOS Referenzflächen 2026-1](https://geoportal.inspire.gv.at/metadatensuche/inspire/api/records/0edf9c82-b6cc-46ec-adf8-af6430801e33), CC BY 4.0
- **France:** IGN – [BD TOPO, thème haie (BD HAIE)](https://www.data.gouv.fr/datasets/675871b56e60265b46ab3564), last update 2026-04-27, [Licence Ouverte 2.0](https://www.data.gouv.fr/pages/legal/licences/etalab-2.0)
- **Czech Republic:** Ministerstvo zemědělství ČR, SZIF – [LPIS Krajinný prvek České republiky](https://geoportal.gov.cz/php/micka/record/basic/660eae12-b7d4-4b6f-9fb2-191a47c0a8017c) (revision 2025-08-01), CC BY 4.0
- **England and Wales:** Contains public sector information licensed under the [Open Government Licence v3.0](https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/). © Forestry Commission copyright and/or database right 2025. All rights reserved. ([National Trees Outside Woodland Map](https://environment.data.gov.uk/dataset/9c41b3c6-2453-44f6-9900-e7821f1a1072)); Welsh Government – [Trees Outside of Woodlands](https://datamap.gov.wales/layers/geonode:tow_wales); contains OS data © Crown copyright and database right 2026

Licenses: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) · [dl-de/by-2-0](https://www.govdata.de/dl-de/by-2-0) · [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) · [Licence Ouverte 2.0](https://www.data.gouv.fr/pages/legal/licences/etalab-2.0) · [OGL v3.0](https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/)

The data providers do not endorse this project. simHeaven, OpenStreetMap (© OpenStreetMap contributors, ODbL) and Laminar files are only read on your computer and are not part of this tool. Map outlines in the window: made with Natural Earth (public domain). The Windows setup is made with [Inno Setup](https://jrsoftware.org/isinfo.php).

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

© E11i0t09 – [CC BY-NC-SA 4.0](LICENSE) with an additional permission: anyone – including companies, schools and flight schools – may use it free of charge, also commercially (training, simulators, operations). Not allowed without written permission: selling or renting it, bundling it with paid products, charging for downloads, or distributing changed versions commercially. Changed versions may be shared non-commercially under the same license, with credit.

**Exception:** the maps in `data/` keep the license of their source (see Credits). Copies of v1.0.0 to v1.2.1 obtained before 21 October 2026 were licensed under the MIT License.

## Disclaimer

Use at your own risk. Not affiliated with Laminar Research, simHeaven or GeoReality.
