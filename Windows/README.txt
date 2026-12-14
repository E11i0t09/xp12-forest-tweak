XP12 Forest Tweak  v1.7.1  (Windows)
====================================

Denser forests, smaller trees if you like, and real 3D hedges, tree rows and
copses for X-Plane 12. Windows, macOS and Linux.
The vegetation slider can never go above the density in the forest files
(.for) - this tool changes those files, safely and reversibly.
Dense (0.7) = about twice as many trees.

Tested with X-Plane 12.4.x.

THIS IS NOT A PLUGIN. Run it once, outside X-Plane. Don't copy it into
Resources/plugins.

WHAT'S IN THE ZIP
-----------------
  Start_ForestTweak.bat          the window (double-click)
  Start_ForestTweak_Console.bat  the same tool with a keyboard menu
  XP12_ForestTweak_Gui.ps1, XP12_ForestTweak.ps1, XP12_ForestTweak.ico
  data/                          official hedge maps (DATA_LICENSES.txt)
  FlyWithLua/                    in-sim window (optional)
Prefer an installation? XP12_ForestTweak_v1.7.1_Setup.exe on the same page.

HOW TO USE
----------
1. Quit X-Plane.
   Then double-click Start_ForestTweak.bat (setup: the shortcut "Forest Tweak"
   in your X-Plane 12 folder). "Windows protected your PC": More info > Run
   anyway (the tool is not code-signed).
2. Press "Apply recommended". Done.
Other settings: go through steps 1-3 in the window - nothing changes before
Apply. After an X-Plane update: start it again, it offers to apply again.
Keyboard menu: Start_ForestTweak_Console.bat.


WHAT YOU CAN SET
----------------
- Forest density (worldwide): Natural (1.5x trees), Dense (2x,
  recommended), Very dense (2.8x) or your own value
- Tree height: original, or 20 / 30 / 40 % smaller (30 % recommended)
- Hedges & Knicks: on/off, countries on a map. Official maps for Germany
  (11 of 16 states), Denmark, Netherlands, Austria, France, Czech Republic,
  single trees in England and Wales; with simHeaven also its OpenStreetMap hedges
- Trees in towns (England and Wales): off by default
- Forests from simHeaven or Global Forests v2 (only if you have both)
- Profiles: save your settings under a name and load them again
  (VFR low and Airliner are ready-made and can be changed)


I DON'T SEE A DIFFERENCE
------------------------
- Set the vegetation slider to maximum (Settings > Graphics).
- Trees only grow where the scenery has forest areas.
- Other scenery with own forests (e.g. Orbx TrueEarth) wins there.
- After an X-Plane or GFv2 update: apply again.


UNDO / HELP
-----------
Restore original puts back the exact original files. Quick switch compares
tweak and original in seconds. Keep the folder X-Plane 12/ForestDensityTweak
while the tweak is active (backups). Bug reports: please attach
ForestDensityTweak/tool.log.

Antivirus warning at the first start: false positive. The tool compiles a
small part of itself (C#) once into %LOCALAPPDATA%\ForestDensityTweak\bin.
If it is blocked, add this folder as an exception in your antivirus.


IN-SIM WINDOW (OPTIONAL)
------------------------
Needs FlyWithLua NG+. Copy FlyWithLua/ForestDensityToggle.lua to
X-Plane 12/Resources/plugins/FlyWithLua/Scripts/. In the sim: Plugins >
Forest Tweak > Show / hide window. Switch 1.0x to 2.8x trees in flight.


PERFORMANCE
-----------
More trees = more GPU load, mostly low over large forests: choose Natural if
needed. Dense hedge maps (England, parts of France) cost some FPS low down -
switch off countries you don't need. The first hedge build with all countries
takes about 10 minutes on a fast PC, longer with fewer CPU cores (the window
shows an estimate first), and needs up to about 3 GB of disk space.


Use at your own risk. Not affiliated with Laminar Research, simHeaven or
GeoReality.

FREE COMMUNITY PROJECT - NOT FOR SALE
-------------------------------------
Free to use for everyone, including companies and flight schools. Not
allowed: selling or renting it, bundling it with paid products, charging for
downloads, or distributing changed versions commercially.
The maps in data/ keep the license of their source (CC BY 4.0, dl-de/by-2.0,
CC0 1.0, Licence Ouverte 2.0, Open Government Licence v3.0) - names and
links: data/DATA_LICENSES.txt. The data providers do not endorse this
project.
License: (c) E11i0t09 - CC BY-NC-SA 4.0 + additional permission, see
LICENSE.txt. https://creativecommons.org/licenses/by-nc-sa/4.0/
