<#
  XP12 Forest Tweak  -  Windows
  Version 1.7.1 (2026-12-15)   https://github.com/E11i0t09/xp12-forest-tweak

  Denser forests and optionally smaller trees for X-Plane 12 - for vanilla X-Plane,
  simHeaven X-World and Global Forests v2 (one tool for all; if Global Forests v2 is
  installed, it asks whether to include it).

  What it does
  - Tree spacing: SPACING and RANDOM in the forest files (.for) are multiplied by a factor
    (0.7 = about twice as many trees per area). The vegetation slider in X-Plane can
    never go above the density set there. RANDOM is scaled too, so the trees keep the
    same relative irregularity instead of clumping together.
  - RANDOM (how far a tree may move away from its grid position) is set to at least half
    the tree spacing in natural forests, so dense forests show no lines from the planting
    grid. Planted rows (orchards etc.) keep their grid.
  - Global Forests v2 "cropland" forests (field trees and hedgerows between fields) get
    an extra factor of 0.8 on top, so field edges are filled more evenly. Sparse Global
    Forests v2 forests (density classes 25 and 50) get an extra 0.75 / 0.85.
  - Files with SPACING <= 3.1 m (grass, shrubs, hedges) are left untouched.
  - Optional tree height factor (0.5 - 1.0): min and max height of every tree are scaled.
    "realistic" profile: conifers shrink less, palms a bit less, shrubs/orchards hardly.
    TREE2 3D trees scale by themselves (nominal height is kept); the 3D models of TREE
    trees are drawn at their modelled size, so their vertices are scaled too. Before
    that, a compressed copy (with SHA-256 checksum) of the original file is stored in
    <X-Plane>\ForestDensityTweak\mesh_backup for an exact restore.
  - Every original line is logged in <X-Plane>\ForestDensityTweak\backup.log
    (shared with the macOS/Linux version and all earlier versions), so "Restore original"
    puts back the exact original values and nothing is ever scaled twice.
  - Optional: hedges and Knicks (hedges about 4-5 m high, all four seasons; in northern Germany and
    Denmark the Knick look: mixed bushes with single tall trees). From the official hedge maps also
    without simHeaven (1.7); with simHeaven X-World (free) or X-WORLD Pro also its OpenStreetMap hedges.
    Free X-World: the hedge files of its Vegetation Library are changed (originals logged in
    ForestDensityTweak\hedges.log). X-WORLD Pro draws hedges as walls, which can not be changed
    through a library, so the tool rebuilds them as hedges in the countries you choose.
    Official hedge maps (Schleswig-Holstein, Niedersachsen/Bremen/Hamburg, Nordrhein-Westfalen,
    Bayern, Brandenburg, Denmark; see DATA_LICENSES.txt) add the hedges that OpenStreetMap does
    not have. Both are built on this computer into Custom Scenery\XP12_ForestTweak_HedgerowMap.
    The tool library Custom Scenery\XP12_ForestTweak_Knicks (textures copied from the X-Plane
    default forests) defines the hedge types. Both folders are listed in scenery_packs.ini
    (backup kept). simHeaven files are only read; nothing of simHeaven is shipped.
  - Actions are written to ForestDensityTweak\tool.log (helpful for bug reports).

  After an X-Plane or Global Forests update the updated files are original again.
  Just run "Choose settings" once more and confirm: reset files are tweaked again.

  Performance: more trees cost GPU time. Start with 0.7, go to 0.8 if FPS drop too much,
  0.6 only on strong GPUs. Use at your own risk.
  (c) E11i0t09. Free community project, not for sale. License: CC BY-NC-SA 4.0 with additional permission (free use also for companies and flight schools), see the LICENSE file.
#>

$ErrorActionPreference = 'Stop'
$Version    = '1.7.1'
$TestedXP   = '12.4'          # X-Plane version the tool was tested with
$Repo       = 'E11i0t09/xp12-forest-tweak'
$Threshold  = 3.1             # files with a smaller tree spacing are grass/shrubs/hedges -> kept
$Presets    = @(@('Natural', 0.8, 'noticeably denser'), @('Dense', 0.7, 'about 2x trees, recommended'), @('Very dense', 0.6, 'about 2.8x trees, needs a strong GPU'))
$DefaultFac = 0.7             # preset [2]
$DefaultHeight = 0.7          # height preset [3]
$MinFac     = 0.4
$MinHeight  = 0.5             # lowest allowed height factor
$HeightPresets = @(@('Original', 1.0, 'trees as in X-Plane'), @('Slightly smaller', 0.8, '20 % smaller'), @('Smaller', 0.7, '30 % smaller'), @('Much smaller', 0.6, '40 % smaller'))
$CropFac    = 0.8             # extra spacing factor for Global Forests v2 cropland forests
$SparseFac  = @{ '25' = 0.75; '50' = 0.85 }   # extra spacing factor for sparse Global Forests v2 density classes
$SparseRx   = [regex]'_(25|50)_y\d+\.for$'
$RandTarget = 0.5             # RANDOM at least half the tree spacing (no empty strips between grid rows)
$RandMinRatio = 0.25          # below this ratio the forest is a planted row grid on purpose (orchards etc.)
$DiskMargin = 200MB           # always keep this much free space
$MeshWeight = 6               # a file whose 3D models are scaled takes about 6x longer than one with only new header lines
$Rate       = 45MB            # rough work units per second (for the time estimate only)
$RateRestore = 40MB           # bytes per second when restoring
$Inv        = [Globalization.CultureInfo]::InvariantCulture
$Latin1     = [Text.Encoding]::GetEncoding(28591)   # 1:1 byte <-> char, keeps files byte-exact
$Utf8       = New-Object Text.UTF8Encoding($false)
$LineRx     = [regex]'(?m)^([ \t]*)(SPACING|RANDOM)([ \t]+)([0-9]*\.?[0-9]+)([ \t]+)([0-9]*\.?[0-9]+)'
$HeaderEnd  = [regex]'(?m)^[ \t]*(TREE|TREE2|MESH|MESH_3D|GROUP)\b'
# TREE  <s> <t> <w> <h> <offset> <frequency> <min h> <max h> ...
# TREE2 <s1> <t1> <w> <h> <sw> <percent> <min_height> <max_height> <nominal_height> ...
$TreeRx     = [regex]'(?m)^([ \t]*TREE2?)((?:[ \t]+\S+){6})([ \t]+)([0-9]*\.?[0-9]+)([ \t]+)([0-9]*\.?[0-9]+)(?=[ \t\r\n]|$)'
$MeshDataRx = [regex]'(?m)^[ \t]*(VERTEX|IDX\d*)\b[^\n]*\n?'
$ShrubRx    = [regex]'shrub|_shr_|cact|orch|fruit|agave|yucca'
$OtherRx    = [regex]'(?i)true[ _-]?earth|forest|trees|vegetation'
$Sep        = [IO.Path]::DirectorySeparatorChar
$script:ToolLog = $null
$script:StepN = 3

function Fmt([double]$v) { $v.ToString('0.###', $Inv) }
function Rnd([double]$v, [int]$d) { [Math]::Round($v, $d, [MidpointRounding]::AwayFromZero) }
function Warn([string]$t) { Write-Host $t -ForegroundColor Yellow }

function TLog([string]$msg) {
    if (-not $script:ToolLog) { return }
    try {
        if ((Test-Path -LiteralPath $script:ToolLog) -and (Get-Item -LiteralPath $script:ToolLog).Length -gt 1MB) {
            $keep = @([IO.File]::ReadAllLines($script:ToolLog) | Select-Object -Last 2000)
            [IO.File]::WriteAllLines($script:ToolLog, [string[]]$keep, $Utf8)
        }
        [IO.File]::AppendAllText($script:ToolLog, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $msg + "`n", $Utf8)
    } catch { }
}

# Fast helpers in C# (compiled once at start, no install needed):
#  - ScaleMeshes: multiplies x/y/z of the VERTEX lines of the given 3D meshes, everything else byte for byte
#  - Gzip / Gunzip: compressed backup of the original file before its 3D meshes are changed
#  - Sha256 / Sha256Gz: checksum of the original file, checked before a restore
# 1.7.1: the C# part is compiled only once into %LOCALAPPDATA%\ForestDensityTweak\bin (file name = checksum
# of the code, so a new version compiles again) and loaded from there at every later start. Before 1.7.1
# PowerShell compiled it into a new random .NET file in the Temp folder at every start, which some antivirus
# programs flagged (false positive). If the folder can not be used, the old way (Temp) is the fallback.
function Import-FdtType([string]$TypeName, [string]$Code, [string[]]$Refs) {
    if ($TypeName -as [type]) { return }
    $ta = @{ TypeDefinition = $Code }
    if ($Refs) { $ta.ReferencedAssemblies = $Refs }
    $bin = $null
    try {
        if (-not $env:LOCALAPPDATA) { throw 'no LOCALAPPDATA' }
        $bin = Join-Path $env:LOCALAPPDATA 'ForestDensityTweak\bin'
        $sha = [Security.Cryptography.SHA256]::Create()
        $key = $Code + '|' + ($Refs -join ',') + '|' + $PSVersionTable.PSEdition + '|' + [Environment]::Version
        $h = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($key))[0..7] | ForEach-Object { $_.ToString('x2') })
        $dll = Join-Path $bin "$TypeName-$h.dll"
        if (-not (Test-Path -LiteralPath $dll)) {
            New-Item -ItemType Directory -Force -Path $bin | Out-Null
            $tmp = Join-Path $bin "$TypeName-$h-$PID.tmp.dll"
            # the compiler's own temporary files also go into this folder, not into Temp
            $oldTmp = $env:TMP; $oldTemp = $env:TEMP
            try {
                $env:TMP = $bin; $env:TEMP = $bin
                Add-Type @ta -OutputAssembly $tmp -OutputType Library -ErrorAction Stop
            } finally { $env:TMP = $oldTmp; $env:TEMP = $oldTemp }
            if (-not (Test-Path -LiteralPath $dll)) { Move-Item -LiteralPath $tmp -Destination $dll -ErrorAction Stop }
            else { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            # older builds of this type (other versions of the tool): remove, if not in use
            Get-ChildItem -LiteralPath $bin -Filter "$TypeName-*.dll" -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -ne $dll } | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
        }
        if (-not ($TypeName -as [type])) { Add-Type -Path $dll -ErrorAction Stop }
    } catch {
        if ($TypeName -as [type]) { return }
        $script:FdtBinNote = "C# part not cached in $bin ($($_.Exception.Message)) - compiled in Temp"
        Add-Type @ta -ErrorAction Stop
    }
}

try {
if (-not ('FdtMesh14' -as [type])) {
Import-FdtType 'FdtMesh14' @"
using System; using System.IO; using System.IO.Compression; using System.Collections.Generic; using System.Globalization; using System.Text; using System.Security.Cryptography;
public static class FdtMesh14 {
    static bool Ws(byte b) { return b == 32 || b == 9; }
    static bool At(byte[] d, int k, int end, string w) {
        if (k + w.Length >= end) return false;
        for (int i = 0; i < w.Length; i++) if (d[k + i] != (byte)w[i]) return false;
        return Ws(d[k + w.Length]);
    }
    public static byte[] ScaleMeshes(byte[] d, int start, int end, string[] names, double f) {
        var set = new HashSet<string>(names);
        var ms = new MemoryStream(end - start + 1024);
        var inv = CultureInfo.InvariantCulture;
        bool active = false; int i = start;
        while (i < end) {
            int j = Array.IndexOf(d, (byte)10, i, end - i); int le = j < 0 ? end : j + 1;
            int k = i; while (k < le && Ws(d[k])) k++;
            if (At(d, k, le, "MESH")) {
                int a = k + 4; while (a < le && Ws(d[a])) a++;
                int b = a; while (b < le && !Ws(d[b]) && d[b] != 13 && d[b] != 10) b++;
                active = set.Contains(Encoding.ASCII.GetString(d, a, b - a));
                ms.Write(d, i, le - i);
            } else if (active && At(d, k, le, "VERTEX")) {
                int p = k + 6; ms.Write(d, i, p - i);
                for (int n = 0; n < 3; n++) {
                    int a = p; while (a < le && Ws(d[a])) a++;
                    ms.Write(d, p, a - p);
                    int b = a; while (b < le && !Ws(d[b]) && d[b] != 13 && d[b] != 10) b++;
                    double v = double.Parse(Encoding.ASCII.GetString(d, a, b - a), NumberStyles.Float, inv);
                    string t = (v * f).ToString("0.#######", inv);
                    if (t == "-0") t = "0";     // same result on every .NET version (and in the macOS/Linux version)
                    byte[] o = Encoding.ASCII.GetBytes(t);
                    ms.Write(o, 0, o.Length); p = b;
                }
                ms.Write(d, p, le - p);
            } else ms.Write(d, i, le - i);
            i = le;
        }
        return ms.ToArray();
    }
    public static void Gzip(byte[] data, string path) {
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        string tmp = path + ".tmp";
        using (var fs = File.Create(tmp)) using (var gz = new GZipStream(fs, CompressionMode.Compress)) gz.Write(data, 0, data.Length);
        if (File.Exists(path)) File.Delete(path);
        File.Move(tmp, path);
    }
    public static byte[] Gunzip(string path) {
        using (var fs = File.OpenRead(path)) using (var gz = new GZipStream(fs, CompressionMode.Decompress)) using (var ms = new MemoryStream()) { gz.CopyTo(ms); return ms.ToArray(); }
    }
    static string Hex(byte[] h) { var sb = new StringBuilder(); foreach (byte b in h) sb.Append(b.ToString("x2")); return sb.ToString(); }
    public static string Sha256(byte[] data) { using (var s = SHA256.Create()) return Hex(s.ComputeHash(data)); }
    public static string Sha256Gz(string path) {
        using (var fs = File.OpenRead(path)) using (var gz = new GZipStream(fs, CompressionMode.Decompress)) using (var s = SHA256.Create()) return Hex(s.ComputeHash(gz));
    }    // 1.7: a batch of forest files on several cores at once - scaled meshes, SHA-256 and gzip backup of the
    // original per file; returns @(mids, shas). Logging and swapping stay one after the other in PowerShell.
    public static object[] Meshes(byte[][] data, int[] head, int[] tail, string[][] names, double[] f, string[] bak, int deg) {
        int n = data.Length; byte[][] mids = new byte[n][]; string[] shas = new string[n]; Exception err = null;
        System.Threading.Tasks.Parallel.For(0, n, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = Math.Max(1, deg) }, i => {
            try {
                mids[i] = ScaleMeshes(data[i], head[i], tail[i], names[i], f[i]);
                shas[i] = Sha256(data[i]);
                Gzip(data[i], bak[i]);
            } catch (Exception e) { err = e; }
        });
        if (err != null) throw err;
        return new object[] { mids, shas };
    }
    // 1.7: originals of a batch of forest files from their backups, on several cores at once; null where the
    // backup is missing, unreadable or does not match its checksum (expected = "" means: no checksum logged)
    public static byte[][] Unzip(string[] paths, string[] sha, int deg) {
        int n = paths.Length; byte[][] outp = new byte[n][];
        System.Threading.Tasks.Parallel.For(0, n, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = Math.Max(1, deg) }, i => {
            try {
                if (!File.Exists(paths[i])) return;
                byte[] d = Gunzip(paths[i]);
                if (!string.IsNullOrEmpty(sha[i]) && Sha256(d) != sha[i]) return;
                outp[i] = d;
            } catch { outp[i] = null; }
        });
        return outp;
    }
}
"@ @()
}

# Hedge overlay: reads the official hedge maps (hedgerow_map_*.dat, shipped with the tool) and the simHeaven
# hedges/tree rows of this computer and turns them into X-Plane DSF tiles (same steps as the macOS/Linux version).
if (-not ('FdtHedgeMap' -as [type])) {
    try { Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue } catch { }
    # Windows PowerShell 5.1 needs the ZIP assembly listed; PowerShell 7 references it by default
    $kmRefs = @()
    if ($PSVersionTable.PSEdition -eq 'Desktop') { $kmRefs = @('System.IO.Compression') }
Import-FdtType 'FdtHedgeMap' @"
using System; using System.IO; using System.IO.Compression; using System.Collections.Generic; using System.Text; using System.Security.Cryptography;
// Hedge overlay: official hedge maps + simHeaven hedges/tree rows -> X-Plane DSF tiles.
// Same algorithm as the macOS/Linux version (step by step, same results byte for byte).
public class FdtTileJob { public int S, W; public string Kind, P1, P2, Path, VHedge; public bool Knick; public int Map, Kept; public volatile bool Done; public string Err; }
public static class FdtHedgeMap {
    // 1.7: hedge tiles built and written on several cores in the background; PowerShell watches the Done flags
    public static volatile bool Cancel;
    // 1.7: single trees and tree areas in towns (Trees Outside Woodland, codes 8 and 9) only when this is set
    public static bool Towns;
    public static System.Threading.Tasks.Task Tiles(FdtTileJob[] jobs, int deg, string agent, string vRow) {
        Cancel = false;
        return System.Threading.Tasks.Task.Factory.StartNew(() => {
            System.Threading.Tasks.Parallel.ForEach(jobs, new System.Threading.Tasks.ParallelOptions { MaxDegreeOfParallelism = Math.Max(1, deg) }, (j, st) => {
                if (Cancel) { st.Stop(); return; }
                try {
                    int m, k;
                    byte[] b = BuildTileC(j.S, j.W, j.Kind, j.P1, j.P2, j.Knick, agent, j.VHedge, vRow, out m, out k);
                    Directory.CreateDirectory(System.IO.Path.GetDirectoryName(j.Path));
                    string tmp = j.Path + ".fdt_tmp";
                    File.WriteAllBytes(tmp, b);
                    if (File.Exists(j.Path)) File.Replace(tmp, j.Path, null); else File.Move(tmp, j.Path);
                    j.Map = m; j.Kept = k; j.Done = true;
                } catch (Exception e) { j.Err = e.Message; Cancel = true; st.Stop(); }
            });
        }, System.Threading.Tasks.TaskCreationOptions.LongRunning);
    }
    public const double GrsA = 6378137.0, GrsF = 1 / 298.257222101, K0 = 0.9996;
    public static readonly double Deg = 180.0 / Math.PI;
    static double UA; static double[] Beta, Delta;
    static FdtHedgeMap() {
        double n = GrsF / (2 - GrsF), n2 = n * n, n3 = n2 * n;
        UA = GrsA / (1 + n) * (1 + n2 / 4 + n2 * n2 / 64);
        Beta = new double[] { n / 2 - 2 * n2 / 3 + 37 * n3 / 96, n2 / 48 + n3 / 15, 17 * n3 / 480 };
        Delta = new double[] { 2 * n - 2 * n2 / 3 - 2 * n3, 7 * n2 / 3 - 8 * n3 / 5, 56 * n3 / 15 };
    }
    static double Hyp(double x, double y) { return Math.Sqrt(x * x + y * y); }
    public static double[] Utm(double e, double nn) {
        double xi = nn / (K0 * UA), eta = (e - 32500000.0) / (K0 * UA), xp = xi, ep = eta;
        for (int j = 0; j < 3; j++) { double k = 2 * (j + 1); xp -= Beta[j] * Math.Sin(k * xi) * Math.Cosh(k * eta); ep -= Beta[j] * Math.Cos(k * xi) * Math.Sinh(k * eta); }
        double chi = Math.Asin(Math.Sin(xp) / Math.Cosh(ep)), phi = chi;
        for (int j = 0; j < 3; j++) phi += Delta[j] * Math.Sin(2 * (j + 1) * chi);
        return new double[] { 9.0 + Math.Atan2(Math.Sinh(ep), Math.Cos(xp)) * Deg, phi * Deg };
    }
    public class Lcg { uint s; public Lcg(long seed) { s = (uint)(seed & 0xFFFFFFFF); }
        public double Next() { unchecked { s = s * 1664525u + 1013904223u; } return s / 4294967296.0; } }

    // codes: lines 0 HW (Knick/hedge), 1 HF (field hedge), 2 HR (tree row), 3 HA (avenue); areas 4 AH (hedge), 5 AR (tree row), 6 AC (copse)
    // 1.7: single trees (one point each) 7 TP (countryside), 8 TT (town); area 9 AT (trees in town)
    public class Rec { public int Code; public int[] Ints; public Rec(int c, int[] i) { Code = c; Ints = i; } }
    public static Dictionary<long, List<Rec>> Data = new Dictionary<long, List<Rec>>();
    public static long TileKey(int s, int w) { return ((long)(s + 1000) << 16) + (long)(w + 1000); }
    static int Varint(byte[] b, ref int o) { int v = 0, sh = 0; while (true) { int c = b[o++]; v |= (c & 0x7F) << sh; if ((c & 0x80) == 0) return v; sh += 7; } }

    // hedge maps shipped with the tool. XFTHMAP1: gzip, "XFTHMAP1", line count, point count, then per line:
    // code, point count, zigzag varint deltas of easting/northing in 0.1 m (EPSG 4647); read whole.
    // XFTHMAP2 (1.7): "XFTHMAP2", block count, scale (0 = 0.1 m as above, 10 = 1 m), then an index of 32 bytes per block
    // (owner tile south/west, touched tiles south0/west0/south1/west1 as int16, lines, points, offset, length) and
    // the blocks (gzip, lines as above). Only the index is read here; a tile reads its blocks when it is built.
    public class Blk { public string Path; public long Off; public int Len, Lines, Points, Scale; }
    public static Dictionary<long, List<Blk>> Lazy = new Dictionary<long, List<Blk>>();
    static void AddLines(byte[] b, int o, int nl, Dictionary<long, List<Rec>> dst, long only, int sc) {
        for (int li = 0; li < nl; li++) {
            int ci = b[o++]; int n = Varint(b, ref o); long e = 0, nn = 0;
            int[] ints = new int[2 * n]; long mnx = long.MaxValue, mxx = long.MinValue, mny = long.MaxValue, mxy = long.MinValue;
            for (int k = 0; k < n; k++) {
                int de = Varint(b, ref o), dn = Varint(b, ref o);
                e += (long)((de >> 1) ^ -(de & 1)) * sc; nn += (long)((dn >> 1) ^ -(dn & 1)) * sc;
                ints[2 * k] = (int)e; ints[2 * k + 1] = (int)nn;
                if (e < mnx) mnx = e; if (e > mxx) mxx = e; if (nn < mny) mny = nn; if (nn > mxy) mxy = nn;
            }
            double lo0 = double.MaxValue, lo1 = double.MinValue, la0 = double.MaxValue, la1 = double.MinValue;
            foreach (long ce in new long[] { mnx, mxx }) foreach (long cn in new long[] { mny, mxy }) {
                double[] ll = Utm(ce / 10.0, cn / 10.0);
                if (ll[0] < lo0) lo0 = ll[0]; if (ll[0] > lo1) lo1 = ll[0]; if (ll[1] < la0) la0 = ll[1]; if (ll[1] > la1) la1 = ll[1];
            }
            Rec r = new Rec(ci, ints);
            for (int s = (int)Math.Floor(la0); s <= (int)Math.Floor(la1); s++)
                for (int w = (int)Math.Floor(lo0); w <= (int)Math.Floor(lo1); w++) {
                    long key = TileKey(s, w); if (only >= 0 && key != only) continue;
                    List<Rec> l;
                    if (!dst.TryGetValue(key, out l)) { l = new List<Rec>(); dst[key] = l; }
                    l.Add(r);
                }
        }
    }
    static byte[] ReadAt(string path, long off, int len) {
        byte[] b = new byte[len];
        using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) {
            fs.Seek(off, SeekOrigin.Begin); int got = 0;
            while (got < len) { int k = fs.Read(b, got, len - got); if (k <= 0) throw new Exception("hedge map: file too short: " + Path.GetFileName(path)); got += k; }
        }
        return b;
    }
    static byte[] Gunzip(byte[] z) {
        using (MemoryStream src = new MemoryStream(z)) using (GZipStream gz = new GZipStream(src, CompressionMode.Decompress)) using (MemoryStream ms = new MemoryStream()) { gz.CopyTo(ms); return ms.ToArray(); }
    }
    public static void ReadMap(string path) {
        byte[] h = ReadAt(path, 0, 16);
        if (Encoding.ASCII.GetString(h, 0, 8) == "XFTHMAP2") {
            int nb = BitConverter.ToInt32(h, 8), sc = Math.Max(1, BitConverter.ToInt32(h, 12)); byte[] ix = ReadAt(path, 16, 32 * nb);
            for (int i = 0; i < nb; i++) {
                int o = 32 * i;
                int s0 = BitConverter.ToInt16(ix, o + 4), w0 = BitConverter.ToInt16(ix, o + 6), s1 = BitConverter.ToInt16(ix, o + 8), w1 = BitConverter.ToInt16(ix, o + 10);
                Blk k = new Blk { Path = path, Lines = BitConverter.ToInt32(ix, o + 12), Points = BitConverter.ToInt32(ix, o + 16), Off = BitConverter.ToInt64(ix, o + 20), Len = BitConverter.ToInt32(ix, o + 28), Scale = sc };
                for (int s = s0; s <= s1; s++) for (int w = w0; w <= w1; w++) {
                    long key = TileKey(s, w); List<Blk> l;
                    if (!Lazy.TryGetValue(key, out l)) { l = new List<Blk>(); Lazy[key] = l; }
                    l.Add(k);
                }
            }
            return;
        }
        byte[] b;
        using (FileStream fs = File.OpenRead(path)) using (GZipStream gz = new GZipStream(fs, CompressionMode.Decompress)) using (MemoryStream ms = new MemoryStream()) { gz.CopyTo(ms); b = ms.ToArray(); }
        if (Encoding.ASCII.GetString(b, 0, 8) != "XFTHMAP1") throw new Exception("hedge map: unknown file format: " + Path.GetFileName(path));
        AddLines(b, 16, BitConverter.ToInt32(b, 8), Data, -1, 1);
    }
    // all map lines of one tile: those read whole, plus the blocks of large maps that touch the tile
    public static List<Rec> TileRecs(int s, int w) {
        long key = TileKey(s, w); List<Rec> r = new List<Rec>(), l; List<Blk> bl;
        if (Data.TryGetValue(key, out l)) r.AddRange(l);
        if (Lazy.TryGetValue(key, out bl)) foreach (Blk k in bl) {
            Dictionary<long, List<Rec>> d = new Dictionary<long, List<Rec>>();
            AddLines(Gunzip(ReadAt(k.Path, k.Off, k.Len)), 0, k.Lines, d, key, k.Scale);
            if (d.TryGetValue(key, out l)) r.AddRange(l);
        }
        return r;
    }
    public static void Clear() { Data = new Dictionary<long, List<Rec>>(); Lazy = new Dictionary<long, List<Blk>>(); }
    public static long LazyLines(int s, int w) { long n = 0; List<Blk> bl; if (Lazy.TryGetValue(TileKey(s, w), out bl)) foreach (Blk k in bl) n += k.Lines; return n; }
    public static long LazyPoints(int s, int w) { long n = 0; List<Blk> bl; if (Lazy.TryGetValue(TileKey(s, w), out bl)) foreach (Blk k in bl) n += k.Points; return n; }
    public static int[] DataTiles() {
        HashSet<long> all = new HashSet<long>(Data.Keys); all.UnionWith(Lazy.Keys);
        List<int> r = new List<int>();
        foreach (long k in all) { r.Add((int)(k >> 16) - 1000); r.Add((int)(k & 0xFFFF) - 1000); }
        return r.ToArray();
    }
    static List<double[]> ToLL(int[] ints) { List<double[]> r = new List<double[]>(ints.Length / 2); for (int i = 0; i < ints.Length; i += 2) r.Add(Utm(ints[i] / 10.0, ints[i + 1] / 10.0)); return r; }

    static List<List<double[]>> Clip(List<double[]> pts, int w, int s) {
        List<List<double[]>> outp = new List<List<double[]>>(); List<double[]> cur = new List<double[]>();
        for (int i = 0; i + 1 < pts.Count; i++) {
            double x0 = pts[i][0], y0 = pts[i][1], dx = pts[i + 1][0] - x0, dy = pts[i + 1][1] - y0, u0 = 0.0, u1 = 1.0; bool ok = true;
            double[] P = { -dx, dx, -dy, dy }, Q = { x0 - w, w + 1 - x0, y0 - s, s + 1 - y0 };
            for (int k = 0; k < 4; k++) {
                if (P[k] == 0) { if (Q[k] < 0) ok = false; }
                else { double u = Q[k] / P[k]; if (P[k] < 0) u0 = Math.Max(u0, u); else u1 = Math.Min(u1, u); }
            }
            if (!ok || u0 > u1) { if (cur.Count > 1) outp.Add(cur); cur = new List<double[]>(); continue; }
            double[] a = { x0 + u0 * dx, y0 + u0 * dy }, b = { x0 + u1 * dx, y0 + u1 * dy };
            if (cur.Count > 0 && cur[cur.Count - 1][0] == a[0] && cur[cur.Count - 1][1] == a[1]) cur.Add(b);
            else { if (cur.Count > 1) outp.Add(cur); cur = new List<double[]>(); cur.Add(a); cur.Add(b); }
        }
        if (cur.Count > 1) outp.Add(cur);
        return outp;
    }
    // polygon clipped to the tile (Sutherland-Hodgman), edges in the order west, east, south, north
    static List<double[]> ClipPoly(List<double[]> pts, int w, int s) {
        List<double[]> p = new List<double[]>(pts);
        for (int edge = 0; edge < 4 && p.Count > 0; edge++) {
            List<double[]> outp = new List<double[]>();
            for (int i = 0; i < p.Count; i++) {
                double[] a = p[i == 0 ? p.Count - 1 : i - 1], b = p[i];
                bool ia = Inside(a, edge, w, s), ib = Inside(b, edge, w, s);
                if (ib) { if (!ia) outp.Add(Inter(a, b, edge, w, s)); outp.Add(b); }
                else if (ia) outp.Add(Inter(a, b, edge, w, s));
            }
            p = outp;
        }
        return p;
    }
    static bool Inside(double[] q, int edge, int w, int s) {
        switch (edge) { case 0: return q[0] >= w; case 1: return q[0] <= w + 1; case 2: return q[1] >= s; default: return q[1] <= s + 1; }
    }
    static double[] Inter(double[] a, double[] b, int edge, int w, int s) {
        if (edge < 2) { double x = edge == 0 ? w : w + 1; double t = (x - a[0]) / (b[0] - a[0]); return new double[] { x, a[1] + t * (b[1] - a[1]) }; }
        double y = edge == 2 ? s : s + 1; double u = (y - a[1]) / (b[1] - a[1]); return new double[] { a[0] + u * (b[0] - a[0]), y };
    }
    static List<double[]> AreaRing(List<double[]> pts, int w, int s) {
        if (pts.Count > 1 && pts[0][0] == pts[pts.Count - 1][0] && pts[0][1] == pts[pts.Count - 1][1]) pts = pts.GetRange(0, pts.Count - 1);
        if (pts.Count < 3) return null;
        double mnx = double.MaxValue, mxx = double.MinValue, mny = double.MaxValue, mxy = double.MinValue;
        foreach (double[] p in pts) { if (p[0] < mnx) mnx = p[0]; if (p[0] > mxx) mxx = p[0]; if (p[1] < mny) mny = p[1]; if (p[1] > mxy) mxy = p[1]; }
        if (mnx < w || mxx > w + 1 || mny < s || mxy > s + 1) { pts = ClipPoly(pts, w, s); if (pts.Count < 3) return null; }
        double area = 0.0;
        for (int i = 0; i < pts.Count; i++) { double[] p0 = pts[i == 0 ? pts.Count - 1 : i - 1], p1 = pts[i]; area += p0[0] * p1[1] - p1[0] * p0[1]; }
        if (area < 0) { pts = new List<double[]>(pts); pts.Reverse(); }
        while (pts.Count > 255) pts = Half(pts);
        List<double[]> r = new List<double[]>(pts.Count);
        foreach (double[] p in pts) r.Add(new double[] { Math.Min(Math.Max(p[0], w), w + 1), Math.Min(Math.Max(p[1], s), s + 1) });
        return r;
    }
    static List<double[]> Half(List<double[]> pts) { List<double[]> h = new List<double[]>(); for (int i = 0; i < pts.Count; i += 2) h.Add(pts[i]); return h; }

    // --- tile geometry
    class Geo { public int S, W; public double Kx, Ky = 110574.0;
        public Geo(int s, int w) { S = s; W = w; Kx = 111320.0 * Math.Cos((s + 0.5) / Deg); }
        public double[] ToM(double[] p, double[] o) { return new double[] { (p[0] - o[0]) * Kx, (p[1] - o[1]) * Ky }; }
        public double[] ToLL(double mx, double my, double[] o) { return new double[] { o[0] + mx / Kx, o[1] + my / Ky }; }
        public double[] Clamp(double[] p) { return new double[] { Math.Min(Math.Max(p[0], W), W + 1), Math.Min(Math.Max(p[1], S), S + 1) }; }
        public long Cell(double[] p) { return Key((long)Math.Floor((p[0] - W) * Kx / 20.0), (long)Math.Floor((p[1] - S) * Ky / 20.0)); }
        public bool Near(HashSet<long> set, double[] p) {
            long cx = (long)Math.Floor((p[0] - W) * Kx / 20.0), cy = (long)Math.Floor((p[1] - S) * Ky / 20.0);
            for (int i = -1; i <= 1; i++) for (int j = -1; j <= 1; j++) if (set.Contains(Key(cx + i, cy + j))) return true;
            return false;
        }
        public bool HalfNear(HashSet<long> set, List<double[]> pts) { int hit = 0; foreach (double[] p in pts) if (Near(set, p)) hit++; return hit * 2 >= pts.Count; }
    }
    static long Key(long x, long y) { return (x << 32) ^ (y & 0xFFFFFFFFL); }
    static List<double[]> Resample(Geo g, List<double[]> line, double step, Lcg rng) {
        double[] o = line[0]; List<double[]> outp = new List<double[]>(); double acc = 0.0, nxt = step * rng.Next();
        for (int i = 0; i + 1 < line.Count; i++) {
            double[] a = g.ToM(line[i], o), b = g.ToM(line[i + 1], o);
            double L = Hyp(b[0] - a[0], b[1] - a[1]);
            if (L == 0) continue;
            double ux = (b[0] - a[0]) / L, uy = (b[1] - a[1]) / L;
            while (nxt <= acc + L) { double d = nxt - acc; outp.Add(new double[] { a[0] + ux * d, a[1] + uy * d, ux, uy }); nxt += step; }
            acc += L;
        }
        return outp;
    }
    static List<double[]> Ribbon(Geo g, List<double[]> line, double half) {
        double[] o = line[0]; List<double[]> q = new List<double[]>(); q.Add(g.ToM(line[0], o));
        for (int i = 1; i < line.Count; i++) { double[] p = g.ToM(line[i], o); double[] l = q[q.Count - 1]; if (Hyp(p[0] - l[0], p[1] - l[1]) > 0.3) q.Add(p); }
        if (q.Count < 2) return null;
        List<double[]> n = new List<double[]>();
        for (int i = 0; i + 1 < q.Count; i++) { double L = Hyp(q[i + 1][0] - q[i][0], q[i + 1][1] - q[i][1]); n.Add(new double[] { (q[i + 1][1] - q[i][1]) / L, -(q[i + 1][0] - q[i][0]) / L }); }
        List<double[]> left = new List<double[]>(), right = new List<double[]>();
        for (int i = 0; i < q.Count; i++) {
            double nx, ny;
            if (i == 0) { nx = n[0][0]; ny = n[0][1]; }
            else if (i == q.Count - 1) { nx = n[n.Count - 1][0]; ny = n[n.Count - 1][1]; }
            else {
                nx = n[i - 1][0] + n[i][0]; ny = n[i - 1][1] + n[i][1]; double L = Hyp(nx, ny);
                if (L < 1e-6) { nx = n[i][0]; ny = n[i][1]; }
                else { nx = nx / L; ny = ny / L; double c = nx * n[i][0] + ny * n[i][1]; double f = 1 / Math.Max(c, 0.5); nx = nx * f; ny = ny * f; }
            }
            right.Add(g.ToLL(q[i][0] + nx * half, q[i][1] + ny * half, o)); left.Add(g.ToLL(q[i][0] - nx * half, q[i][1] - ny * half, o));
        }
        left.Reverse(); right.AddRange(left); return right;
    }

    // --- DSF reading (forest and facade polygons of a simHeaven tile)
    class Feat { public int D; public int P; public List<double[]> Pts; public Feat(int d, int p, List<double[]> pts) { D = d; P = p; Pts = pts; } }
    static string Id(byte[] b, int o) { return new string(new char[] { (char)b[o + 3], (char)b[o + 2], (char)b[o + 1], (char)b[o] }); }
    static List<int[]> Atoms(byte[] b, int o, int end) { List<int[]> r = new List<int[]>(); while (o < end) { int ln = BitConverter.ToInt32(b, o + 4); r.Add(new int[] { o, ln }); o += ln; } return r; }
    static int Plane(byte[] d, int o, int n, ushort[] vals) {
        int enc = d[o]; o++; int c = 0;
        if (enc == 0 || enc == 1) { for (int i = 0; i < n; i++) vals[i] = BitConverter.ToUInt16(d, o + 2 * i); o += 2 * n; }
        else {
            while (c < n) {
                int k = d[o]; o++;
                if ((k & 0x80) != 0) { ushort v = BitConverter.ToUInt16(d, o); o += 2; for (int i = 0; i < (k & 0x7F); i++) vals[c++] = v; }
                else { for (int i = 0; i < k; i++) vals[c++] = BitConverter.ToUInt16(d, o + 2 * i); o += 2 * k; }
            }
        }
        if (enc == 1 || enc == 3) { int acc = 0; for (int i = 0; i < n; i++) { acc = (acc + vals[i]) & 0xFFFF; vals[i] = (ushort)acc; } }
        return o;
    }
    static List<object[]> ReadDsf(string path, string[] wanted) {
        HashSet<string> want = new HashSet<string>(wanted);
        byte[] b = File.ReadAllBytes(path);
        if (Encoding.ASCII.GetString(b, 0, 8) != "XPLNEDSF") throw new Exception("not a DSF file (compressed?): " + path);
        int dO = -1, dL = 0, gO = 0, gL = 0, cO = 0, cL = 0;
        foreach (int[] a in Atoms(b, 12, b.Length - 16)) {
            string id = Id(b, a[0]);
            if (id == "DEFN" && dO < 0) { dO = a[0] + 8; dL = a[1] - 8; }
            else if (id == "GEOD" && gL == 0) { gO = a[0] + 8; gL = a[1] - 8; }
            else if (id == "CMDS" && cL == 0) { cO = a[0] + 8; cL = a[1] - 8; }
        }
        List<string> polyd = new List<string>();
        foreach (int[] a in Atoms(b, dO, dO + dL)) {
            if (Id(b, a[0]) != "POLY") continue;
            int st = a[0] + 8, en = a[0] + a[1];
            for (int i = st; i < en; i++) if (b[i] == 0) { polyd.Add(Encoding.UTF8.GetString(b, st, i - st)); st = i + 1; }
        }
        List<ushort[][]> planes = new List<ushort[][]>(); List<float[]> scal = new List<float[]>();
        foreach (int[] a in Atoms(b, gO, gO + gL)) {
            string id = Id(b, a[0]); int p = a[0] + 8;
            if (id == "POOL") {
                int n = BitConverter.ToInt32(b, p), k = b[p + 4]; int o = p + 5; ushort[][] pl = new ushort[k][];
                for (int j = 0; j < k; j++) { pl[j] = new ushort[n]; o = Plane(b, o, n, pl[j]); }
                planes.Add(pl);
            } else if (id == "SCAL") {
                int m = (a[1] - 8) / 4; float[] sc = new float[m]; for (int j = 0; j < m; j++) sc[j] = BitConverter.ToSingle(b, p + 4 * j); scal.Add(sc);
            }
        }
        List<object[]> outp = new List<object[]>();
        int pool = 0, def = 0, oo = cO, end = cO + cL;
        Action<int, int[]> add = delegate (int prm, int[] idx) {
            if (def >= polyd.Count) return;
            string nm = polyd[def];
            if (!want.Contains(nm)) return;
            ushort[][] pl = planes[pool]; float[] sc = scal[pool]; List<double[]> pts = new List<double[]>(idx.Length);
            foreach (int i in idx) pts.Add(new double[] { pl[0][i] / 65535.0 * sc[0] + sc[1], pl[1][i] / 65535.0 * sc[2] + sc[3] });
            outp.Add(new object[] { nm, prm, pts });
        };
        while (oo < end) {
            int cid = b[oo]; oo++;
            switch (cid) {
                case 1: pool = BitConverter.ToUInt16(b, oo); oo += 2; break;
                case 2: oo += 4; break;
                case 3: def = b[oo]; oo += 1; break;
                case 4: def = BitConverter.ToUInt16(b, oo); oo += 2; break;
                case 5: def = BitConverter.ToInt32(b, oo); oo += 4; break;
                case 6: oo += 1; break;
                case 7: oo += 2; break;
                case 8: oo += 4; break;
                case 9: case 23: case 26: case 29: oo += 1 + 2 * b[oo]; break;
                case 10: oo += 4; break;
                case 11: case 24: case 27: case 30: oo += 1 + 4 * b[oo]; break;
                case 12: { int prm = BitConverter.ToUInt16(b, oo), k = b[oo + 2]; oo += 3; int[] idx = new int[k]; for (int i = 0; i < k; i++) idx[i] = BitConverter.ToUInt16(b, oo + 2 * i); oo += 2 * k; add(prm, idx); break; }
                case 13: { int prm = BitConverter.ToUInt16(b, oo), a0 = BitConverter.ToUInt16(b, oo + 2), e0 = BitConverter.ToUInt16(b, oo + 4); oo += 6; int[] idx = new int[Math.Max(0, e0 - a0)]; for (int i = 0; i < idx.Length; i++) idx[i] = a0 + i; add(prm, idx); break; }
                case 14: { int prm = BitConverter.ToUInt16(b, oo), w = b[oo + 2]; oo += 3; int[] first = null;
                    for (int j = 0; j < w; j++) { int k = b[oo]; oo++; int[] idx = new int[k]; for (int i = 0; i < k; i++) idx[i] = BitConverter.ToUInt16(b, oo + 2 * i); oo += 2 * k; if (first == null) first = idx; }
                    if (first != null && first.Length > 0) add(prm, first); break; }
                case 15: { int prm = BitConverter.ToUInt16(b, oo), w = b[oo + 2]; oo += 3; int a0 = BitConverter.ToUInt16(b, oo), e0 = BitConverter.ToUInt16(b, oo + 2); oo += 2 * (w + 1);
                    int[] idx = new int[Math.Max(0, e0 - a0)]; for (int i = 0; i < idx.Length; i++) idx[i] = a0 + i; add(prm, idx); break; }
                case 16: break;
                case 17: oo += 1; break;
                case 18: oo += 9; break;
                case 25: case 28: case 31: oo += 4; break;
                case 32: oo += 1 + b[oo]; break;
                case 33: oo += 2 + BitConverter.ToUInt16(b, oo); break;
                case 34: oo += 4 + BitConverter.ToInt32(b, oo); break;
                default: throw new Exception("unknown DSF command " + cid + " in " + path);
            }
        }
        return outp;
    }

    static List<double[]> ClampAll(Geo g, List<double[]> r) { List<double[]> c = new List<double[]>(r.Count); foreach (double[] p in r) c.Add(g.Clamp(p)); return c; }
    static void Ribbons(Geo g, List<double[]> line, List<Feat> feats, ref int n) {
        for (int i = 0; i < line.Count - 1; i += 99) {
            List<double[]> r = Ribbon(g, line.GetRange(i, Math.Min(100, line.Count - i)), 0.8);
            if (r != null) { feats.Add(new Feat(0, 255, ClampAll(g, r))); n++; }
        }
    }

    // --- one tile: returns DSF bytes; counts in LastMap / LastKept
    public static int LastMap, LastKept;
    static readonly string[] ProHedges = { "simheaven/ground/hedge_low.fac", "simheaven/ground/hedge_high.fac", "simheaven/ground/hedge_low.for", "simheaven/ground/hedge_high.for" };
    static readonly string[] FreeHedges = { "simheaven/forests/hedge.for" };
    static readonly string[] Rows = { "simheaven/forests/random_tree.for" };
    public static byte[] BuildTile(int s, int w, string kind, string p1, string p2, bool knick, string agent, string vHedge, string vRow) {
        int m, k; byte[] b = BuildTileC(s, w, kind, p1, p2, knick, agent, vHedge, vRow, out m, out k); LastMap = m; LastKept = k; return b;
    }
    public static byte[] BuildTileC(int s, int w, string kind, string p1, string p2, bool knick, string agent, string vHedge, string vRow, out int outMap, out int outKept) {
        // PowerShell passes a missing path as an empty string, not as null: treat both as none
        if (string.IsNullOrEmpty(kind)) kind = null; if (string.IsNullOrEmpty(p1)) p1 = null; if (string.IsNullOrEmpty(p2)) p2 = null;
        Geo g = new Geo(s, w); Lcg rng = new Lcg(s * 1000 + w);
        List<Feat> feats = new List<Feat>(); int nMap = 0;
        List<Rec> recs = TileRecs(s, w);
        List<int[]>[] lines = new List<int[]>[10]; for (int c = 0; c < 10; c++) lines[c] = new List<int[]>();
        foreach (Rec r in recs) lines[r.Code].Add(r.Ints);
        List<object[]> srcRows = new List<object[]>();
        if (kind != null && (p2 != null || kind == "free")) srcRows = ReadDsf(kind == "pro" ? p2 : p1, Rows);
        HashSet<long> rowCells = new HashSet<long>();
        if (!knick) foreach (object[] f in srcRows) foreach (double[] p in (List<double[]>)f[2]) rowCells.Add(g.Cell(p));
        Func<List<double[]>, bool> nearRows = delegate (List<double[]> pts) { return rowCells.Count > 0 && g.HalfNear(rowCells, pts); };
        // official maps
        for (int ci = 0; ci < 2; ci++)
            foreach (int[] ints in lines[ci])
                foreach (List<double[]> piece in Clip(ToLL(ints), w, s)) Ribbons(g, piece, feats, ref nMap);
        for (int ci = 2; ci < 4; ci++) {
            double[] offs = ci == 2 ? new double[] { 0.0 } : new double[] { -5.0, 5.0 }; double step = ci == 2 ? 7.0 : 8.0;
            foreach (int[] ints in lines[ci])
                foreach (List<double[]> piece in Clip(ToLL(ints), w, s)) {
                    if (nearRows(piece)) continue;
                    foreach (double off in offs) {
                        double[] o = piece[0]; List<double[]> pts = Resample(g, piece, step, rng); List<double[]> ll = new List<double[]>(pts.Count);
                        foreach (double[] p in pts) { double jx = rng.Next() - 0.5; double jy = rng.Next() - 0.5; ll.Add(g.Clamp(g.ToLL(p[0] + p[3] * off + jx, p[1] - p[2] * off + jy, o))); }
                        for (int i = 0; i < ll.Count; i += 250) { feats.Add(new Feat(1, 767, ll.GetRange(i, Math.Min(250, ll.Count - i)))); nMap++; }
                    }
                }
        }
        for (int ci = 4; ci < 10; ci++) {
            if (ci == 7 || ci == 8 || (ci == 9 && !Towns)) continue;
            int d = ci == 4 ? 0 : 1;
            foreach (int[] ints in lines[ci]) {
                List<double[]> ll = ToLL(ints);
                if (d == 1 && nearRows(ll)) continue;
                List<double[]> r = AreaRing(ll, w, s);
                if (r != null) { feats.Add(new Feat(d, 255, r)); nMap++; }
            }
        }
        // single trees (Trees Outside Woodland): one tree per point, sorted into 0.02 degree cells, 250 per feature
        List<double[]> tp = new List<double[]>(); List<long> tk = new List<long>();
        for (int ci = 7; ci < 9; ci++) {
            if (ci == 8 && !Towns) continue;
            foreach (int[] ints in lines[ci]) {
                double[] p = Utm(ints[0] / 10.0, ints[1] / 10.0);
                if (p[0] < w || p[0] >= w + 1 || p[1] < s || p[1] >= s + 1) continue;
                tk.Add(((long)Math.Floor((p[1] - s) * 50) * 100 + (long)Math.Floor((p[0] - w) * 50)) * 100000000L + tp.Count); tp.Add(p);
            }
        }
        long[] tks = tk.ToArray(); Array.Sort(tks);
        List<double[]> tps = new List<double[]>(tp.Count); foreach (long k in tks) tps.Add(tp[(int)(k % 100000000L)]);
        for (int i = 0; i < tps.Count; i += 250) { feats.Add(new Feat(1, 767, tps.GetRange(i, Math.Min(250, tps.Count - i)))); nMap++; }
        // where the official maps have something: 20 m cells along every line and outline
        HashSet<long> cov = new HashSet<long>();
        for (int ci = 0; ci < 7; ci++)
            foreach (int[] ints in lines[ci]) {
                List<double[]> ll = ToLL(ints);
                if (ci >= 4) ll.Add(ll[0]);
                double[] o = ll[0];
                foreach (double[] p in Resample(g, ll, 10.0, new Lcg(0))) cov.Add(g.Cell(g.ToLL(p[0], p[1], o)));
            }
        int kept = 0;
        if (kind != null) {
            foreach (object[] f in ReadDsf(p1, kind == "pro" ? ProHedges : FreeHedges)) {
                string nm = (string)f[0]; int prm = (int)f[1]; List<double[]> pts = (List<double[]>)f[2];
                if (pts.Count == 0 || g.HalfNear(cov, pts)) continue;
                if (nm.EndsWith(".fac")) { int dummy = 0; Ribbons(g, pts, feats, ref dummy); }
                else { while (pts.Count > 255) pts = Half(pts); feats.Add(new Feat(0, prm < 512 ? prm : 255, pts)); }
                kept++;
            }
            if (knick)
                foreach (object[] f in srcRows) {
                    int prm = (int)f[1]; List<double[]> pts = (List<double[]>)f[2];
                    if (pts.Count == 0 || g.HalfNear(cov, pts)) continue;
                    if (prm >= 512) { for (int i = 0; i < pts.Count; i += 250) feats.Add(new Feat(1, prm, pts.GetRange(i, Math.Min(250, pts.Count - i)))); }
                    else { while (pts.Count > 255) pts = Half(pts); feats.Add(new Feat(1, prm, pts)); }
                    kept++;
                }
        }
        outMap = nMap; outKept = kept;
        return WriteDsf(s, w, new string[] { vHedge, vRow }, feats, agent);
    }

    static void Atom(MemoryStream m, string id, byte[] payload) {
        m.WriteByte((byte)id[3]); m.WriteByte((byte)id[2]); m.WriteByte((byte)id[1]); m.WriteByte((byte)id[0]);
        byte[] l = BitConverter.GetBytes(8 + payload.Length); m.Write(l, 0, 4); m.Write(payload, 0, payload.Length);
    }
    static byte[] Stab(string[] a) { MemoryStream m = new MemoryStream(); foreach (string x in a) { byte[] b = Encoding.UTF8.GetBytes(x); m.Write(b, 0, b.Length); m.WriteByte(0); } return m.ToArray(); }
    static byte[] Wrap(string id, byte[] payload) { MemoryStream m = new MemoryStream(); Atom(m, id, payload); return m.ToArray(); }
    static byte[] Cat(params byte[][] a) { MemoryStream m = new MemoryStream(); foreach (byte[] x in a) m.Write(x, 0, x.Length); return m.ToArray(); }

    static byte[] WriteDsf(int s, int w, string[] defs, List<Feat> feats, string agent) {
        SortedDictionary<long, List<Feat>> groups = new SortedDictionary<long, List<Feat>>();
        foreach (Feat f in feats) {
            long gx = (long)(int)((f.Pts[0][0] - w) * 16), gy = (long)(int)((f.Pts[0][1] - s) * 16);
            long key = (gx + 1000000) * 10000000 + (gy + 1000000);
            List<Feat> l; if (!groups.TryGetValue(key, out l)) { l = new List<Feat>(); groups[key] = l; } l.Add(f);
        }
        List<ushort[][]> pq = new List<ushort[][]>(); List<float[]> ps = new List<float[]>(); MemoryStream cmd = new MemoryStream();
        foreach (List<Feat> fs in groups.Values) {
            int i = 0;
            while (i < fs.Count) {
                List<Feat> batch = new List<Feat>(); int cnt = 0;
                while (i < fs.Count && cnt + fs[i].Pts.Count <= 65000) { batch.Add(fs[i]); cnt += fs[i].Pts.Count; i++; }
                double mnx = double.MaxValue, mny = double.MaxValue, mxx = double.MinValue, mxy = double.MinValue;
                foreach (Feat f in batch) foreach (double[] p in f.Pts) { if (p[0] < mnx) mnx = p[0]; if (p[0] > mxx) mxx = p[0]; if (p[1] < mny) mny = p[1]; if (p[1] > mxy) mxy = p[1]; }
                double x0 = (double)(float)mnx, y0 = (double)(float)mny;
                double sx = Math.Max(mxx - x0, 1e-6) * 1.000001, sy = Math.Max(mxy - y0, 1e-6) * 1.000001;
                List<ushort> qx = new List<ushort>(cnt), qy = new List<ushort>(cnt);
                cmd.WriteByte(1); cmd.Write(BitConverter.GetBytes((ushort)pq.Count), 0, 2);
                int cur = -1;
                foreach (Feat f in batch) {
                    if (f.D != cur) { cmd.WriteByte(3); cmd.WriteByte((byte)f.D); cur = f.D; }
                    cmd.WriteByte(12); cmd.Write(BitConverter.GetBytes((ushort)f.P), 0, 2); cmd.WriteByte((byte)f.Pts.Count);
                    foreach (double[] p in f.Pts) {
                        cmd.Write(BitConverter.GetBytes((ushort)qx.Count), 0, 2);
                        qx.Add((ushort)Math.Min(65535, Math.Max(0, (int)Math.Floor((p[0] - x0) / sx * 65535 + 0.5))));
                        qy.Add((ushort)Math.Min(65535, Math.Max(0, (int)Math.Floor((p[1] - y0) / sy * 65535 + 0.5))));
                    }
                }
                pq.Add(new ushort[][] { qx.ToArray(), qy.ToArray() }); ps.Add(new float[] { (float)sx, (float)x0, (float)sy, (float)y0 });
            }
        }
        string[] props = { "sim/planet", "earth", "sim/overlay", "1", "sim/creation_agent", agent,
                           "sim/west", w.ToString(), "sim/east", (w + 1).ToString(), "sim/north", (s + 1).ToString(), "sim/south", s.ToString() };
        byte[] head = Wrap("HEAD", Wrap("PROP", Stab(props)));
        byte[] defn = Wrap("DEFN", Cat(Wrap("TERT", new byte[0]), Wrap("OBJT", new byte[0]), Wrap("POLY", Stab(defs)), Wrap("NETW", new byte[0]), Wrap("DEMN", new byte[0])));
        MemoryStream gm = new MemoryStream();
        foreach (ushort[][] q in pq) {
            MemoryStream p = new MemoryStream(); p.Write(BitConverter.GetBytes(q[0].Length), 0, 4); p.WriteByte(2);
            for (int k = 0; k < 2; k++) { p.WriteByte(0); foreach (ushort v in q[k]) p.Write(BitConverter.GetBytes(v), 0, 2); }
            Atom(gm, "POOL", p.ToArray());
        }
        foreach (float[] sc in ps) { MemoryStream p = new MemoryStream(); foreach (float v in sc) p.Write(BitConverter.GetBytes(v), 0, 4); Atom(gm, "SCAL", p.ToArray()); }
        byte[] body = Cat(Encoding.ASCII.GetBytes("XPLNEDSF"), BitConverter.GetBytes(1), head, defn, Wrap("GEOD", gm.ToArray()), Wrap("CMDS", cmd.ToArray()));
        byte[] md5; using (MD5 h = MD5.Create()) md5 = h.ComputeHash(body);
        return Cat(body, md5);
    }
}
"@ $kmRefs
}

} catch {
    Write-Host ''
    Write-Host '  ERROR: Windows could not prepare the fast part of the tool (C# code compiled by PowerShell).' -ForegroundColor Red
    Write-Host "  $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
    Write-Host '  If your antivirus reported a file: that is a false positive. PowerShell compiles the C# part' -ForegroundColor Yellow
    Write-Host '  of XP12_ForestTweak.ps1 (readable in the script) once into a .NET file in the folder' -ForegroundColor Yellow
    Write-Host "  $env:LOCALAPPDATA\ForestDensityTweak - add this folder as an exception in your antivirus." -ForegroundColor Yellow
    Write-Host '  Details: README, section "Antivirus warning (Windows)".' -ForegroundColor Yellow
    if ($FdtLib) { throw "Windows could not prepare the fast part of the tool: $($_.Exception.Message)" }
    exit 1
}

# ---------------------------------------------------------------- input
function Parse-Value([string]$a, [double]$min) {
    # tolerant: '0.7', '0,7', '.7', '70', '70 %' -> 0.7; $null if not valid
    $s = $a.Trim().Replace(',', '.').TrimEnd('%').Trim()
    $v = 0.0
    if (-not [double]::TryParse($s, [Globalization.NumberStyles]::Float, $Inv, [ref]$v)) { return $null }
    if ($v -gt 1.0 -and $v -le 100.0) { $v = $v / 100.0 }
    $v = Rnd $v 3
    if ($v -ge $min -and $v -le 1.0) { return $v }
    return $null
}

function Read-Value([double]$min, [double]$current, [string]$what) {
    while ($true) {
        $a = (Read-Host "  Type a value from $(Fmt $min) to 1.0, or press Enter for $(Fmt $current)").Trim()
        if ($a -eq '') { return $current }
        $v = Parse-Value $a $min
        if ($null -ne $v) { return $v }
        Warn "  '$a' is not a valid $what. Example: 0.7"
    }
}

function Ask-Yes([string]$prompt) { $a = (Read-Host $prompt).Trim(); return ($a -eq '' -or $a -match '^[yYjJ]') }

# ---------------------------------------------------------------- X-Plane path
function Test-XP($p) { $p -and (Test-Path -LiteralPath (Join-Path $p 'Resources/default scenery')) -and (Test-Path -LiteralPath (Join-Path $p 'Custom Scenery')) }

function Find-XPlane {
    # optional: path as first argument, e.g. XP12_ForestTweak.ps1 "D:\X-Plane 12"
    if ($args.Count -gt 0 -and $args[0]) { if (Test-XP $args[0]) { return $args[0] }; throw "No X-Plane 12 folder at '$($args[0])'." }
    # the tool folder itself, or up to two levels above it (e.g. X-Plane 12\XP12_ForestTweak\Windows)
    $d = $PSScriptRoot
    for ($k = 0; $k -lt 3 -and $d; $k++) { if (Test-XP $d) { return $d }; $d = Split-Path -Parent $d }
    $cands = @()
    $inst = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'x-plane_install_12.txt' } else { '' }
    if ($inst -and (Test-Path -LiteralPath $inst)) {
        foreach ($l in Get-Content -LiteralPath $inst) {
            $p = $l.Trim().TrimEnd('\', '/')
            if (Test-XP $p) { $cands += $p }
        }
    }
    $cands = @($cands | Select-Object -Unique)
    if ($cands.Count -eq 1) {
        if (Ask-Yes "  X-Plane 12 found at '$($cands[0])'. Use it? [Y/n]") { return $cands[0] }
    } elseif ($cands.Count -gt 1) {
        Write-Host '  Several X-Plane 12 installations found:'
        for ($i = 0; $i -lt $cands.Count; $i++) { Write-Host "    [$($i+1)] $($cands[$i])" }
        $a = Read-Host '  Number (or Enter to type a path)'
        if ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -le $cands.Count) { return $cands[[int]$a - 1] }
    }
    while ($true) {
        $p = (Read-Host '  Path to your X-Plane 12 folder (contains X-Plane.exe)').Trim('"', ' ').TrimEnd('\')
        if (Test-XP $p) { return $p }
        Warn '  -> Resources\default scenery / Custom Scenery not found there.'
    }
}

function Find-GFv2($xp) {
    @(Get-ChildItem -LiteralPath (Join-Path $xp 'Custom Scenery') -Directory |
      Where-Object { $_.Name -match '^Global[ _-]?Forests' -and $_.Name -match 'v2' } | ForEach-Object { $_.FullName })
}

function Get-GfOutside($xp) {
    # Global Forests v2 folders listed with a full path in scenery_packs.ini outside Custom Scenery (e.g. Orbx
    # Central installs). Only reported: the tool does not tweak or move them.
    $out = @()
    $ini = $null; try { $ini = Read-Ini $xp } catch { }
    if (-not $ini) { return $out }
    $cs = [IO.Path]::GetFullPath((Join-Path $xp 'Custom Scenery')).TrimEnd('\', '/')
    foreach ($l in $ini.Lines) {
        if ($l -notmatch '(?i)^SCENERY_PACK(?:_DISABLED)?\s+(.+?)\s*$') { continue }
        $p = $Matches[1].TrimEnd('/', '\')
        $name = @($p -split '[/\\]')[-1]
        if ($name -notmatch '(?i)^Global[ _-]?Forests' -or $name -notmatch '(?i)v2') { continue }
        if ($p -notmatch '^([A-Za-z]:[/\\]|[/\\])') { continue }
        $parent = $null; try { $parent = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($p)).TrimEnd('\', '/') } catch { }
        if ($parent -and $parent -ine $cs -and $out -notcontains $p) { $out += $p }
    }
    return $out
}

function Get-Targets($xp, $gf, $Include = $null) {
    # $Include: $true / $false from the window, $null = ask (console)
    $def = Join-Path $xp 'Resources/default scenery/1200 forests'
    if (-not (Test-Path -LiteralPath $def)) { throw "Default forest folder not found: $def" }
    $t = @((Get-Item -LiteralPath $def).FullName)
    if ($null -eq $Include) {
        foreach ($g in @(Get-GfOutside $xp)) {
            Write-Host "  Global Forests v2 found outside Custom Scenery: $g"
            Write-Host '  It is not tweaked - only Global Forests v2 inside Custom Scenery can be tweaked.'
        }
    }
    if ($gf.Count -and $(if ($null -ne $Include) { [bool]$Include } else { Ask-Yes '  Global Forests v2 found. Tweak it too? [Y/n]' })) { $t += $gf }
    return $t
}

# ---------------------------------------------------------------- environment checks (display only)
function Test-XPRunning { [bool](Get-Process -Name 'X-Plane' -ErrorAction SilentlyContinue) }

function Test-Blocked {
    if (Test-XPRunning) { Warn "  X-Plane is running. Please quit X-Plane first - forest files can't be changed while it runs."; return $true }
    return $false
}

function Get-XPVersion($xp) {
    $lt = Join-Path $xp 'Log.txt'
    if (Test-Path -LiteralPath $lt) {
        $first = Get-Content -LiteralPath $lt -TotalCount 1
        if ($first -match 'X-Plane (\d+)\.(\d+)\.(\d+)(\S*)') { return @("$($Matches[1]).$($Matches[2])", "$($Matches[1]).$($Matches[2]).$($Matches[3])$($Matches[4])") }
    }
    return @($null, $null)
}

function Get-VegSlider($xp) {
    # vegetation density slider from X-Plane.prf (0-4, 4 = maximum)
    $prf = Join-Path $xp 'Output/preferences/X-Plane.prf'
    if (-not (Test-Path -LiteralPath $prf)) { return $null }
    foreach ($l in [IO.File]::ReadAllLines($prf, $Latin1)) {
        $tok = $l.Trim() -split '\s+'
        if ($tok.Count -ge 2 -and $tok[0] -eq 'renopt_vegetation_quality_04') { $v = 0.0; if ([double]::TryParse($tok[1], [Globalization.NumberStyles]::Float, $Inv, [ref]$v)) { return [int]$v } }
    }
    return $null
}

function Get-PackStates($xp) {
    # scenery_packs.ini: folder name (lower case) -> $true (enabled) / $false (disabled)
    $h = @{}
    $ini = Join-Path $xp 'Custom Scenery/scenery_packs.ini'
    if (Test-Path -LiteralPath $ini) {
        foreach ($l in [IO.File]::ReadAllLines($ini)) {
            if ($l -match '^\s*(SCENERY_PACK(?:_DISABLED)?)\s+(.+?)\s*$') {
                $name = ($Matches[2].Replace('\', '/').TrimEnd('/') -split '/')[-1].ToLower()
                $h[$name] = ($Matches[1] -eq 'SCENERY_PACK')
            }
        }
    }
    return $h
}

function Get-OtherForestAddons($xp) {
    # Custom Scenery folders that probably bring their own forests (not changed by this tool)
    $packs = Get-PackStates $xp
    @(Get-ChildItem -LiteralPath (Join-Path $xp 'Custom Scenery') -Directory | Sort-Object Name | Where-Object {
        $low = $_.Name.ToLower()
        -not ($low.StartsWith('simheaven') -or $low.StartsWith('global_forests') -or $low.StartsWith('global forests') -or $low.StartsWith('xp12_foresttweak')) -and
        $OtherRx.IsMatch($_.Name) -and -not ($packs.ContainsKey($low) -and -not $packs[$low])
    } | ForEach-Object { $_.Name })
}

function Start-UpdateCheck {
    # asks GitHub for the latest release in the background (max 3 s, silent if offline)
    try {
        Add-Type -AssemblyName System.Net.Http -ErrorAction SilentlyContinue
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $c = New-Object Net.Http.HttpClient
        $c.Timeout = [TimeSpan]::FromSeconds(3)
        $c.DefaultRequestHeaders.Add('User-Agent', 'xp12-forest-tweak')
        return $c.GetStringAsync("https://api.github.com/repos/$Repo/releases/latest")
    } catch { return $null }
}

# 1.7.1: hedge tiles and the hedge library built by this version or later are still current (same build);
# raise it only when the way hedges are built changes - then Apply / Check & repair rebuilds them
$HmBuild = '1.7.0'
function Test-HmCurrent([string]$v) { [bool]$v -and (Get-VTuple $v) -ge (Get-VTuple $HmBuild) }
function Get-VTuple([string]$s) { $n = @([regex]::Matches($s, '\d+') | Select-Object -First 3 | ForEach-Object { [int]$_.Value }); while ($n.Count -lt 3) { $n += 0 }; ($n[0] * 1000000 + $n[1] * 1000 + $n[2]) }

function Show-EnvHints($xp, $targets, $gf, $verShort, $verLong) {
    $v = Get-VegSlider $xp
    if ($null -ne $v -and $v -lt 4) {
        Warn '  Note    : the vegetation density slider in X-Plane is not at maximum. It limits what you see;'
        Warn '            set it to maximum (Settings > Graphics) to get the full effect.'
    }
    $packs = Get-PackStates $xp
    foreach ($g in $gf) {
        $name = Split-Path -Leaf $g; $low = $name.ToLower()
        $en = if ($packs.ContainsKey($low)) { $packs[$low] } else { $null }
        if (($targets -contains $g) -and $en -eq $false) { Warn "  Note    : $name is disabled in scenery_packs.ini - X-Plane doesn't show its forests." }
        if (-not ($targets -contains $g) -and $en -ne $false) { Warn "  Note    : $name is active in X-Plane but not tweaked - forests in its areas stay as they are." }
    }
    if ($verShort -and $verShort -ne $TestedXP) {
        Warn "  Note    : tested with X-Plane $TestedXP.x, you have $verLong. It should work; if forests look"
        Warn '            wrong, use Restore original and please report it.'
    }
}

# ---------------------------------------------------------------- backup log
function Get-TweakDir($xp) {
    $d = Join-Path $xp 'ForestDensityTweak'
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    return $d
}
function Get-LogPath($xp) { Join-Path (Get-TweakDir $xp) 'backup.log' }
function NormKey([string]$f) { $f.Replace('/', $Sep).Replace('\', $Sep) }

function Read-Log($log) {
    $h = @{}
    if (Test-Path -LiteralPath $log) {
        foreach ($l in [IO.File]::ReadAllLines($log)) {
            if ($l.Trim()) {
                try { $e = $l | ConvertFrom-Json } catch { continue }   # a line cut off by a crash: the file it names is handled as original
                $h[(NormKey $e.f)] = $e                                 # last entry per file wins; the macOS/Linux version writes '/'
            }
        }
    }
    return $h
}

function Write-Log($path, $entries) {
    # rewrites a log with one line per file (compact), via a temp file
    $tmp = "$path.tmp"
    [IO.File]::WriteAllLines($tmp, [string[]]@($entries | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 4 }), $Utf8)
    if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { [IO.File]::Move($tmp, $path) }
}

# ---------------------------------------------------------------- file helpers
function Read-Chunk($fs, [long]$offset, [int]$count) {
    $buf = New-Object byte[] $count; [void]$fs.Seek($offset, 'Begin'); $got = 0
    while ($got -lt $count) { $k = $fs.Read($buf, $got, $count - $got); if ($k -le 0) { break }; $got += $k }
    $Latin1.GetString($buf, 0, $got)
}

# A .for file = header (SPACING/RANDOM ...) + 3D mesh data (VERTEX/IDX) + tree list (TREE/TREE2) at the end.
# Only header and tree list are read and changed; the mesh data in between is copied byte for byte.
function Read-For($path, [switch]$Quick) {
    $fs = [IO.File]::OpenRead($path)
    try {
        $len  = $fs.Length
        $text = Read-Chunk $fs 0 ([Math]::Min($len, 65536))
        $m    = $HeaderEnd.Match($text)
        $hlen = if ($m.Success) { $m.Index } else { $text.Length }
        $head = $text.Substring(0, $hlen)
        # tree list starts after the last mesh data line
        $size = 131072
        while ($true) {
            $start = [Math]::Max([long]$hlen, $len - $size)
            $chunk = Read-Chunk $fs $start ([int]($len - $start))
            $mm = $MeshDataRx.Matches($chunk)
            if ($mm.Count -gt 0) { $last = $mm[$mm.Count - 1]; $tstart = $start + $last.Index + $last.Length; $tail = $chunk.Substring($last.Index + $last.Length); break }
            if ($start -eq $hlen) { $tstart = [long]$hlen; $tail = $chunk; break }
            $size *= 4
        }
        $bytes = $null
        if (-not $Quick) { $bytes = New-Object byte[] $len; [void]$fs.Seek(0, 'Begin'); $got = 0
            while ($got -lt $len) { $k = $fs.Read($bytes, $got, [int]($len - $got)); if ($k -le 0) { break }; $got += $k } }
    } finally { $fs.Close() }
    [pscustomobject]@{
        Bytes = $bytes; Len = $len; HeadLen = $hlen; Head = $head; TailStart = $tstart; Tail = $tail
        Lines  = @($LineRx.Matches($head) | ForEach-Object { $_.Value })
        TLines = @($TreeRx.Matches($tail) | ForEach-Object { $_.Value })
    }
}

function Get-RealDir($p) {
    # follows a link (junction or symbolic link) of the folder itself, e.g. Custom Scenery on another drive
    try {
        $i = Get-Item -LiteralPath $p -Force
        for ($n = 0; $n -lt 8 -and $i.LinkType -and $i.Target; $n++) {
            $t = @($i.Target)[0]
            if (-not [IO.Path]::IsPathRooted($t)) { $t = Join-Path (Split-Path -Parent $i.FullName) $t }
            $i = Get-Item -LiteralPath $t -Force
        }
        return $i.FullName
    } catch { return $p }
}
function Test-DiskOk($xp, [long]$needXp, [long]$needCs) {
    # enough free space (plus 1 GB reserve) for $needXp bytes in the X-Plane folder and $needCs bytes in
    # Custom Scenery, which may be a link to another drive; shows a message and returns $false if not
    $cs = Get-RealDir (Join-Path $xp 'Custom Scenery')
    $same = [IO.Path]::GetPathRoot($cs) -eq [IO.Path]::GetPathRoot((Get-RealDir $xp))
    $checks = @(,@($xp, ($needXp + $needCs)))      # (no 'if' expression here: it would unroll the inner arrays)
    if (-not $same) { $checks = @(@($xp, $needXp), @($cs, $needCs)) }
    foreach ($c in $checks) {
        if ($c[1] -and (Get-Free $c[0]) -lt $c[1] + 1GB) {
            Write-Host ("  Not enough free disk space on {0}: needs about {1:N1} GB plus 1 GB reserve, free {2:N1} GB." -f $c[0], ($c[1] / 1GB), ((Get-Free $c[0]) / 1GB)) -ForegroundColor Red
            return $false
        }
    }
    return $true
}
function Get-Free($path) {
    try { (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot((Get-RealDir (Resolve-Path -LiteralPath $path).ProviderPath)))).AvailableFreeSpace } catch { [long]::MaxValue }
}

function Write-Bytes($path, [byte[]]$out) {
    if ((Get-Free (Split-Path -Parent $path)) -lt $out.Length + $DiskMargin) { throw 'Not enough free disk space - stopped. Everything done so far is logged and safe.' }
    $tmp = "$path.fdt_tmp"
    [IO.File]::WriteAllBytes($tmp, $out)
    if (Test-Path -LiteralPath $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) }   # atomic swap, never a half-written .for
    else { [IO.File]::Move($tmp, $path) }
}

function Join-For($fo, [string]$newHead, [string]$newTail, [byte[]]$newMid = $null) {
    $hb  = $Latin1.GetBytes($newHead)
    $tb  = $Latin1.GetBytes($newTail)
    if ($null -eq $newMid) {
        $midLen = [int]($fo.TailStart - $fo.HeadLen)
        $newMid = New-Object byte[] $midLen
        [Array]::Copy($fo.Bytes, $fo.HeadLen, $newMid, 0, $midLen)
    }
    $out = New-Object byte[] ($hb.Length + $newMid.Length + $tb.Length)
    [Array]::Copy($hb, 0, $out, 0, $hb.Length)
    [Array]::Copy($newMid, 0, $out, $hb.Length, $newMid.Length)
    [Array]::Copy($tb, 0, $out, $hb.Length + $newMid.Length, $tb.Length)
    return ,$out
}

# 3D meshes used by TREE lines (drawn at their modelled size); TREE2 meshes are scaled by X-Plane
# via their nominal height and must not be touched. A mesh used by both is left alone.
function Get-TreeMeshes([string]$tail) {
    $t1 = @{}; $t2 = @{}; $kind = $null
    foreach ($line in $tail -split "`n") {
        $tok = $line.Trim() -split '\s+'
        if ($tok[0] -eq 'TREE')  { $kind = $t1 } elseif ($tok[0] -eq 'TREE2') { $kind = $t2 }
        elseif ($tok[0] -eq 'MESH_3D' -and $kind -and $tok.Count -gt 1) { $kind[$tok[1]] = 1 }
    }
    [string[]]@($t1.Keys | Where-Object { -not $t2.ContainsKey($_) })
}

function Get-BackupRoot($xp) { Join-Path $xp 'ForestDensityTweak/mesh_backup' }
function Get-BackupPath($xp, $rel) { Join-Path (Get-BackupRoot $xp) ($rel + '.gz') }

# replace the n-th regex match in $text with $list[n]
function Set-Seq([string]$text, $rx, $list) {
    $list = @($list); $parts = $rx.Matches($text); $sb = New-Object Text.StringBuilder; $pos = 0
    for ($j = 0; $j -lt $parts.Count -and $j -lt $list.Count; $j++) {
        [void]$sb.Append($text.Substring($pos, $parts[$j].Index - $pos)); [void]$sb.Append($list[$j]); $pos = $parts[$j].Index + $parts[$j].Length
    }
    [void]$sb.Append($text.Substring($pos)); $sb.ToString()
}

function Has($e, $name) { $e -and $e.PSObject.Properties[$name] }
function Get-H($e) { if (Has $e 'h') { [double]$e.h } else { 1.0 } }
function Get-HP($e) { if ((Get-H $e) -lt 1.0 -and (Has $e 'hp')) { [string]$e.hp } else { 'uniform' } }

function Get-MinSpacing([string]$head) {
    $v = @($LineRx.Matches($head) | Where-Object { $_.Groups[2].Value -eq 'SPACING' } |
           ForEach-Object { [Math]::Min([double]::Parse($_.Groups[4].Value, $Inv), [double]::Parse($_.Groups[6].Value, $Inv)) })
    if ($v.Count -eq 0) { return 0 }
    ($v | Measure-Object -Minimum).Minimum
}

function Same($a, $b) { ($a -join "`n") -eq ($b -join "`n") }

function Get-State($fo, $e) {
    if (-not $e) { return 'original' }
    $treesOk = (-not (Has $e 'nt')) -or (Same $fo.TLines $e.nt)
    if ((Same $fo.Lines $e.n) -and $treesOk) { return 'tweaked' }
    return 'original'     # restored by an update (or changed by the author) -> treat as original
}

function Get-Files($targets) {
    @(foreach ($t in $targets) { Get-ChildItem -LiteralPath $t -Recurse -File -Filter '*.for' | Where-Object { $_.Extension -eq '.for' } }) | Sort-Object FullName
}

function Rel($xp, $full) { $full.Substring($xp.Length).TrimStart('\', '/') }

function Remove-EmptyDirs($top) {
    $n = 0
    if (-not (Test-Path -LiteralPath $top)) { return 0 }
    foreach ($d in @(Get-ChildItem -LiteralPath $top -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending)) {
        if (-not (Get-ChildItem -LiteralPath $d.FullName -Force | Select-Object -First 1)) { try { Remove-Item -LiteralPath $d.FullName; $n++ } catch { } }
    }
    return $n
}

# ---------------------------------------------------------------- effective factors per file
function Get-HeightWeight([string]$rel) {
    # realistic profile: share of the height reduction a forest type gets
    $r = $rel.Replace('\', '/').ToLower(); $base = ($r -split '/')[-1]
    if ($ShrubRx.IsMatch($r)) { return 0.5 }                              # shrubs, cacti, orchards, fruit trees, agave, yucca
    if ($r.Contains('palm')) { return 0.8 }
    if ($r.Contains('needle') -or $base.StartsWith('coni')) { return 0.6 }  # conifers: often the tallest trees in reality
    return 1.0                                                            # broadleaf, mixed, woodland, cropland, single trees
}

function Get-Effective([string]$rel, [double]$x, [double]$h, [string]$hp) {
    # (spacing factor, height factor) actually used for one file
    $rl = $rel.Replace('\', '/').ToLower()
    $f = 1.0
    if ($x -lt 1.0 -and $rl.Contains('/cropland/')) { $f *= $CropFac }
    if ($x -lt 1.0 -and $rl.StartsWith('custom scenery/')) { $m = $SparseRx.Match($rl); if ($m.Success) { $f *= $SparseFac[$m.Groups[1].Value] } }
    $xe = if ($f -ne 1.0) { Rnd ($x * $f) 4 } else { $x }
    $he = $h
    if ($h -lt 1.0 -and $hp -eq 'realistic') { $he = Rnd (1.0 - (1.0 - $h) * (Get-HeightWeight $rel)) 4 }
    return @($xe, $he)
}

function Scale-Head([string]$head, [double]$xe) {
    # SPACING and RANDOM times xe. For natural forests (RANDOM 0.25 - 0.5 x SPACING) RANDOM is raised to
    # half the tree spacing: below that X-Plane leaves empty strips between the grid rows, which show up
    # as lines in dense forests. Planted rows (RANDOM below 0.25 x SPACING, e.g. orchards) keep their grid.
    $sp = $null
    foreach ($m in $LineRx.Matches($head)) {
        if ($m.Groups[2].Value -eq 'SPACING') { $sp = @([double]::Parse($m.Groups[4].Value, $Inv), [double]::Parse($m.Groups[6].Value, $Inv)); break }
    }
    $LineRx.Replace($head, {
        param($m)
        $isRnd = ($m.Groups[2].Value -eq 'RANDOM') -and ($null -ne $sp)
        $out = $m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value
        foreach ($k in 0, 1) {
            $v = [double]::Parse($m.Groups[4 + 2 * $k].Value, $Inv)
            $n = $v * $xe
            if ($isRnd) {
                $s = $sp[$k]
                if ($s -gt 0 -and ($v / $s) -ge $RandMinRatio -and ($v / $s) -lt $RandTarget) { $n = $RandTarget * $s * $xe }
            }
            $out += (Fmt $n)
            if ($k -eq 0) { $out += $m.Groups[5].Value }
        }
        $out
    })
}

function Test-Outdated([string]$rel, $e) {
    # tweaked with values that differ from the current rules for its settings (e.g. cropland from 1.3,
    # RANDOM from 1.4.1 or older)
    $want = Get-Effective $rel ([double]$e.x) (Get-H $e) (Get-HP $e)
    $xs = if (Has $e 'xe') { [double]$e.xe } else { [double]$e.x }
    $hs = if (Has $e 'he') { [double]$e.he } else { Get-H $e }
    if (([Math]::Abs($want[0] - $xs) -gt 1e-9) -or ([Math]::Abs($want[1] - $hs) -gt 1e-9)) { return $true }
    if ($want[0] -lt 1.0 -and (Has $e 'o') -and (Has $e 'n')) {
        $exp = @($LineRx.Matches((Scale-Head (@($e.o) -join "`n") $want[0])) | ForEach-Object { $_.Value })
        $have = @($e.n)
        if ($exp.Count -ne $have.Count) { return $true }
        for ($i = 0; $i -lt $exp.Count; $i++) { if ($exp[$i] -ne $have[$i]) { return $true } }
    }
    return $false
}

# ---------------------------------------------------------------- progress with remaining time
function Get-Workers([long]$perTask) {
    # 1.7: half of the logical cores, fewer if 75 % of the free RAM is not enough for that many tasks at once
    $cores = [Environment]::ProcessorCount
    $half = [Math]::Max(1, [Math]::Floor($cores / 2))
    $free = [long]0
    try { Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop; $free = [long](New-Object Microsoft.VisualBasic.Devices.ComputerInfo).AvailablePhysicalMemory } catch { }
    if ($free -le 0) { try { $free = [long](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory * 1KB } catch { $free = [long]0 } }
    $ram = if ($free -gt 0) { [Math]::Max(1, [Math]::Floor($free * 0.75 / [Math]::Max([long]1, $perTask))) } else { $half }
    $n = [int][Math]::Max(1, [Math]::Min($half, $ram))
    return [pscustomobject]@{ N = $n; Cores = $cores; FreeGB = [Math]::Round($free / 1GB, 1) }
}
function Show-Workers($wk, [string]$what) {
    $t = "  Using $($wk.N) of $($wk.Cores) cores for the $what" + $(if ($wk.FreeGB -gt 0) { " ($($wk.FreeGB) GB RAM free)" } else { '' })
    Write-Host $t; TLog ($t.Trim())
}
function New-Prog([string]$activity, [long]$total) { [pscustomobject]@{ A = $activity; Total = [Math]::Max([long]1, [long]$total); T0 = [DateTime]::Now; Last = [DateTime]::MinValue } }
function Step-Prog($p, [long]$units, [int]$i, [int]$n) {
    $now = [DateTime]::Now
    if (($now - $p.Last).TotalMilliseconds -lt 300) { return }
    $p.Last = $now
    $pct = [Math]::Min(100, [int](100 * $units / $p.Total))
    $el = ($now - $p.T0).TotalSeconds
    if ($units -gt 0 -and $units -lt $p.Total -and $el -ge 10 -and ($units -ge 0.1 * $p.Total -or $el -ge 30)) {
        $rest = [int]($el * ($p.Total - $units) / $units)
        Write-Progress -Activity $p.A -Status "$i / $n" -PercentComplete $pct -SecondsRemaining $rest
    } else { Write-Progress -Activity $p.A -Status "$i / $n" -PercentComplete $pct }
}
function End-Prog($p) { Write-Progress -Activity $p.A -Completed }
function Get-WorkUnits([long]$size, [bool]$heavy) { if ($heavy) { $size * $MeshWeight } else { $size } }

function Format-TimeRange([double]$sec) {
    # rough range for an estimated duration, e.g. 'about 4-10 min'
    $lo = $sec * 0.6; $hi = $sec * 1.6
    if ($hi -lt 90) { return 'about 1 min or less' }
    $loM = [Math]::Max(1, [int][Math]::Round($lo / 60))
    return "about $loM-$([Math]::Max($loM + 1, [int][Math]::Round($hi / 60))) min"
}

function Get-Estimate($st, [double]$hf, [bool]$rebuild) {
    # seconds for restore (if needed) + apply, from the file sizes found by Get-ForestState
    $mesh = $st.BOrigMesh; $plain = $st.BOrigPlain
    if ($rebuild) { $mesh += $st.BTwMesh; $plain += $st.BTwPlain }
    $sec = ((Get-WorkUnits $mesh ($hf -lt 1.0)) + $plain) / $Rate
    if ($rebuild) { $sec += ($st.BTwMesh + $st.BTwPlain) / $RateRestore }
    return $sec
}

function Took($t0) { $s = ([DateTime]::Now - $t0).TotalSeconds; if ($s -lt 90) { '{0:N0} s' -f $s } else { '{0:N0} min' -f ($s / 60) } }

# ---------------------------------------------------------------- forest state
function Get-ForestState($xp, $targets) {
    $log = Read-Log (Get-LogPath $xp)
    $st = [pscustomobject]@{ N = 0; NOrig = 0; NReset = 0; NSkip = 0; NOld = 0; Files = 0; X = 1.0; H = 1.0; HP = 'uniform'
        BOrigMesh = [long]0; BOrigPlain = [long]0; BTwMesh = [long]0; BTwPlain = [long]0 }     # bytes, for the time estimate
    $count = @{}
    $files = @(Get-Files $targets); $st.Files = $files.Count; $i = 0
    $p = New-Prog 'Checking' $files.Count
    foreach ($f in $files) {
        $i++; Step-Prog $p $i $i $files.Count
        $rel = Rel $xp $f.FullName
        $fo = Read-For $f.FullName -Quick
        $e  = $log[$rel]
        $hasMesh = (Get-TreeMeshes $fo.Tail).Count -gt 0
        if ((Get-State $fo $e) -eq 'tweaked') {
            $st.N++
            if ($hasMesh) { $st.BTwMesh += $fo.Len } else { $st.BTwPlain += $fo.Len }
            $k = '{0}|{1}|{2}' -f ([double]$e.x).ToString($Inv), (Get-H $e).ToString($Inv), (Get-HP $e)
            $count[$k] = 1 + $(if ($count.ContainsKey($k)) { $count[$k] } else { 0 })
            if (Test-Outdated $rel $e) { $st.NOld++ }
        } elseif ((Get-MinSpacing $fo.Head) -gt $Threshold) {
            $st.NOrig++
            if ($hasMesh) { $st.BOrigMesh += $fo.Len } else { $st.BOrigPlain += $fo.Len }
            if ($e) { $st.NReset++ }     # logged as tweaked, but the file is original again (update)
        } else { $st.NSkip++ }
    }
    End-Prog $p
    if ($count.Count) {
        $top = ($count.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key -split '\|'
        $st.X = [double]::Parse($top[0], $Inv); $st.H = [double]::Parse($top[1], $Inv); $st.HP = $top[2]
    }
    return $st
}

function Format-Forest([double]$x, [double]$h, [string]$hp) {
    if ($x -eq 1.0 -and $h -eq 1.0) { return 'original' }
    $s = if ($x -lt 1.0) { 'tree spacing {0} (about {1}x trees)' -f (Fmt $x), (1.0 / ($x * $x)).ToString('0.0', $Inv) } else { 'tree spacing 1 (original)' }
    if ($h -lt 1.0) { $s += ", tree height $(Fmt $h) $hp" }
    return $s
}

function Get-StatusLine($st, $hstate) {
    if ($st.N -eq 0) { $s = 'forests original' }
    else {
        $s = 'forests tweaked: ' + (Format-Forest $st.X $st.H $st.HP)
        if ($st.NReset) { $s += " - $($st.NReset) files reset by an update, run Choose settings" }
        elseif ($st.NOrig) { $s += " - $($st.NOrig) files not tweaked" }
        elseif ($st.NOld) { $s += ' - run Choose settings once to apply the latest improvements' }
    }
    if ($hstate) { $s += " | hedges " + $(if ($ChoiceNames.ContainsKey($hstate)) { $ChoiceNames[$hstate] } else { $hstate }) }
    return $s
}

# ---------------------------------------------------------------- apply
function Invoke-ApplyValues($xp, $targets, [double]$fac, [double]$hf, [string]$hp) {
    $logPath = Get-LogPath $xp
    $log = Read-Log $logPath
    $jobs = New-Object Collections.ArrayList; $already = 0; $skip = 0; $weight = @{}; $total = [long]0
    foreach ($f in @(Get-Files $targets)) {
        $rel = Rel $xp $f.FullName
        $fo  = Read-For $f.FullName -Quick
        if ((Get-State $fo $log[$rel]) -eq 'tweaked') { $already++ }
        elseif ((Get-MinSpacing $fo.Head) -le $Threshold) { $skip++ }
        else {
            [void]$jobs.Add($f)
            $w = Get-WorkUnits $f.Length ($hf -lt 1.0 -and (Get-TreeMeshes $fo.Tail).Count -gt 0)
            $weight[$f.FullName] = $w; $total += $w
        }
    }
    TLog "apply: spacing $fac height $hf $hp, $($jobs.Count) files to tweak, $already already tweaked"
    $sw = New-Object IO.StreamWriter($logPath, $true, $Utf8)
    $sw.AutoFlush = $true
    $done = 0; $odd = 0; $i = 0; $meshCount = 0; $units = 0; $completed = $false; $t0 = [DateTime]::Now
    $p = New-Prog 'Tweaking forest files' $total
    # files are prepared in batches: the 3D meshes of a batch are scaled on several cores at once (FdtMesh14.Meshes),
    # logging and swapping stay one file after the other as before
    $maxLen = [long]0; foreach ($f in $jobs) { if ($f.Length -gt $maxLen) { $maxLen = $f.Length } }
    $wk = Get-Workers ([long]($maxLen * 4 + 64MB))
    if ($hf -lt 1.0 -and $jobs.Count) { Show-Workers $wk 'forest files' }
    $batchN = [Math]::Max(1, $wk.N * 3)
    try {
        for ($b0 = 0; $b0 -lt $jobs.Count; $b0 += $batchN) {
        $batch = @(); $heavy = @()
        foreach ($f in @($jobs[$b0..([Math]::Min($jobs.Count, $b0 + $batchN) - 1)])) {
            $rel = Rel $xp $f.FullName
            $eff = Get-Effective $rel $fac $hf $hp; $xe = $eff[0]; $he = $eff[1]
            $fo  = Read-For $f.FullName
            $newHead = $fo.Head; $newTail = $fo.Tail; $doTrees = $he -lt 1.0
            if ($doTrees) {
                # safety: all TREE lines of the file must be in the tree list at the end
                $all = $TreeRx.Matches($Latin1.GetString($fo.Bytes)).Count
                if ($all -ne $fo.TLines.Count) { $doTrees = $false; $odd++ }
            }
            if ($xe -lt 1.0) { $newHead = Scale-Head $fo.Head $xe }
            $meshes = @()
            if ($doTrees) {
                # min and max height scaled alike -> the height variation shrinks with them
                $newTail = $TreeRx.Replace($fo.Tail, {
                    param($m)
                    $m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value +
                    (Fmt ([double]::Parse($m.Groups[4].Value, $Inv) * $he)) + $m.Groups[5].Value +
                    (Fmt ([double]::Parse($m.Groups[6].Value, $Inv) * $he))
                })
                $meshes = @(Get-TreeMeshes $fo.Tail)
            }
            $it = @{ F = $f; Rel = $rel; XE = $xe; HE = $he; Fo = $fo; Head = $newHead; Tail = $newTail; Meshes = $meshes; Mid = $null; Sha = $null }
            $batch += $it
            if ($meshes.Count) { $heavy += $it }
        }
        if ($heavy.Count) {
            # disk: the backups of the batch are written before its files, so check for all of them first
            $needB = [long]0; foreach ($it in $heavy) { $needB += [long]($it.Fo.Len / 2) }
            if ((Get-Free (Get-TweakDir $xp)) -lt $needB + $DiskMargin) {
                throw 'Not enough free disk space - stopped. Everything done so far is logged and safe. Free some space and run Choose settings again, or use Restore original.'
            }
            $r = [FdtMesh14]::Meshes([byte[][]]@($heavy | ForEach-Object { ,$_.Fo.Bytes }), [int[]]@($heavy | ForEach-Object { [int]$_.Fo.HeadLen }),
                                  [int[]]@($heavy | ForEach-Object { [int]$_.Fo.TailStart }), [string[][]]@($heavy | ForEach-Object { ,[string[]]$_.Meshes }),
                                  [double[]]@($heavy | ForEach-Object { [double]$_.HE }), [string[]]@($heavy | ForEach-Object { Get-BackupPath $xp $_.Rel }), $wk.N)
            for ($k = 0; $k -lt $heavy.Count; $k++) { $heavy[$k].Mid = $r[0][$k]; $heavy[$k].Sha = $r[1][$k] }
        }
        foreach ($it in $batch) {
            $f = $it.F; $rel = $it.Rel; $xe = $it.XE; $he = $it.HE; $fo = $it.Fo; $newHead = $it.Head; $newTail = $it.Tail; $meshes = $it.Meshes; $newMid = $it.Mid
            $i++; $units += $weight[$f.FullName]; Step-Prog $p $units $i $jobs.Count
            if ($newHead -eq $fo.Head -and $newTail -eq $fo.Tail -and $null -eq $newMid) { $skip++; continue }
            $out = Join-For $fo $newHead $newTail $newMid
            $need = $out.Length + $DiskMargin
            if ((Get-Free $f.DirectoryName) -lt $need) {
                throw 'Not enough free disk space - stopped. Everything done so far is logged and safe. Free some space and run Choose settings again, or use Restore original.'
            }
            $entry = [ordered]@{ f = $rel; x = $fac; h = $hf }
            if ($hf -lt 1.0) { $entry.hp = $hp }
            if ($xe -ne $fac) { $entry.xe = $xe; $entry.cb = $true }
            if ($he -ne $hf) { $entry.he = $he }
            $entry.o = [string[]]$fo.Lines
            $entry.n = [string[]]@($LineRx.Matches($newHead) | ForEach-Object { $_.Value })
            if ($newTail -ne $fo.Tail) {
                $entry.ot = [string[]]$fo.TLines
                $entry.nt = [string[]]@($TreeRx.Matches($newTail) | ForEach-Object { $_.Value })
            }
            if ($null -ne $newMid) {
                # 3D meshes change -> a compressed copy of the original file (with checksum) for an exact restore
                # was written in the batch step above
                $entry.mb = $true; $entry.ms = $it.Sha; $meshCount += $meshes.Count
            }
            # log first, then write: an interruption can never lead to double scaling
            $sw.WriteLine((New-Object PSObject -Property $entry | ConvertTo-Json -Compress))
            $tmp = "$($f.FullName).fdt_tmp"
            [IO.File]::WriteAllBytes($tmp, $out)
            Remove-Sides $f.FullName           # kept copies of the quick switch belong to the old state
            [IO.File]::Replace($tmp, $f.FullName, [NullString]::Value)
            $log[$rel] = New-Object PSObject -Property $entry
            $done++
        }
        }
        $completed = $true
    } finally {
        $sw.Close(); End-Prog $p
        Remove-TempFiles $xp $targets | Out-Null
        if (-not $completed) {
            Write-Host ''
            Warn "  Stopped. $done files were tweaked and logged - nothing is broken."
            Warn '  Run Choose settings again to finish, or Restore original.'
            TLog "apply: stopped after $done files"
        }
    }
    Write-Log $logPath $log.Values          # compact: one line per file
    Write-Host ''
    Write-Host "  Tweaked now          : $done   ($(Took $t0))" -ForegroundColor Green
    Write-Host "  Already tweaked      : $already"
    Write-Host "  Grass/shrubs (kept)  : $skip"
    if ($meshCount) {
        $mb = [Math]::Round(((Get-ChildItem -LiteralPath (Get-BackupRoot $xp) -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB)
        Write-Host "  3D tree models scaled: $meshCount   (backup: $mb MB in ForestDensityTweak\mesh_backup)"
    }
    if ($odd) { Warn "  Unusual layout       : $odd (spacing changed, tree heights left as they are)" }
    TLog "apply: $done tweaked, $already already, $skip kept, $meshCount meshes, $odd unusual"
    return $true
}

function Remove-TempFiles($xp, $targets) {
    # leftover temp files of an interrupted run
    $n = 0
    foreach ($t in @($targets) + @(Get-BackupRoot $xp)) {
        if (-not (Test-Path -LiteralPath $t)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $t -Recurse -File | Where-Object { $_.Name.EndsWith('.fdt_tmp') -or $_.Name.EndsWith('.gz.tmp') })) {
            try { Remove-Item -LiteralPath $f.FullName; $n++ } catch { }
        }
    }
    return $n
}

# ---------------------------------------------------------------- restore
function Invoke-Restore($xp, $targets, [switch]$Quiet) {
    # restores all tweaked files in the chosen folders; returns $true if nothing failed
    $logPath = Get-LogPath $xp
    $log = Read-Log $logPath
    if ($log.Count -eq 0) { if (-not $Quiet) { Write-Host '  Forests: nothing to restore (no backup log).' }; return $true }
    $files = @(Get-Files $targets | Where-Object { $log.ContainsKey((Rel $xp $_.FullName)) })
    $total = [long](($files | Measure-Object Length -Sum).Sum)
    $p = New-Prog 'Restoring' $total
    $done = 0; $i = 0; $units = 0; $damaged = @(); $t0 = [DateTime]::Now
    # 1.7: the 3D model backups of a batch are unpacked and checked on several cores at once, the files are then
    # written one after the other as before
    $maxLen = [long]0; foreach ($f in $files) { if ($f.Length -gt $maxLen) { $maxLen = $f.Length } }
    $wk = Get-Workers ([long]($maxLen * 3 + 64MB))
    $batchN = [Math]::Max(1, $wk.N * 3); $shown = $false
    try {
        for ($b0 = 0; $b0 -lt $files.Count; $b0 += $batchN) {
        $batch = @(); $heavy = @()
        foreach ($f in @($files[$b0..([Math]::Min($files.Count, $b0 + $batchN) - 1)])) {
            $rel = Rel $xp $f.FullName; $e = $log[$rel]
            $it = @{ F = $f; Rel = $rel; E = $e; Bp = (Get-BackupPath $xp $rel); Data = $null }
            $batch += $it
            if (Has $e 'mb') { $heavy += $it }
        }
        if ($heavy.Count) {
            if (-not $shown -and $wk.N -gt 1) { Show-Workers $wk 'restore'; $shown = $true }
            $r = [FdtMesh14]::Unzip([string[]]@($heavy | ForEach-Object { $_.Bp }), [string[]]@($heavy | ForEach-Object { if (Has $_.E 'ms') { [string]$_.E.ms } else { '' } }), $wk.N)
            for ($k = 0; $k -lt $heavy.Count; $k++) { $heavy[$k].Data = $r[$k] }
        }
        foreach ($it in $batch) {
            $f = $it.F; $rel = $it.Rel; $e = $it.E; $bp = $it.Bp
            $i++; $units += $f.Length; Step-Prog $p $units $i $files.Count
            Remove-Sides $f.FullName
            $fo = Read-For $f.FullName -Quick
            if ((Get-State $fo $e) -ne 'tweaked') {
                # file was reset by an update -> its backup is outdated
                if (Test-Path -LiteralPath $bp) { Remove-Item -LiteralPath $bp }
                $log.Remove($rel); continue
            }
            if (Has $e 'mb') {
                $data = $it.Data
                if ($null -eq $data) {
                    $damaged += $rel; continue     # keep it tweaked and logged: never scale its 3D models twice
                }
                Write-Bytes $f.FullName $data
                Remove-Item -LiteralPath $bp
                $log.Remove($rel); $done++; continue
            }
            $fo = Read-For $f.FullName
            $newHead = Set-Seq $fo.Head $LineRx $e.o
            $newTail = if (Has $e 'ot') { Set-Seq $fo.Tail $TreeRx $e.ot } else { $fo.Tail }
            Write-Bytes $f.FullName (Join-For $fo $newHead $newTail)
            $log.Remove($rel); $done++
        }
        }
    } finally {
        End-Prog $p
        # keep log entries of files outside the chosen folders (e.g. GFv2 when it was not included)
        # and of files that could not be restored
        Write-Log $logPath $log.Values
        Remove-EmptyDirs (Get-BackupRoot $xp) | Out-Null
    }
    TLog "restore: $done restored, $($damaged.Count) damaged backups"
    if (-not $Quiet) { Write-Host ''; Write-Host "  Forests restored     : $done files   ($(Took $t0))" -ForegroundColor Green }
    if ($damaged.Count) {
        Write-Host ''
        Write-Host "  $($damaged.Count) files could not be restored: their 3D model backup is missing or damaged." -ForegroundColor Red
        Write-Host '  They stay tweaked (safe). To repair them, run the X-Plane installer (Update) or reinstall' -ForegroundColor Red
        Write-Host "  Global Forests v2, then run Check & repair. First file: $($damaged[0])" -ForegroundColor Red
        foreach ($r in $damaged) { TLog "restore: damaged backup $r" }
        return $false
    }
    return $true
}

# ---------------------------------------------------------------- simHeaven hedges
# "enhanced": hedges of simHeaven X-World (e.g. the Knicks in northern Germany) about 4-5 m high instead
# of 2.2-2.8 m and visible up to 8 km instead of 4 km. Only the hedge files of the simHeaven X-World
# Vegetation Library are changed; the original lines are logged in ForestDensityTweak\hedges.log.
$HedgeFac   = 1.8
$HedgeLod   = 8000
$HedgeVPath = 'simheaven/forests/hedge.for'
$LodRx      = [regex]'(?m)^([ \t]*LOD[ \t]+)([0-9]*\.?[0-9]+)'

function Get-HedgeFiles($xp) {
    $out = @()
    $libs = @(Get-ChildItem -LiteralPath (Join-Path $xp 'Custom Scenery') -Directory | Where-Object { $_.Name -match '(?i)^simheaven.*vegetation.*librar' })
    foreach ($lib in $libs) {
        $lt = Join-Path $lib.FullName 'library.txt'
        if (-not (Test-Path -LiteralPath $lt)) { continue }
        foreach ($line in [IO.File]::ReadAllLines($lt, $Latin1)) {
            $t = $line.Trim()
            if ($t -notmatch '^EXPORT' -or $t.IndexOf($HedgeVPath) -lt 0) { continue }
            $target = $t.Substring($t.IndexOf($HedgeVPath) + $HedgeVPath.Length).Trim()
            if (-not $target) { continue }
            $full = Join-Path $lib.FullName ($target.Replace('/', $Sep).Replace('\', $Sep))
            if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
            # only real files inside the library itself (never the linked default forests)
            $item = Get-Item -LiteralPath $full
            $linked = $false; $p = $item.Directory
            while ($p -and $p.FullName.Length -gt $lib.FullName.Length) { if ($p.Attributes -band [IO.FileAttributes]::ReparsePoint) { $linked = $true }; $p = $p.Parent }
            if (-not $linked -and $out -notcontains $item.FullName) { $out += $item.FullName }
        }
    }
    return $out
}

function Get-HedgeLogPath($xp) { Join-Path (Get-TweakDir $xp) 'hedges.log' }
function Get-LodLine([string]$text) { $m = $LodRx.Match($text); if ($m.Success) { $m.Value } else { '' } }

function Get-HedgeState([string]$text, $e) {
    if ($e -and (Same @($TreeRx.Matches($text) | ForEach-Object { $_.Value }) $e.nt) -and (Get-LodLine $text) -eq $e.nl) { return 'enhanced' }
    return 'default'
}

function Get-HedgeOverview($xp) {
    $files = @(Get-HedgeFiles $xp)
    $log = Read-Log (Get-HedgeLogPath $xp)
    $n = 0
    foreach ($f in $files) { if ((Get-HedgeState ([IO.File]::ReadAllText($f, $Latin1)) $log[(Rel $xp $f)]) -eq 'enhanced') { $n++ } }
    $overall = if ($files.Count -eq 0) { $null } elseif ($n -eq $files.Count) { 'enhanced' } elseif ($n -eq 0) { 'default' } else { 'partly enhanced' }
    [pscustomobject]@{ Files = $files; Overall = $overall; Log = $log }
}

function Get-HedgeStatusText($o) {
    if (-not $o.Files.Count) { return 'not installed' }
    switch ($o.Overall) { 'enhanced' { 'green hedges (about 4-5 m, visible up to 8 km)' } 'default' { 'default (2.2-2.8 m, visible up to 4 km)' } default { $o.Overall } }
}

function Apply-Hedges($xp, $o) {
    $sw = New-Object IO.StreamWriter((Get-HedgeLogPath $xp), $true, $Utf8)
    $sw.AutoFlush = $true; $done = 0
    try {
        foreach ($f in $o.Files) {
            $rel = Rel $xp $f; $text = [IO.File]::ReadAllText($f, $Latin1)
            if ((Get-HedgeState $text $o.Log[$rel]) -eq 'enhanced') { continue }
            if ($text -match '(?m)^[ \t]*MESH') { Warn "  Skipped (unexpected 3D content): $rel"; continue }
            $new = $TreeRx.Replace($text, {
                param($m)
                $m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value +
                (Fmt ([double]::Parse($m.Groups[4].Value, $Inv) * $HedgeFac)) + $m.Groups[5].Value +
                (Fmt ([double]::Parse($m.Groups[6].Value, $Inv) * $HedgeFac))
            })
            $lm = $LodRx.Match($new)
            if ($lm.Success -and [double]::Parse($lm.Groups[2].Value, $Inv) -lt $HedgeLod) {
                $new = $new.Substring(0, $lm.Index) + $lm.Groups[1].Value + $HedgeLod + $new.Substring($lm.Index + $lm.Length)
            }
            $entry = [ordered]@{ f = $rel; ol = (Get-LodLine $text); nl = (Get-LodLine $new)
                ot = [string[]]@($TreeRx.Matches($text) | ForEach-Object { $_.Value })
                nt = [string[]]@($TreeRx.Matches($new) | ForEach-Object { $_.Value }) }
            $sw.WriteLine((New-Object PSObject -Property $entry | ConvertTo-Json -Compress))   # log first, then write
            Write-Bytes $f ($Latin1.GetBytes($new)); $done++
            $o.Log[$rel] = New-Object PSObject -Property $entry
        }
    } finally { $sw.Close() }
    Write-Log (Get-HedgeLogPath $xp) $o.Log.Values
    TLog "hedges: enhanced $done files"
    Write-Host "  simHeaven hedges enhanced: $done files" -ForegroundColor Green
}

function Restore-Hedges($xp, $o) {
    $done = 0
    foreach ($f in $o.Files) {
        $rel = Rel $xp $f; $e = $o.Log[$rel]; $text = [IO.File]::ReadAllText($f, $Latin1)
        if ($e -and (Get-HedgeState $text $e) -eq 'enhanced') {
            $new = Set-Seq $text $TreeRx $e.ot
            if ($e.ol) { $new = Set-Seq $new $LodRx @($e.ol) }
            Write-Bytes $f ($Latin1.GetBytes($new)); $done++
        }
        $o.Log.Remove($rel)
    }
    Write-Log (Get-HedgeLogPath $xp) $o.Log.Values
    TLog "hedges: back to default $done files"
    Write-Host "  simHeaven hedges back to default: $done files" -ForegroundColor Green
}

# ---------------------------------------------------------------- Knicks (northern Germany / Denmark)
# Own small library that replaces the simHeaven hedges (OSM barrier=hedge) and tree rows
# (OSM natural=tree_row) and scrub only in the Knick areas with Knicks: bushes plus single trees. Uses the
# X-Plane default tree billboards (copied, they may not be shipped) and the same XP12 shader
# settings as the default forests. simHeaven files are not changed for it.
$KnickDir  = 'XP12_ForestTweak_Knicks'
$KnickMark = '# generated by XP12 Forest Tweak'
# Knick / Wallhecken areas, whole 1x1 degree tiles "west south east north" (south-west corners):
# Schleswig-Holstein (everywhere), Niedersachsen (Ostfriesland, Oldenburg, Elbe-Weser, Emsland,
# Osnabrueck-Nord, Heidekreis - NLWKN), West-Mecklenburg (LUNG), Hamburg, Denmark (diger, hegn).
$KnickRects = @('7 52 9 52', '7 53 11 53', '8 54 12 54', '8 55 12 55', '14 55 14 55', '8 56 11 57')
$KnickArea  = 'Schleswig-Holstein, Hamburg, north-west Lower Saxony, west Mecklenburg, Denmark'
$KnickSeasons = @(@('spr', 'trees_bb1_ALB_sp', 'trees_bb1_ALB', 'trees_bb1_SM'), @('sum', 'trees_bb1_ALB', 'trees_bb1_ALB_fa', 'trees_bb1_SM'),
                  @('fal', 'trees_bb1_ALB_fa', 'trees_bb1_ALB_wi', 'trees_bb1_SM'), @('win', 'trees_bb1_ALB_wi', 'trees_bb1_ALB_sp', 'trees_bb1_SM_wi'))
$KnickTextures = @('trees_bb1_ALB', 'trees_bb1_ALB_sp', 'trees_bb1_ALB_fa', 'trees_bb1_ALB_wi', 'trees_bb1_NML', 'trees_bb1_SM', 'trees_bb1_SM_wi')
#   s t w h off freq min max kind name   (kind b = bush, t = tree)
# Knick (heights at tree height 1.0, the tree height factor is applied on top):
#   bushes in three sizes (1.5-3, 3-5, 5-8 m), Ueberhaelter in three ages (6-9, 9-12, 12-14 m).
#   HEIGHT_PARAMS: heights change in sections of about 100 m (like a Knick cut a few years ago next to an
#   old one) instead of from tree to tree. CHOICE_PARAMS + GROUP: sections of pure bushes and sections with
#   Ueberhaelter, about 40 / 60 %.
$KnickHedge = @(@('P', 'HEIGHT_PARAMS 100 0.7 25 0.3 0 0 0 0'), @('P', 'CHOICE_PARAMS 150 0.8 30 0.2 0 0 0 0'),
                @('G', 40),
                @(224,2848,118,124,59,18,1.5,3,'b','decid_03'), @(224,2848,118,124,59,14,3,5,'b','decid_03'),
                @(1900,2848,128,124,64,16,3,5,'b','sorbus_07'), @(1900,2848,128,124,64,10,5,8,'b','sorbus_07'),
                @(1792,2848,108,124,54,16,1.5,3,'b','lilac_06'), @(1792,2848,108,124,54,10,3,5,'b','lilac_06'),
                @(332,2080,110,124,55,16,5,8,'b','locust_01'),
                @('G', 60),
                @(224,2848,118,124,59,14,1.5,3,'b','decid_03'), @(224,2848,118,124,59,12,3,5,'b','decid_03'),
                @(1900,2848,128,124,64,13,3,5,'b','sorbus_07'), @(1900,2848,128,124,64,9,5,8,'b','sorbus_07'),
                @(1792,2848,108,124,54,13,1.5,3,'b','lilac_06'), @(1792,2848,108,124,54,8,3,5,'b','lilac_06'),
                @(332,2080,110,124,55,14,5,8,'b','locust_01'),
                @(776,2976,184,252,92,4,6,9,'t','maple_07'), @(1452,3584,190,252,95,4,9,12,'t','ash_07'),
                @(1050,3584,104,252,52,3,9,12,'t','oak1_08'), @(880,3584,170,252,85,4,12,14,'t','oak1_07'),
                @(1050,3584,104,252,52,2,12,14,'t','oak1_08'))
$KnickRow = @(@(880,3584,170,252,85,8,12,20,'t','oak1_07'), @(1050,3584,104,252,52,8,12,18,'t','oak1_08'),
              @(1154,3584,128,252,64,7,12,19,'t','oak1_09'), @(1452,3584,190,252,95,7,11,18,'t','ash_07'),
              @(776,2976,184,252,92,6,10,16,'t','maple_07'), @(250,2592,208,252,104,6,11,17,'t','elm_05'),
              @(294,3584,118,252,59,5,10,15,'t','birch_07'), @(1296,2976,110,252,55,4,11,17,'t','aspen_05'),
              @(0,2976,208,252,104,4,12,18,'t','redoak_04'), @(224,2848,118,124,59,15,4,6,'b','decid_03'),
              @(1900,2848,128,124,64,15,4,6,'b','sorbus_07'), @(1792,2848,108,124,54,15,4,5.5,'b','lilac_06'))
# scrub areas (OSM natural=scrub, often narrow Knick strips): dense bushes 2-6 m, a few small trees
$KnickScrub = @(@(224,2848,118,124,59,25,2.5,5,'b','decid_03'), @(1900,2848,128,124,64,24,2,4.5,'b','sorbus_07'),
                @(1792,2848,108,124,54,24,2,4,'b','lilac_06'), @(332,2080,110,124,55,24,3,6,'b','locust_01'),
                @(294,3584,118,252,59,2,6,10,'s','birch_07'), @(1296,2976,110,252,55,1,6,10,'s','aspen_05'))
# hedge outside the Knick areas (simHeaven hedges, X-WORLD Pro hedge walls, official hedge maps): dense bushes
$KnickPlain = @(@(224,2848,118,124,59,20,3,5,'b','decid_03'), @(1900,2848,128,124,64,20,3,5,'b','sorbus_07'),
                @(1792,2848,108,124,54,20,2.5,4.5,'b','lilac_06'), @(332,2080,110,124,55,15,4,5.5,'b','locust_01'),
                @(224,2848,118,124,59,15,2,3,'b','decid_03'), @(1792,2848,108,124,54,10,2,3,'b','lilac_06'))
$KnickKinds = @(@('knick', 'Knick: bushes in three sizes plus Ueberhaelter in sections', '0.8', '0.8', '8000', $KnickHedge, 'simheaven/forests/hedge.for'),
                @('treerow', 'Knick tree row: mixed broadleaf trees plus bushes in between', '2.5', '1.2', '10000', $KnickRow, 'simheaven/forests/random_tree.for'),
                @('scrub', 'Knick scrub: dense bushes 2-6 m with a few small trees', '3', '1.5', '8000', $KnickScrub, 'simheaven/forests/shrubs.for'),
                @('knickmap', 'Knick of the hedgerow map: bushes in three sizes plus Ueberhaelter (1.6 m strips)', '1.0', '0.8', '8000', $KnickHedge, $null),
                @('hedge', 'Hedge: dense bushes 2-5.5 m (hedges outside the Knick areas)', '1.0', '0.8', '8000', $KnickPlain, $null))

# ---------------------------------------------------------------- hedge overlay
# The tool turns hedges and tree rows into X-Plane forests in its own scenery pack ($ShDir), built on this
# computer. Sources, in this order:
#   1. official hedge maps that come with the tool (hedgerow_map_*.dat, see DATA_LICENSES.txt)
#   2. the simHeaven hedges and tree rows of this computer (free X-World or X-WORLD Pro), only where the
#      official maps have nothing nearby. They are hidden in the built tiles by the tool's library.
# simHeaven X-WORLD Pro draws hedges as walls (facades), which can not become forests through a library, so
# with Pro the hedges of the chosen countries are rebuilt here. Nothing of simHeaven is shipped.
$ShUrl    = 'https://opendata.schleswig-holstein.de/dataset/sh4-biotopkartierung-der-alleen-knicks-feldhecken-und-baumreihen'
$ShDir    = 'XP12_ForestTweak_HedgerowMap'
$ShVKnick = 'xp12_foresttweak/knick_map.for'
$ShVRow   = 'xp12_foresttweak/treerow_map.for'
$HmVHedge = 'xp12_foresttweak/hedge_map.for'
$HmFiles = @(
    @('sh', 'hedgerow_map_sh.dat', 'Schleswig-Holstein', 'LLUR SH, Biotopkartierung SH4 (Alleen, Knicks, Feldhecken, Baumreihen, 2023), CC BY 4.0', $ShUrl),
    @('ni', 'hedgerow_map_ni.dat', 'Niedersachsen, Bremen, Hamburg', '(c) ML/SLA Niedersachsen/CC BY 4.0 - Landschaftselemente in Niedersachsen, Bremen und Hamburg',
      'https://www.geoportal.de/info/c0f447eb-151b-42a7-bdd0-e99b1062f67c'),
    @('nrw', 'hedgerow_map_nrw.dat', 'Nordrhein-Westfalen', 'Land NRW - Landschaftselemente in NRW (2026-11-07), dl-de/by-2-0 (www.govdata.de/dl-de/by-2-0)',
      'https://www.geoportal.de/info/20b65205-78b3-4b36-8482-5e40a24010ff'),
    @('by', 'hedgerow_map_by.dat', 'Bayern', 'Bayerisches Staatsministerium fuer Ernaehrung, Landwirtschaft, Forsten und Tourismus - InVeKoS Landschaftselemente, CC BY 4.0',
      'https://www.geoportal.de/info/2bf51905-de03-4a56-93c4-1bea034b3a4d'),
    @('bb', 'hedgerow_map_bb.dat', 'Brandenburg', '(c)MLEUV, dl-de/by-2-0, Daten veraendert - Ministerium fuer Land- und Ernaehrungswirtschaft, Umwelt und Verbraucherschutz Brandenburg, InVeKoS Landschaftselemente BB (2026-11-07) (www.govdata.de/dl-de/by-2-0)',
      'https://www.geoportal.de/info/72ed0323-7f32-400f-8bc1-7f0bb6cb83ba'),
    @('he', 'hedgerow_map_he.dat', 'Hessen', 'WIBank Hessen - Invekos Geodaten, Landschaftselemente 2025, CC BY 4.0',
      'https://www.geoportal.de/info/e1405d54-b792-f518-0a75-d03deee1dce2'),
    @('th', 'hedgerow_map_th.dat', 'Thueringen', '(c) GDI-Th - INSPIRE TH InVeKoS LPIS Landschaftselemente (TLLLR), CC BY 4.0',
      'https://data.europa.eu/data/datasets/698a37a6-d765-4f12-bf8b-6a433aee888f'),
    @('st', 'hedgerow_map_st.dat', 'Sachsen-Anhalt', 'Ministerium fuer Wirtschaft, Tourismus, Landwirtschaft und Forsten des Landes Sachsen-Anhalt - INSPIRE ST Bodenbedeckung InVeKoS, dl-de/by-2-0 (www.govdata.de/dl-de/by-2-0)',
      'https://www.geoportal.de/info/8EE3BF04-F131-4C48-8940-338B9C81D8C1'),
    @('sl', 'hedgerow_map_sl.dat', 'Saarland', '(c) GDI-SL 2026 - INSPIRE SL Bodenbedeckung Landschaftselemente, CC BY 4.0',
      'https://www.geoportal.de/info/fab55608-b1af-4672-bbd6-4ddd44853ed2'),
    @('dk', 'hedgerow_map_dk.dat', 'Denmark', 'Slots- og Kulturstyrelsen - Beskyttede sten- og jorddiger, CC0 1.0',
      'https://arealdata.miljoeportal.dk/datasets/urn:dmp:ds:beskyttede-sten-og-jorddiger'),
    @('nl', 'hedgerow_map_nl.dat', 'Netherlands', 'CC-BY Kadaster 2026 - Basisregistratie Topografie (BRT) TOP10NL, CC BY 4.0; Kadaster, Basisregistratie Grootschalige Topografie (BGT), CC BY 4.0',
      'https://www.pdok.nl/introductie/-/article/basisregistratie-topografie-brt-topnl'),
    @('at', 'hedgerow_map_at.dat', 'Austria', 'Datenquelle: Agrarmarkt Austria (AMA) - INVEKOS Referenzflaechen 2026-1, Landschaftselemente, CC BY 4.0',
      'https://geoportal.inspire.gv.at/metadatensuche/inspire/api/records/0edf9c82-b6cc-46ec-adf8-af6430801e33'),
    @('fr', 'hedgerow_map_fr.dat', 'France', 'IGN - BD TOPO, theme haie (BD HAIE), Licence Ouverte 2.0 (etalab-2.0)',
      'https://www.data.gouv.fr/datasets/675871b56e60265b46ab3564'),
    @('gb', 'hedgerow_map_gb.dat', 'England and Wales (single trees)', 'Forestry Commission - National Trees Outside Woodland Map (England, (c) Forestry Commission copyright and/or database right 2025); Welsh Government - Trees Outside of Woodlands (Wales); Ordnance Survey - OS Open Built Up Areas (contains OS data (c) Crown copyright and database right 2026). Contains public sector information licensed under the Open Government Licence v3.0',
      'https://environment.data.gov.uk/dataset/9c41b3c6-2453-44f6-9900-e7821f1a1072'),
    @('cz', 'hedgerow_map_cz.dat', 'Czech Republic', 'Ministerstvo zemedelstvi CR (Ministry of Agriculture), SZIF - LPIS Krajinny prvek Ceske republiky (revision 2025-08-01), CC BY 4.0',
      'https://geoportal.gov.cz/php/micka/record/basic/660eae12-b7d4-4b6f-9fb2-191a47c0a8017c'))
# official map file -> country key (the window can leave out the maps of a country: token 'x<key>' in the countries)
$HmFileCountry = @{ sh = 'de'; ni = 'de'; nrw = 'de'; by = 'de'; bb = 'de'; he = 'de'; th = 'de'; st = 'de'; sl = 'de'; dk = 'dk'; nl = 'bnl'; at = 'at'; fr = 'fr'; gb = 'gb'; cz = 'cz' }
$ProHedgeFac = @('simheaven/ground/hedge_low.fac', 'simheaven/ground/hedge_high.fac')
$ProHedgeFor = @('simheaven/ground/hedge_low.for', 'simheaven/ground/hedge_high.for')
$RowVPath    = 'simheaven/forests/random_tree.for'
$BlankFac    = "A`r`n800`r`nFACADE`r`n"
# Countries for X-WORLD Pro (not named $Countries: PowerShell names ignore case and the parameter $countries would hide it): whole 1x1 degree tiles south -> (west from, west to); border tiles belong to both
$CountryTable = @(@('de', 'Germany', @{ 47 = @(7, 13); 48 = @(7, 13); 49 = @(6, 13); 50 = @(5, 14); 51 = @(5, 14); 52 = @(6, 14); 53 = @(6, 14); 54 = @(8, 14); 55 = @(8, 8) }),
               @('dk', 'Denmark', @{ 54 = @(8, 12); 55 = @(8, 15); 56 = @(8, 12); 57 = @(8, 11) }),
               @('bnl', 'Benelux', @{ 49 = @(5, 6); 50 = @(2, 6); 51 = @(2, 6); 52 = @(3, 7); 53 = @(4, 7) }),
               @('at', 'Austria', @{ 46 = @(9, 16); 47 = @(9, 17); 48 = @(12, 17) }),
               @('ch', 'Switzerland', @{ 45 = @(8, 9); 46 = @(5, 10); 47 = @(5, 10) }),
               @('gb', 'England and Wales', @{ 49 = @(-7, -6); 50 = @(-6, 0); 51 = @(-6, 1); 52 = @(-6, 1); 53 = @(-5, 0); 54 = @(-4, -1); 55 = @(-4, -2) }),
               @('fr', 'France', @{ 41 = @(8, 9); 42 = @(-2, 9); 43 = @(-2, 9); 44 = @(-2, 7); 45 = @(-2, 7); 46 = @(-3, 6); 47 = @(-5, 7); 48 = @(-6, 8); 49 = @(-2, 8); 50 = @(1, 4); 51 = @(2, 2) }),
               @('cz', 'Czech Republic', @{ 48 = @(13, 17); 49 = @(12, 18); 50 = @(12, 18); 51 = @(14, 15) }))
$ChoiceNames = @{ 'default' = 'original'; 'enhanced' = 'green hedges'; 'Knicks' = 'green hedges + hedgebanks (Knicks)' }

function TK([int]$s, [int]$w) { "$s,$w" }
function Get-RectsTiles($rects) {
    $out = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($r in $rects) { $v = @($r.Split(' ') | ForEach-Object { [int]$_ }); for ($s = $v[1]; $s -le $v[3]; $s++) { for ($w = $v[0]; $w -le $v[2]; $w++) { [void]$out.Add((TK $s $w)) } } }
    return ,$out
}
$KnickTiles = Get-RectsTiles $KnickRects
function Split-TK([string]$k) { $p = $k.Split(','); @([int]$p[0], [int]$p[1]) }
function Sort-Tiles($tiles) { @($tiles | Sort-Object @{ Expression = { (Split-TK $_)[0] } }, @{ Expression = { (Split-TK $_)[1] } }) }
function Get-TilesRects($tiles) {
    # tiles -> REGION_RECT lines "west south east north", one run per row of tiles
    $out = @()
    $rows = @{}
    foreach ($t in $tiles) { $sw = Split-TK $t; if (-not $rows.ContainsKey($sw[0])) { $rows[$sw[0]] = @() }; $rows[$sw[0]] += $sw[1] }
    foreach ($s in @($rows.Keys | Sort-Object)) {
        $ws = @($rows[$s] | Sort-Object)
        $a = $ws[0]; $b = $ws[0]
        for ($i = 1; $i -le $ws.Count; $i++) {
            if ($i -lt $ws.Count -and $ws[$i] -eq $b + 1) { $b = $ws[$i]; continue }
            $out += "$a $s $b $s"
            if ($i -lt $ws.Count) { $a = $ws[$i]; $b = $ws[$i] }
        }
    }
    return $out
}
function Get-TileRelDir([int]$s, [int]$w) { (Get-ShTileRel $s $w) }

function Get-HmFile([string]$name) {
    $up = Split-Path -Parent $PSScriptRoot
    foreach ($d in @($PSScriptRoot, $up, (Join-Path $up 'data'), (Join-Path $PSScriptRoot 'data'))) { $p = Join-Path $d $name; if (Test-Path -LiteralPath $p) { return $p } }
    return $null
}
$script:HmLoaded = $false; $script:HmFound = @(); $script:HmSkipKey = ''
function Get-HmSkip($countries) { @(@($countries) | Where-Object { $_ -match '^x[a-z]+$' } | ForEach-Object { $_.Substring(1) }) }
function Set-HmSkip($countries) {
    # countries whose official maps are left out ('xde', 'xdk'); the maps are read again only when this changes
    $k = (@(Get-HmSkip $countries) | Sort-Object) -join ' '
    if ($k -ne $script:HmSkipKey) { $script:HmSkipKey = $k; $script:HmLoaded = $false }
}
function Read-HmData {
    if ($script:HmLoaded) { return }
    [FdtHedgeMap]::Clear()
    $script:HmFound = @()
    $skip = @($script:HmSkipKey -split ' ' | Where-Object { $_ })
    foreach ($f in $HmFiles) {
        if ($skip -contains $HmFileCountry[$f[0]]) { continue }
        $p = Get-HmFile $f[1]; if ($p) { [FdtHedgeMap]::ReadMap($p); $script:HmFound += $f[0] }
    }
    $script:HmLoaded = $true
}
function Test-HmMaps { [bool]@($HmFiles | Where-Object { Get-HmFile $_[1] }).Count }
function Get-HmDataTiles {
    Read-HmData
    $a = [FdtHedgeMap]::DataTiles(); $out = New-Object 'System.Collections.Generic.HashSet[string]'
    for ($i = 0; $i -lt $a.Length; $i += 2) { [void]$out.Add((TK $a[$i] $a[$i + 1])) }
    return ,$out
}

# ---- simHeaven on this computer
function Get-IniPacks($xp, $lines) {
    # scenery_packs.ini lines -> objects On / Full / Name; packs may be listed as 'Custom Scenery/...' or
    # with an absolute path (e.g. on another drive)
    $out = @()
    foreach ($l in $lines) {
        if ($l -notmatch '(?i)^SCENERY_PACK(_DISABLED)?\s+(.+?)\s*$') { continue }
        $on = -not $Matches[1]; $p = $Matches[2].TrimEnd('/', '\')
        $full = if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $xp $p }
        $out += [pscustomobject]@{ On = $on; Full = $full; Name = @($p -split '[/\\]')[-1] }
    }
    return ,$out
}
function Get-HmSources($xp) {
    # simHeaven packs with hedges: enabled ones in scenery_packs.ini order, then X-WORLD Pro packs that are
    # disabled in scenery_packs.ini or not listed (Custom Scenery). The tool builds the Pro hedges itself and only
    # reads these files, so they work as a source also when they are switched off in X-Plane (e.g. to save FPS).
    # On = enabled in scenery_packs.ini.
    $ini = Read-Ini $xp
    $out = @()
    $packs = if ($ini) { Get-IniPacks $xp $ini.Lines } else { @() }
    $byName = @{}; foreach ($k in $packs) { $byName[$k.Name.ToLower()] = $k.Full }
    $seen = @{}
    $later = @()
    foreach ($k in $packs) {
        if ($k.Name -match '(?i)^simHeaven_X-WORLD-Pro_(.+?)-06-extras1$') {
            $r = $Matches[1]; $n2 = $k.Name.Substring(0, $k.Name.Length - 10) + '07-extras2'
            $d2 = if ($byName.ContainsKey($n2.ToLower())) { $byName[$n2.ToLower()] } else { Join-Path (Split-Path -Parent $k.Full) $n2 }
            if (-not (Test-Path -LiteralPath $k.Full)) { continue }
            $seen[$k.Name.ToLower()] = $true
            $o = [pscustomobject]@{ Kind = 'pro'; D = $k.Full; D2 = $d2; Region = $r; On = $k.On; On2 = $(if ($byName.ContainsKey($n2.ToLower())) { [bool]@($packs | Where-Object { $_.Name -ieq $n2 -and $_.On }).Count } else { $false }) }
            if ($k.On) { $out += $o } else { $later += $o }
        } elseif ($k.On -and $k.Name -match '(?i)^simHeaven_X-World_(.+?)-4-extras$') {
            $out += [pscustomobject]@{ Kind = 'free'; D = $k.Full; D2 = $k.Full; Region = $Matches[1]; On = $true; On2 = $true }
        }
    }
    $cs = Join-Path $xp 'Custom Scenery'
    if (Test-Path -LiteralPath $cs) {
        foreach ($d in @(Get-ChildItem -LiteralPath $cs -Directory -Filter 'simHeaven_X-WORLD-Pro_*-06-extras1' -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($seen.ContainsKey($d.Name.ToLower())) { continue }
            if (-not ($d.Name -match '(?i)^simHeaven_X-WORLD-Pro_(.+?)-06-extras1$')) { continue }
            $r = $Matches[1]; $n2 = $d.Name.Substring(0, $d.Name.Length - 10) + '07-extras2'
            $later += [pscustomobject]@{ Kind = 'pro'; D = $d.FullName; D2 = (Join-Path $cs $n2); Region = $r; On = $false; On2 = $false }
        }
    }
    $out += $later
    return ,$out
}
function Get-HmCountTiles($d) {
    $base = Join-Path $d 'Earth nav data'
    if (-not (Test-Path -LiteralPath $base)) { return 0 }
    return @(Get-ChildItem -LiteralPath $base -Recurse -File -Filter '*.dsf').Count
}
function Get-HmSourceReport($xp) {
    # one line per simHeaven pack the hedges are read from (for Status and tool.log)
    $out = @()
    foreach ($src in (Get-HmSources $xp)) {
        $name = if ($src.Kind -eq 'pro') { 'X-WORLD Pro' } else { 'X-World free' }
        $l = "$name $($src.Region): $($src.D) ($(Get-HmCountTiles $src.D) tiles)"
        if (-not $src.On) { $l += ', off in scenery_packs.ini (hedges are still read from it)' }
        if ($src.Kind -eq 'pro' -and -not (Test-Path -LiteralPath $src.D2)) { $l += ', tree rows pack not found' }
        $out += $l
    }
    return ,$out
}
function Get-HmDetect($xp) {
    $src = Get-HmSources $xp
    $pro = @($src | Where-Object { $_.Kind -eq 'pro' } | ForEach-Object { $_.Region } | Sort-Object -Unique)
    $free = @($src | Where-Object { $_.Kind -eq 'free' } | ForEach-Object { $_.Region } | Sort-Object -Unique)
    $proOn = @($src | Where-Object { $_.Kind -eq 'pro' -and $_.On } | ForEach-Object { $_.Region } | Sort-Object -Unique)
    $proOff = @($src | Where-Object { $_.Kind -eq 'pro' -and -not $_.On } | ForEach-Object { $_.Region } | Sort-Object -Unique)
    $both = @($proOn | Where-Object { $p = $_; @($free | Where-Object { $_.ToLower() -eq $p.ToLower() }).Count })
    [pscustomobject]@{ Pro = $pro; Free = $free; Both = $both; ProOff = $proOff }
}
function Get-HmProTiles($xp) {
    $out = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($src in (Get-HmSources $xp)) {
        if ($src.Kind -ne 'pro') { continue }
        $base = Join-Path $src.D 'Earth nav data'
        if (-not (Test-Path -LiteralPath $base)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $base -Recurse -File -Filter '*.dsf')) {
            if ($f.Name -match '^([+-]\d\d)([+-]\d\d\d)\.dsf$') { [void]$out.Add((TK ([int]$Matches[1]) ([int]$Matches[2]))) }
        }
    }
    return ,$out
}
function Get-HmTileSource($srcs, [int]$s, [int]$w) {
    $rel = Get-ShTileRel $s $w
    foreach ($src in $srcs) {
        $p = Join-Path $src.D "Earth nav data/$rel"
        if (Test-Path -LiteralPath $p) {
            $p2 = Join-Path $src.D2 "Earth nav data/$rel"
            return [pscustomobject]@{ Kind = $src.Kind; P1 = $p; P2 = $(if (Test-Path -LiteralPath $p2) { $p2 } else { $null }) }
        }
    }
    return [pscustomobject]@{ Kind = $null; P1 = $null; P2 = $null }
}
function Get-CountryTiles([string]$key) {
    $out = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($c in $CountryTable) { if ($c[0] -eq $key) { foreach ($s in $c[2].Keys) { for ($w = $c[2][$s][0]; $w -le $c[2][$s][1]; $w++) { [void]$out.Add((TK $s $w)) } } } }
    return ,$out
}
function Get-SrcSig($t) {
    $sig = @()
    foreach ($p in @($t.P1, $t.P2)) {
        if ($p) {
            $fi = Get-Item -LiteralPath $p
            $mt = [long][Math]::Floor(($fi.LastWriteTimeUtc - [DateTime]::new(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)).TotalSeconds)
            $sig += "$($fi.Directory.Parent.Parent.Name):$($fi.Length):$mt"
        }
    }
    return ($sig -join ';')
}

function Get-HmInfo($xp) {
    # settings of the built overlay or $null
    $m = Join-Path (Get-ShPack $xp) 'hedgerow_map.txt'
    if (-not (Test-Path -LiteralPath $m)) { return $null }
    $text = [IO.File]::ReadAllText($m, $Latin1)
    if (-not $text.StartsWith($KnickMark)) { return $null }
    $o = [pscustomobject]@{ Choice = 'Knicks'; Countries = @(); Tiles = @{}; Version = ''; Incomplete = $false; Maps = @{}; HasMaps = $false }
    foreach ($l in ($text -split "`r?`n")) {
        $tok = @($l.Split(' ', [StringSplitOptions]::RemoveEmptyEntries))
        if ($l.StartsWith($KnickMark) -and $tok.Count -gt 6) { $o.Version = $tok[6] }
        elseif ($tok.Count -gt 1 -and $tok[0] -eq 'choice') { $o.Choice = $tok[1] }
        elseif ($tok.Count -ge 1 -and $tok[0] -eq 'countries') { $o.Countries = @($tok | Select-Object -Skip 1) }
        elseif ($tok.Count -ge 1 -and $tok[0] -eq 'incomplete') { $o.Incomplete = $true }
        elseif ($tok.Count -ge 1 -and $tok[0] -eq 'maps') { $o.HasMaps = $true; foreach ($m2 in @($tok | Select-Object -Skip 1)) { $kv = $m2.Split(':'); if ($kv.Count -eq 2) { $o.Maps[$kv[0]] = $kv[1] } } }
        elseif ($tok.Count -ge 3 -and $tok[0] -eq 'tile') { $o.Tiles[(TK ([int]$tok[1]) ([int]$tok[2]))] = $(if ($tok.Count -gt 3) { $tok[3] } else { '' }) }
    }
    return $o
}

function Get-HmWant($xp, [string]$choice, $countries) {
    # tiles of the hedge overlay: X-WORLD Pro tiles of the chosen countries (and of the Knick areas), plus all
    # tiles with official map data. Countries left out with 'x<key>' lose their maps and their Pro tiles.
    Set-HmSkip $countries
    $pro = Get-HmProTiles $xp
    $want = New-Object 'System.Collections.Generic.HashSet[string]'
    if ($choice -eq 'Knicks') { $want.UnionWith($KnickTiles) }
    foreach ($c in $countries) { if ($c -eq 'all') { $want.UnionWith($pro) } elseif ($c -notmatch '^x') { $want.UnionWith((Get-CountryTiles $c)) } }
    $want.IntersectWith($pro)
    $skip = @(Get-HmSkip $countries)
    if ($skip.Count -and -not (@($countries) -contains 'all')) {
        $ex = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($k in $skip) { $ex.UnionWith((Get-CountryTiles $k)) }
        foreach ($c in $countries) { if ($c -notmatch '^x') { $ex.ExceptWith((Get-CountryTiles $c)) } }
        $want.ExceptWith($ex)
    }
    $want.UnionWith((Get-HmDataTiles))
    return ,$want
}

function Write-HmInfo($d, [string]$choice, $countries, $tiles, $sigs, [bool]$done) {
    # hedgerow_map.txt: settings and built tiles. While building it is marked incomplete and lists only the
    # tiles finished so far, so an interrupted build goes on where it stopped.
    $info = @("$KnickMark $Version - do not edit", "choice $choice", ('countries ' + ($countries -join ' ')), ('maps ' + (Get-HmMapSig)))
    if (-not $done) { $info += 'incomplete' }
    foreach ($t in $tiles) { if ($done -or $sigs.ContainsKey($t)) { $sw = Split-TK $t; $info += "tile $($sw[0]) $($sw[1]) $($sigs[$t])" } }
    Write-Bytes (Join-Path $d 'hedgerow_map.txt') ([Text.Encoding]::ASCII.GetBytes(($info -join "`r`n") + "`r`n"))
}

function Build-HedgeOverlay($xp, [string]$choice, $countries, $only, $lib) {
    # builds the hedge overlay; $only: tiles to rebuild ($null = all; tiles not built yet are always built).
    # $lib = @(height, profile): the tweak library is written before the tiles, so X-Plane always finds the
    # hedge types, even if the build is interrupted. Returns the set of built tiles.
    $t0 = [DateTime]::Now
    $d = Get-ShPack $xp
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    Write-Host '  Reading the hedge maps ...'
    Set-HmSkip $countries
    Read-HmData
    $srcs = Get-HmSources $xp
    $tiles = Sort-Tiles (Get-HmWant $xp $choice $countries)
    $tset = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($t in $tiles) { [void]$tset.Add($t) }
    $info0 = Get-HmInfo $xp
    $old = @{}
    if ($info0 -and (Test-HmCurrent $info0.Version) -and $info0.Choice -eq $choice) { $old = $info0.Tiles }
    # remove tiles that are not wanted any more (also those of older versions)
    $keep = @{}; foreach ($t in $tiles) { $sw = Split-TK $t; $keep[(Split-Path -Leaf (Get-ShTileRel $sw[0] $sw[1]))] = $true }
    $end = Join-Path $d 'Earth nav data'
    if (Test-Path -LiteralPath $end) { foreach ($f in @(Get-ChildItem -LiteralPath $end -Recurse -File -Filter '*.dsf')) { if (-not $keep.ContainsKey($f.Name)) { Remove-Item -LiteralPath $f.FullName } } }
    $todo = @($tiles | Where-Object { $null -eq $only -or $only.Contains($_) -or -not $old.ContainsKey($_) })
    $sigs = @{}; foreach ($k in $old.Keys) { if ($tset.Contains($k)) { $sigs[$k] = $old[$k] } }
    foreach ($t in $todo) { $sigs.Remove($t) }
    Write-HmInfo $d $choice $countries $tiles $sigs $false
    if ($lib) { Write-Knicks $xp $lib[0] $lib[1] $tset $choice }
    [void](Set-ShIniPlace $xp)
    $total = 0; $kept = 0
    $agent = "XP12 Forest Tweak $Version (hedge overlay, see ATTRIBUTION.txt)"
    $p = New-Prog 'Hedge tiles' $todo.Count; $last = [DateTime]::Now; $finished = $false
    # the tiles are built on several cores at once (FdtHedgeMap.Tiles); PowerShell shows the progress and keeps
    # hedgerow_map.txt up to date, so a stop (Cancel, Ctrl+C) loses nothing that is finished
    $jobs = @(); $srcOf = @{}
    foreach ($t in $todo) {
        $sw = Split-TK $t; $s = $sw[0]; $w = $sw[1]
        $knick = $choice -eq 'Knicks' -and $KnickTiles.Contains($t)
        $src = Get-HmTileSource $srcs $s $w; $srcOf[$t] = $src
        $j = New-Object FdtTileJob
        $j.S = $s; $j.W = $w; $j.Kind = [string]$src.Kind; $j.P1 = [string]$src.P1; $j.P2 = [string]$src.P2; $j.Knick = $knick
        $j.VHedge = $(if ($knick) { $ShVKnick } else { $HmVHedge }); $j.Path = Join-Path $d ('Earth nav data/' + (Get-ShTileRel $s $w))
        $jobs += $j
    }
    $task = $null; $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    try {
        if ($jobs.Count) {
            $need = [long]($jobs.Count * 3MB)
            if ((Get-Free $d) -lt $need + $DiskMargin) { throw 'Not enough free disk space - stopped. Everything done so far is logged and safe.' }
            # RAM per tile: about 300 MB + 180 bytes per map point of the large maps (the densest tile in England about
            # 3 GB), so dense tiles are not built on too many cores at once
            $need = [long]600MB; foreach ($j in $jobs) { $q = [long]300MB + [long]180 * [FdtHedgeMap]::LazyPoints($j.S, $j.W); if ($q -gt $need) { $need = $q } }
            $wk = Get-Workers $need
            Show-Workers $wk 'hedge tiles'
            [FdtHedgeMap]::Towns = (@($countries) -contains 'towns')
            $task = [FdtHedgeMap]::Tiles([FdtTileJob[]]$jobs, $wk.N, $agent, $ShVRow)
            while ($true) {
                $fin = $task.IsCompleted
                for ($k = 0; $k -lt $jobs.Count; $k++) {
                    if ($jobs[$k].Done -and $seen.Add($k)) { $t = TK $jobs[$k].S $jobs[$k].W; $sigs[$t] = Get-SrcSig $srcOf[$t]; $total += $jobs[$k].Map; $kept += $jobs[$k].Kept }
                }
                Step-Prog $p $seen.Count $seen.Count $todo.Count
                if (([DateTime]::Now - $last).TotalSeconds -gt 10) { Write-HmInfo $d $choice $countries $tiles $sigs $false; $last = [DateTime]::Now }
                if ($fin) { break }
                Start-Sleep -Milliseconds 200
            }
            $bad = @($jobs | Where-Object { $_.Err }) | Select-Object -First 1
            if ($bad) { throw "hedge tile $($bad.S) $($bad.W): $($bad.Err)" }
        }
        $finished = $true
    } finally {
        if ($task -and -not $task.IsCompleted) { [FdtHedgeMap]::Cancel = $true; try { $task.Wait() } catch { } }
        for ($k = 0; $k -lt $jobs.Count; $k++) { if ($jobs[$k].Done -and $seen.Add($k)) { $t = TK $jobs[$k].S $jobs[$k].W; $sigs[$t] = Get-SrcSig $srcOf[$t] } }
        End-Prog $p
        if (-not $finished) {
            # stopped (Ctrl+C or an error): keep the progress, the next run goes on from here
            Write-HmInfo $d $choice $countries $tiles $sigs $false
            TLog "hedge overlay: stopped after $($sigs.Count) of $($tiles.Count) tiles"
        }
    }
    if (Test-Path -LiteralPath $end) { foreach ($sub in @(Get-ChildItem -LiteralPath $end -Directory)) { if (@(Get-ChildItem -LiteralPath $sub.FullName -Force).Count -eq 0) { Remove-Item -LiteralPath $sub.FullName } } }
    $att = @('XP12 Forest Tweak - hedge overlay (made on this computer)', '',
             'Hedges, hedgebanks (Knicks), tree rows and copses from official maps (changed: only outlines and type',
             'kept, compact format, turned into X-Plane forest strips and tree rows, cut into 1x1 degree tiles):')
    foreach ($f in $HmFiles) { if ($script:HmFound -contains $f[0]) { $att += "  $($f[2]): $($f[3])"; $att += "    $($f[4])" } }
    $att += @('', 'Hedges and tree rows where the maps have none: taken over from the simHeaven scenery on this',
              'computer (OpenStreetMap data, (c) OpenStreetMap contributors, ODbL).',
              'The data providers do not endorse this project.',
              'Made for use on this computer only - do not share this folder.', '',
              'Restore original in XP12 Forest Tweak removes this folder.')
    Write-Bytes (Join-Path $d 'ATTRIBUTION.txt') ([Text.Encoding]::ASCII.GetBytes(($att -join "`r`n") + "`r`n"))
    Write-HmInfo $d $choice $countries $tiles $sigs $true
    [void](Set-ShIniPlace $xp)
    $took = Took $t0
    TLog "hedge overlay: $($todo.Count) of $($tiles.Count) tiles built, $total map features, $kept simHeaven features ($took)"
    Write-Host "  Hedge overlay: $($tiles.Count) tiles, $total features from the hedge maps ($took)" -ForegroundColor Green
    $set = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($t in $tiles) { [void]$set.Add($t) }
    return ,$set
}

function Invoke-StartOffers($xp, $targets, $st) {
    # after an update: offers to put the tweak back at once (same settings), instead of only a hint
    if ((Test-SwitchedOff $xp) -or (Test-XPRunning)) { return }
    if ($st.N -and $st.NReset) {
        Write-Host ''
        if (Ask-Yes "  An update reset $($st.NReset) forest files. Tweak them again now (same settings)? [Y/n]") {
            [void](Invoke-ApplyValues $xp $targets $st.X $st.H $st.HP)
            $script:StCache = $null
        }
    }
    if (Get-HedgeHint $xp) {
        Write-Host ''
        if (Ask-Yes '  Bring the hedges up to date now? [Y/n]') { Repair-Hedges $xp; Write-Host '  Hedges are up to date.' -ForegroundColor Green }
    }
}

function Get-HedgeHint($xp) {
    # short note when the hedge overlay needs Check & repair (interrupted build, simHeaven changed), else ''
    if (-not (Get-KnickInfo $xp).On) { return '' }
    $info = Get-HmInfo $xp
    if (-not $info) { return '' }
    if (-not (Test-HmCurrent $info.Version)) { return 'built with an older version - run Check & repair [4] to update them' }
    if ($info.Incomplete) { return 'building was interrupted - run Check & repair [4] to finish it' }
    $ch = Get-HmChanged $xp
    if ($ch.Count) { return "hedge maps or simHeaven changed since they were built ($($ch.Count) tiles) - run Check & repair [4]" }
    return ''
}

function Get-HmMapSig {
    # official map files that come with the tool and their sizes ("sh:6516538 ni:..."), kept in hedgerow_map.txt
    @(foreach ($f in $HmFiles) { $p = Get-HmFile $f[1]; if ($p) { "$($f[0]):$((Get-Item -LiteralPath $p).Length)" } }) -join ' '
}
function Get-HmNewMaps($xp) {
    # 1.7.1: country keys whose official map file is new or changed since the hedges were built (e.g. after a tool
    # update with a new country), without countries left out with 'x<key>' - shown as "New maps: ..." in the window
    $info = Get-HmInfo $xp
    if (-not $info -or -not $info.HasMaps -or -not (Get-KnickInfo $xp).On) { return @() }
    $out = @()
    foreach ($m2 in ((Get-HmMapSig) -split ' ')) {
        $kv = $m2.Split(':'); if ($kv.Count -ne 2 -or $info.Maps[$kv[0]] -eq $kv[1]) { continue }
        $c = $HmFileCountry[$kv[0]]
        if ($c -and @($info.Countries) -notcontains "x$c" -and $out -notcontains $c) { $out += $c }
    }
    return $out
}
function Get-HmChanged($xp) {
    # tiles whose simHeaven source changed since they were built (e.g. after a simHeaven update), and (1.7) the
    # built tiles of the countries whose official map file is new, changed or gone (e.g. after a tool update)
    $out = New-Object 'System.Collections.Generic.HashSet[string]'
    $info = Get-HmInfo $xp
    if (-not $info) { return ,$out }
    $srcs = Get-HmSources $xp
    foreach ($t in $info.Tiles.Keys) { $sw = Split-TK $t; if ((Get-SrcSig (Get-HmTileSource $srcs $sw[0] $sw[1])) -ne $info.Tiles[$t]) { [void]$out.Add($t) } }
    $now = @{}; foreach ($m2 in ((Get-HmMapSig) -split ' ')) { $kv = $m2.Split(':'); if ($kv.Count -eq 2) { $now[$kv[0]] = $kv[1] } }
    $keys = @(@($now.Keys) + @($info.Maps.Keys) | Sort-Object -Unique)
    foreach ($k in $keys) {
        if ($info.HasMaps -and $now[$k] -eq $info.Maps[$k]) { continue }
        if (-not $info.HasMaps -and -not $now.ContainsKey($k)) { continue }
        $c = $HmFileCountry[$k]; if (-not $c) { continue }
        foreach ($t in (Get-CountryTiles $c)) { if ($info.Tiles.ContainsKey($t)) { [void]$out.Add($t) } }
    }
    return ,$out
}

function Get-KnickPath($xp) { Join-Path $xp "Custom Scenery/$KnickDir" }

function Get-KnickInfo($xp) {
    # active, tree height and profile of a library generated by this tool
    $lt = Join-Path (Get-KnickPath $xp) 'library.txt'
    if (Test-Path -LiteralPath $lt) {
        foreach ($l in [IO.File]::ReadAllLines($lt, $Latin1)) {
            if ($l -match ('^' + [regex]::Escape($KnickMark) + '.*\|\s*height\s+([0-9.]+)\s+(\w+)')) {
                return [pscustomobject]@{ On = $true; H = [double]::Parse($Matches[1], $Inv); HP = $Matches[2] }
            }
        }
    }
    [pscustomobject]@{ On = $false; H = $null; HP = $null }
}

function Get-IniPath($xp) { Join-Path $xp 'Custom Scenery/scenery_packs.ini' }

function Read-Ini($xp) {
    $p = Get-IniPath $xp
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    $raw = [IO.File]::ReadAllText($p, $Utf8)
    $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    [pscustomobject]@{ Lines = @($raw -split [regex]::Escape($nl)); NL = $nl }
}

function Write-Ini($xp, $lines, $nl) {
    # one backup per day in ForestDensityTweak, then write via a temp file
    $p = Get-IniPath $xp
    $bk = Join-Path (Get-TweakDir $xp) ('scenery_packs.ini.backup-' + (Get-Date -Format 'yyyyMMdd'))
    if ((Test-Path -LiteralPath $p) -and -not (Test-Path -LiteralPath $bk)) { Copy-Item -LiteralPath $p -Destination $bk }
    Write-Bytes $p ($Utf8.GetBytes(($lines -join $nl)))
}

function Test-PackLine([string]$line, [string]$folder) {
    # true for the scenery_packs.ini line of exactly this Custom Scenery folder (enabled or disabled)
    if ($line -match '(?i)^SCENERY_PACK(?:_DISABLED)?\s+Custom Scenery/(.+?)/?\s*$') { return $Matches[1].ToLower() -eq $folder.ToLower() }
    return $false
}

function Set-PackPlace($xp, [string]$folder, [string]$rx, [string]$fallbackFolder, [string]$belowRx = '') {
    # lists $folder directly above the first line matching $rx (else directly below the first line matching $belowRx,
    # else above $fallbackFolder, else at the top); $true if changed
    $ini = Read-Ini $xp
    if (-not $ini) { return $false }
    $mine = "SCENERY_PACK Custom Scenery/$folder/"
    $rest = @($ini.Lines | Where-Object { -not (Test-PackLine $_ $folder) })
    $i = -1
    for ($k = 0; $k -lt $rest.Count; $k++) { if ($rest[$k] -match $rx) { $i = $k; break } }
    if ($i -lt 0 -and $belowRx) { for ($k = 0; $k -lt $rest.Count; $k++) { if ($rest[$k] -match $belowRx) { $i = $k + 1; break } } }
    if ($i -lt 0 -and $fallbackFolder) { for ($k = 0; $k -lt $rest.Count; $k++) { if (Test-PackLine $rest[$k] $fallbackFolder) { $i = $k; break } } }
    if ($i -lt 0) { for ($k = 0; $k -lt $rest.Count; $k++) { if ($rest[$k].StartsWith('SCENERY_PACK')) { $i = $k; break } } }
    if ($i -lt 0) { $i = $rest.Count }
    $new = @()
    if ($i -gt 0) { $new += $rest[0..($i - 1)] }
    $new += $mine
    if ($i -lt $rest.Count) { $new += $rest[$i..($rest.Count - 1)] }
    if (($new -join "`n") -eq ($ini.Lines -join "`n")) { return $false }
    Write-Ini $xp $new $ini.NL
    return $true
}
# the tweak library directly above the simHeaven libraries (free Vegetation Library or X-WORLD Pro Library)
function Set-KnickIniPlace($xp) { Set-PackPlace $xp $KnickDir '(?i)simheaven.*(vegetation.*librar|X-WORLD-Pro_Library)' $null }
# the hedge overlay above all simHeaven packs and above Global Forests v2: their forest exclusions would hide it
# otherwise. Without both (official maps only): directly below the global airports, so custom airports stay on top.
function Set-ShIniPlace($xp) { Set-PackPlace $xp $ShDir '(?i)^SCENERY_PACK(_DISABLED)?\s+(.*[/\\])?(simHeaven_X-World(_|-Pro_(?!Library|Add-ons))|Global_Forests)' $KnickDir '(?i)^SCENERY_PACK(_DISABLED)?\s+\*GLOBAL_AIRPORTS\*' }

function Remove-KnickIni($xp) {
    $ini = Read-Ini $xp
    if (-not $ini -or -not @($ini.Lines | Where-Object { Test-PackLine $_ $KnickDir }).Count) { return }
    Write-Ini $xp @($ini.Lines | Where-Object { -not (Test-PackLine $_ $KnickDir) }) $ini.NL
}

function Write-Knicks($xp, [double]$h, [string]$hp, $built, [string]$choice = 'Knicks') {
    # creates or updates the tweak library for tree height $h / profile $hp. $built: tiles of the hedge overlay
    # (there the simHeaven hedges and tree rows are hidden, the overlay has them). $choice: 'Knicks' or 'enhanced'
    if ($null -eq $built) { $built = New-Object 'System.Collections.Generic.HashSet[string]' }
    $d = Get-KnickPath $xp
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    $tex = Join-Path $xp 'Resources/default scenery/1200 forests/textures'
    foreach ($name in $KnickTextures) {
        $src = $null
        foreach ($ext in '.dds', '.png') { $c = Join-Path $tex ($name + $ext); if (Test-Path -LiteralPath $c) { $src = $c; break } }
        if (-not $src) { throw "X-Plane default tree texture not found: $name (run the X-Plane installer 'Update')" }
        $dst = Join-Path $d (Split-Path -Leaf $src)
        if (-not (Test-Path -LiteralPath $dst) -or (Get-Item -LiteralPath $dst).Length -ne (Get-Item -LiteralPath $src).Length) {
            if ((Get-Free $d) -lt (Get-Item -LiteralPath $src).Length + $DiskMargin) { throw 'Not enough free disk space.' }
            Copy-Item -LiteralPath $src -Destination "$dst.tmp" -Force
            Move-Item -LiteralPath "$dst.tmp" -Destination $dst -Force
        }
    }
    $hb = if ($h -lt 1.0 -and $hp -eq 'realistic') { Rnd (1.0 - (1.0 - $h) * 0.5) 4 } else { $h }    # bushes: like shrubs
    foreach ($k in $KnickKinds) {
        foreach ($s in $KnickSeasons) {
            $out = @('A', '1200', 'FOREST', '', "$KnickMark $Version - do not edit, Restore original removes it",
                     "# $($k[1]), season $($s[0]), tree height factor $(Fmt $h) $hp", '',
                     'SHADER_2D', "`tTEXTURE $($s[1]).png", "`tSEASONAL $($s[2]).png", "`tTEXTURE_NORMAL 1`ttrees_bb1_NML.png",
                     "`tWEATHER $($s[3]).png", "`tBLEND_HASH 0.5", "`tSUPER_ROUGHNESS 1.0", "`tNORMAL_TRANSLUCENCY", '',
                     "LOD $($k[4])", 'SCALE_X 2048', 'SCALE_Y 4096', "SPACING $($k[2]) $($k[2])", "RANDOM $($k[3]) $($k[3])", '',
                     "#`ts`tt`tw`th`toff`tfreq`tmin`tmax`tquads`tlayer`tname")
            foreach ($r in $k[5]) {
                if ($r[0] -is [string] -and $r[0] -eq 'P') { $out += $r[1]; continue }               # perlin noise parameters
                if ($r[0] -is [string] -and $r[0] -eq 'G') { $out += "GROUP 0 $($r[1])"; continue }   # tree group with its share of the forest
                $f = if ($r[8] -eq 't') { $h } else { $hb }      # small trees in scrub scale like bushes
                $out += "TREE`t$($r[0])`t$($r[1])`t$($r[2])`t$($r[3])`t$($r[4])`t$($r[5])`t$(Fmt ([double]$r[6] * $f))`t$(Fmt ([double]$r[7] * $f))`t2`t0`t$($r[9])"
            }
            Write-Bytes (Join-Path $d "$($k[0])_$($s[0]).for") ([Text.Encoding]::ASCII.GetBytes(($out -join "`r`n") + "`r`n"))
        }
    }
    $blank = @('A', '1200', 'FOREST', '', "$KnickMark $Version - do not edit, Restore original removes it",
               '# empty forest: hides the simHeaven hedges and tree rows where the hedgerow map has them', '',
               'TEXTURE trees_bb1_ALB.png', 'LOD 1', 'SCALE_X 2048', 'SCALE_Y 4096', 'SPACING 10000 10000', 'RANDOM 0 0',
               "TREE`t224`t2848`t118`t124`t59`t100`t0.1`t0.1`t2`t0`tnone")
    Write-Bytes (Join-Path $d 'blank.for') ([Text.Encoding]::ASCII.GetBytes(($blank -join "`r`n") + "`r`n"))
    Write-Bytes (Join-Path $d 'blank.fac') ([Text.Encoding]::ASCII.GetBytes($BlankFac))
    $lib = @('A', '800', 'LIBRARY', '', ("$KnickMark $Version | height $(Fmt $h) $hp | choice $choice" + $(if ($built.Count) { ' | map' } else { '' })),
             '# Hedges: hedgebanks (Knicks) in the Knick areas, enhanced hedges elsewhere, for all four seasons.',
             "# Knick areas: $KnickArea.",
             '# simHeaven files are not changed. Restore original removes this folder.', '')
    foreach ($s in $KnickSeasons) {
        $lib += "EXPORT_SEASON $($s[0]) $ShVKnick knickmap_$($s[0]).for"
        $lib += "EXPORT_SEASON $($s[0]) $ShVRow treerow_$($s[0]).for"
        $lib += "EXPORT_SEASON $($s[0]) $HmVHedge hedge_$($s[0]).for"
    }
    $libTiles = New-Object 'System.Collections.Generic.HashSet[string]'
    if ($choice -eq 'Knicks') { $libTiles.UnionWith($KnickTiles); $libTiles.ExceptWith($built) }
    if ($libTiles.Count) {
        $lib += @('', '# Knick areas without overlay tiles: free X-World hedges, tree rows and scrub become Knicks', 'REGION_DEFINE xp12_foresttweak_knicks_north')
        foreach ($r in (Get-TilesRects $libTiles)) { $lib += "REGION_RECT $r" }
        $lib += @('REGION xp12_foresttweak_knicks_north', '')
        foreach ($k in $KnickKinds) { if ($k[6]) { foreach ($s in $KnickSeasons) { $lib += "EXPORT_EXCLUDE_SEASON $($s[0]) $($k[6]) $($k[0])_$($s[0]).for" } } }
    }
    $bk = New-Object 'System.Collections.Generic.HashSet[string]'
    if ($choice -eq 'Knicks') { $bk.UnionWith($built); $bk.IntersectWith($KnickTiles) }
    $other = New-Object 'System.Collections.Generic.HashSet[string]'; $other.UnionWith($built); $other.ExceptWith($bk)
    foreach ($g in @(@('xp12_foresttweak_overlay_knick', $bk, $true), @('xp12_foresttweak_overlay', $other, $false))) {
        if (-not $g[1].Count) { continue }
        $lib += @('', ('# tiles of the hedge overlay: its hedges' + $(if ($g[2]) { ' and tree rows' } else { '' }) + ' replace the simHeaven ones'), "REGION_DEFINE $($g[0])")
        foreach ($r in (Get-TilesRects $g[1])) { $lib += "REGION_RECT $r" }
        $lib += @("REGION $($g[0])", '')
        foreach ($vp in $ProHedgeFac) { $lib += "EXPORT_EXCLUDE $vp blank.fac" }
        foreach ($s in $KnickSeasons) {
            $vps = @($HedgeVPath) + $ProHedgeFor; if ($g[2]) { $vps += $RowVPath }
            foreach ($vp in $vps) { $lib += "EXPORT_EXCLUDE_SEASON $($s[0]) $vp blank.for" }
            if ($g[2]) { $lib += "EXPORT_EXCLUDE_SEASON $($s[0]) simheaven/forests/shrubs.for scrub_$($s[0]).for" }
        }
    }
    Write-Bytes (Join-Path $d 'library.txt') ([Text.Encoding]::ASCII.GetBytes(($lib -join "`r`n") + "`r`n"))
    $moved = Set-KnickIniPlace $xp
    TLog "knicks: library written (height $h $hp), scenery_packs.ini $(if ($moved) { 'updated' } else { 'ok' })"
}

function Remove-Knicks($xp) {
    $d = Get-KnickPath $xp
    if (Test-Path -LiteralPath $d) {
        $names = @('library.txt', 'blank.for', 'blank.fac')
        foreach ($k in $KnickKinds) { foreach ($s in $KnickSeasons) { $names += "$($k[0])_$($s[0]).for" } }
        foreach ($n in $KnickTextures) { $names += "$n.dds"; $names += "$n.png" }
        foreach ($f in @(Get-ChildItem -LiteralPath $d -File)) {
            if ($names -contains $f.Name -or $f.Name.EndsWith('.tmp') -or $f.Name.EndsWith('.fdt_tmp')) { Remove-Item -LiteralPath $f.FullName }
        }
        if (@(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) { Remove-Item -LiteralPath $d }
        else { Warn "  Folder Custom Scenery\$KnickDir has other files in it and was left in place (inactive)." }
    }
    Remove-KnickIni $xp
    TLog 'knicks: removed'
}

function Get-KnickLibVersion($xp) {
    $lt = Join-Path (Get-KnickPath $xp) 'library.txt'
    if (-not (Test-Path -LiteralPath $lt)) { return $null }
    foreach ($l in [IO.File]::ReadAllLines($lt, $Latin1)) { if ($l -match ('^' + [regex]::Escape($KnickMark) + '\s+(\S+)')) { return $Matches[1] } }
    return $null
}

function Get-HedgeChoice($xp, $overall) {
    # current hedge choice: 'default', 'enhanced' or 'Knicks'
    if ((Get-KnickInfo $xp).On) {
        $lt = Join-Path (Get-KnickPath $xp) 'library.txt'
        $txt = [IO.File]::ReadAllText($lt, $Latin1)
        if ($txt -match '\|\s*choice\s+(\w+)') { return $Matches[1] }
        return 'Knicks'
    }
    if ($overall) { return $overall }
    return 'default'
}

function Get-ShPack($xp) { Join-Path $xp "Custom Scenery/$ShDir" }
function Get-ShTileRel([int]$s, [int]$w) {
    $f = '{0}{1:00}{2}{3:000}' -f $(if ($s -lt 0) { '-' } else { '+' }), [Math]::Abs([Math]::Floor($s / 10) * 10), $(if ($w -lt 0) { '-' } else { '+' }), [Math]::Abs([Math]::Floor($w / 10) * 10)
    $n = '{0}{1:00}{2}{3:000}.dsf' -f $(if ($s -lt 0) { '-' } else { '+' }), [Math]::Abs($s), $(if ($w -lt 0) { '-' } else { '+' }), [Math]::Abs($w)
    "$f/$n"
}
function Test-ShInfo($xp) {
    $m = Join-Path (Get-ShPack $xp) 'hedgerow_map.txt'
    (Test-Path -LiteralPath $m) -and ([IO.File]::ReadAllText($m, $Latin1).StartsWith($KnickMark))
}

function Remove-ShMap($xp) {
    $d = Get-ShPack $xp
    if (Test-Path -LiteralPath $d) {
        foreach ($f in @(Get-ChildItem -LiteralPath $d -File -Recurse)) {
            if ($f.Name.EndsWith('.dsf') -or $f.Name -eq 'ATTRIBUTION.txt' -or $f.Name -eq 'hedgerow_map.txt' -or $f.Name.EndsWith('.tmp') -or $f.Name.EndsWith('.fdt_tmp')) { Remove-Item -LiteralPath $f.FullName }
        }
        foreach ($sub in @(Get-ChildItem -LiteralPath $d -Directory -Recurse | Sort-Object { $_.FullName.Length } -Descending)) {
            if (@(Get-ChildItem -LiteralPath $sub.FullName -Force).Count -eq 0) { Remove-Item -LiteralPath $sub.FullName }
        }
        if (@(Get-ChildItem -LiteralPath $d -Force).Count -eq 0) { Remove-Item -LiteralPath $d }
        else { Warn "  Folder Custom Scenery\$ShDir has other files in it and was left in place." }
    }
    $ini = Read-Ini $xp
    if ($ini -and @($ini.Lines | Where-Object { Test-PackLine $_ $ShDir }).Count) { Write-Ini $xp @($ini.Lines | Where-Object { -not (Test-PackLine $_ $ShDir) }) $ini.NL }
    TLog 'hedgerow map: removed'
}


# ---------------------------------------------------------------- [1] choose settings
function Read-Spacing([double]$current, [bool]$tweaked) {
    Write-Host "  Step 1/$script:StepN  Tree spacing"
    Write-Host '  Lower = closer trees = denser forest.'
    Write-Host ''
    for ($i = 0; $i -lt 3; $i++) { Write-Host ('    [{0}] {1,-11} {2,-4}  {3}' -f ($i + 1), $Presets[$i][0], (Fmt $Presets[$i][1]), $Presets[$i][2]) }
    Write-Host "    [4] Custom      $(Fmt $MinFac) - 1.0"
    Write-Host ''
    $cur = $null
    for ($i = 0; $i -lt 3; $i++) { if ($Presets[$i][1] -eq $current) { $cur = "$($i + 1)" } }
    if (-not $tweaked) { $cur = '2'; $current = $DefaultFac }
    $hint = if ($cur) { "Enter = $cur" } else { "Enter = keep $(Fmt $current)" }
    while ($true) {
        $a = (Read-Host "  Choose ($hint)").Trim()
        if ($a -eq '') { return $current }
        if ($a -match '^[123]$') { return [double]$Presets[[int]$a - 1][1] }
        if ($a -eq '4') { return (Read-Value $MinFac $current 'tree spacing') }
        $v = Parse-Value $a $MinFac      # a value typed directly is fine too
        if ($null -ne $v) { return $v }
        Warn '  Please choose 1, 2, 3 or 4.'
    }
}

function Read-Height([double]$current, [bool]$tweaked) {
    Write-Host "  Step 2/$script:StepN  Tree height"
    Write-Host '  Lower = smaller trees. Conifers shrink a bit less. 3D tree models included.'
    Write-Host ''
    for ($i = 0; $i -lt $HeightPresets.Count; $i++) { Write-Host ('    [{0}] {1,-16} {2,-4}' -f ($i + 1), $HeightPresets[$i][0], ([double]$HeightPresets[$i][1]).ToString('0.0', $Inv)) }
    $n = $HeightPresets.Count + 1
    Write-Host "    [$n] Custom           $(Fmt $MinHeight) - 1.0"
    Write-Host ''
    if (-not $tweaked) { $current = $DefaultHeight }
    $cur = $null
    for ($i = 0; $i -lt $HeightPresets.Count; $i++) { if ($HeightPresets[$i][1] -eq $current) { $cur = "$($i + 1)" } }
    $hint = if ($cur) { "Enter = $cur" } else { "Enter = keep $(Fmt $current)" }
    while ($true) {
        $a = (Read-Host "  Choose ($hint)").Trim()
        if ($a -eq '') { return $current }
        if ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -lt $n) { return [double]$HeightPresets[[int]$a - 1][1] }
        if ($a -eq "$n") { return (Read-Value $MinHeight $current 'tree height') }
        $v = Parse-Value $a $MinHeight      # a value typed directly is fine too
        if ($null -ne $v) { return $v }
        Warn "  Please choose a number from 1 to $n."
    }
}

function Read-Hedges([string]$current) {
    Write-Host "  Step 3/$script:StepN  Hedges"
    Write-Host '  How hedges and tree rows look. Official hedge maps add missing hedges.'
    Write-Host ''
    Write-Host '    [1] Original          as simHeaven made them'
    Write-Host '    [2] Green hedges      4 - 5 m, all four seasons, visible up to 8 km'
    Write-Host '    [3] + Hedgebanks      green hedges, plus the Knick look in northern Germany'
    Write-Host '        (Knicks)          and Denmark: mixed bushes with single tall trees'
    Write-Host ''
    $cur = if ($current -eq 'Knicks') { '3' } elseif ($current -eq 'enhanced') { '2' } else { '1' }
    while ($true) {
        $a = (Read-Host "  Choose (Enter = $cur)").Trim(); if ($a -eq '') { $a = $cur }
        if ($a -eq '1') { return 'default' } elseif ($a -eq '2') { return 'enhanced' } elseif ($a -eq '3') { return 'Knicks' }
        Warn '  Please choose 1, 2 or 3.'
    }
}

function Get-ProCountries($xp) {
    # @(key, name, tiles) of the countries with X-WORLD Pro tiles on this computer
    $pro = Get-HmProTiles $xp
    $opts = @()
    foreach ($c in $CountryTable) { $t = Get-CountryTiles $c[0]; $t.IntersectWith($pro); if ($t.Count) { $opts += ,@($c[0], $c[1], $t.Count) } }
    return ,$opts
}

function Read-Countries($xp, $current) {
    $pro = Get-HmProTiles $xp
    $opts = Get-ProCountries $xp
    Write-Host ''
    Write-Host '  Countries - X-WORLD Pro hedges are rebuilt here (Knick areas always):'
    Write-Host ''
    for ($i = 0; $i -lt $opts.Count; $i++) { Write-Host ('    [{0}] {1,-12} {2,4} tiles' -f ($i + 1), $opts[$i][1], $opts[$i][2]) }
    Write-Host ('    [A] all X-WORLD Pro tiles on this computer  {0,4} tiles' -f $pro.Count)
    Write-Host ''
    $cur = @($opts | ForEach-Object { $_[0] })      # first time: all countries with Pro tiles
    if ($current -and @($current).Count) { $cur = @($current) }
    if ($cur -contains 'all') { $hint = 'A' }
    else {
        $hint = (@(for ($i = 0; $i -lt $opts.Count; $i++) { if ($cur -contains $opts[$i][0]) { "$($i + 1)" } }) -join ',')
        if (-not $hint) { $hint = 'none' }
    }
    while ($true) {
        $a = (Read-Host "  Choose, e.g. 1,2,5 (Enter = $hint)").Trim().ToLower()
        if ($a -eq '') { return $cur }
        if ($a -eq 'a') { return @('all') }
        $parts = @($a -split '[ ,;]+' | Where-Object { $_ })
        $ok = $parts.Count -gt 0
        foreach ($p in $parts) { if (-not ($p -match '^\d+$' -and [int]$p -ge 1 -and [int]$p -le $opts.Count)) { $ok = $false } }
        if ($ok) { return @($parts | ForEach-Object { [int]$_ } | Sort-Object -Unique | ForEach-Object { $opts[$_ - 1][0] }) }
        Warn "  Please type numbers from 1 to $($opts.Count) (e.g. 1,2) or A."
    }
}

function Confirm-FreeOff($xp, $det) {
    # free X-World and X-WORLD Pro both on for the same region -> offer to turn the free packs off
    if (-not $det.Both.Count) { return $det }
    $regions = $det.Both -join ', '
    Write-Host ''
    Warn "  simHeaven X-World (free) and X-WORLD Pro are both on for $regions."
    Warn '  This shows buildings, forests and roads twice.'
    Write-Host ''
    if (-not (Ask-Yes '  Turn off the free packs of these regions in scenery_packs.ini? (backup kept) [Y/n]')) { return $det }
    $ini = Read-Ini $xp
    $low = @($det.Both | ForEach-Object { $_.ToLower() })
    $new = @(foreach ($l in $ini.Lines) {
        if ($l -match '(?i)^SCENERY_PACK\s+((?:.*[/\\])?simHeaven_X-World_(.+?)-\d-[^/\\]+[/\\]?)\s*$' -and $low -contains $Matches[2].ToLower()) { "SCENERY_PACK_DISABLED $($Matches[1])" } else { $l }
    })
    Write-Ini $xp $new $ini.NL
    TLog "free X-World turned off for $regions"
    Write-Host "  Free X-World turned off for $regions." -ForegroundColor Green
    return (Get-HmDetect $xp)
}

function Invoke-ChooseSettings($xp, $targets, [switch]$Quick, [hashtable]$Preset, [switch]$PlanOnly) {
    # -Quick: recommended settings without the three steps (tree spacing 0.7, height 0.7, hedgebanks, with
    # X-WORLD Pro all countries that have Pro tiles); the summary is still shown for confirmation
    # -Preset @{ Fac; H; Hedges; Countries }: settings chosen in the window instead of the three steps
    # -PlanOnly: only work out what would change and return it (live preview of the window), nothing is asked or changed
    if (-not $PlanOnly) { if (Test-Blocked) { return } }
    $wasOff = Test-SwitchedOff $xp
    if (-not $PlanOnly) { Confirm-TweakActive $xp $targets }
    # state read at the start (or by Status) is still valid when nothing was changed since then
    $st = $script:StCache
    if ($wasOff -or -not $st) { $st = Get-ForestState $xp $targets }
    $tweaked = $st.N -gt 0
    $ho = Get-HedgeOverview $xp
    $ki = Get-KnickInfo $xp
    $det = if ($PlanOnly) { Get-HmDetect $xp } else { Confirm-FreeOff $xp (Get-HmDetect $xp) }
    $hasSh = [bool]($ho.Files.Count -or $det.Pro.Count -or $det.Free.Count)
    $canHedge = $hasSh -or (Test-HmMaps)      # 1.7: the official hedge maps work without simHeaven too
    $hchoice = if ($canHedge) { Get-HedgeChoice $xp $ho.Overall } else { 'default' }
    $info = Get-HmInfo $xp
    $curC = @(); if ($info) { $curC = @($info.Countries) }
    $hasGf = @($targets | Where-Object { (Rel $xp $_) -match '^Custom Scenery' }).Count -gt 0
    $want = $hchoice; $wantC = $curC
    $gfT = @($targets | Where-Object { (Rel $xp $_) -match '^Custom Scenery' })
    $fs = Get-ForestSource $xp $gfT
    $fsCur = $null; $wantFs = $null
    if ($fs.Conts.Count) { $fsCur = $fs.Conts; $wantFs = Get-FsWant $fs $null }
    $script:StepN = if ($fsCur) { 4 } else { 3 }
    if ($Quick) {
        Write-Host ''
        Write-Host ('  Recommended setup: tree spacing Dense (0.7), tree height Smaller (0.7)' + $(if ($canHedge) { ', hedges and Knicks' } else { '' }))
        $fac = $DefaultFac; $hf = $DefaultHeight
        if ($canHedge) {
            $want = 'Knicks'
            if ($det.Pro.Count) { $wantC = @((Get-ProCountries $xp) | ForEach-Object { $_[0] }) }
        }
    } elseif ($Preset) {
        $fac = [double]$Preset.Fac; $hf = [double]$Preset.H
        if ($canHedge) {
            $want = [string]$Preset.Hedges
            if ($want -ne 'default') { $wantC = @($Preset.Countries) }
        }
        if ($fsCur -and $Preset.ContainsKey('ForestSrc') -and $Preset.ForestSrc) { $wantFs = Get-FsWant $fs $Preset.ForestSrc }
    } else {
        Write-Host ''
        Write-Host '  Nothing is changed until you confirm at the end.'
        Write-Host ''
        Write-Host ''
        $fac = Read-Spacing $st.X $tweaked
        Write-Host ''
        Write-Host ''
        $hf = Read-Height $st.H $tweaked
        Write-Host ''
        Write-Host ''
        if ($canHedge) {
            $want = Read-Hedges $hchoice
            if ($det.Pro.Count -and $want -ne 'default') { $wantC = @(Read-Countries $xp $curC) }
        } else { Write-Host "  Step 3/$script:StepN  Hedges   skipped - no official hedge map and no simHeaven X-World for your scenery" }
        if ($fsCur) { Write-Host ''; Write-Host ''; $wantFs = Read-ForestSource $fsCur }
    }
    $fsCh = $null; $fsChange = $false
    if ($fsCur) { $fsCh = Get-FsChanges $fs $wantFs; $fsChange = [bool]($fsCh.Off.Count -or $fsCh.On.Count -or $fsCh.Move) }
    $hp = if ($hf -lt 1.0) { 'realistic' } else { 'uniform' }
    # summary
    $same = (($fac -eq $st.X) -and ($hf -eq $st.H) -and ($hp -eq $st.HP)) -or (($fac -eq 1.0) -and ($hf -eq 1.0) -and ($st.X -eq 1.0) -and ($st.H -eq 1.0))
    $rebuild = $tweaked -and ((-not $same) -or $st.NOld -gt 0)       # restore first, then apply the new values
    $refresh = $tweaked -and $same -and $st.NOld -eq 0 -and $st.NOrig -gt 0
    $forestChange = $rebuild -or $refresh -or ((-not $tweaked) -and ($fac -ne 1.0 -or $hf -ne 1.0))
    $overlayOn = $want -ne 'default'
    if (-not $det.Pro.Count) { $wantC = @(@($wantC) | Where-Object { $_ -match '^x' -or $_ -eq 'towns' }) }      # without Pro only the left-out maps (and 'towns') count
    $changed = New-Object 'System.Collections.Generic.HashSet[string]'
    if ($info -and $overlayOn) { $changed = Get-HmChanged $xp }
    if ($info -and $overlayOn) {
        # official maps of a country switched on or off: rebuild the tiles of that country (border tiles too)
        $s0 = @(Get-HmSkip $info.Countries); $s1 = @(Get-HmSkip $wantC)
        foreach ($k in @($s0 + $s1 | Sort-Object -Unique)) { if (($s0 -contains $k) -ne ($s1 -contains $k)) { $changed.UnionWith((Get-CountryTiles $k)) } }
        # 1.7: trees in towns (token 'towns') switched on or off: rebuild the tiles with such trees (Great Britain)
        if ((@($info.Countries) -contains 'towns') -ne (@($wantC) -contains 'towns')) { $changed.UnionWith((Get-CountryTiles 'gb')) }
    }
    # tiles the plan wants that are not built (or built ones it does not want), e.g. after an earlier version
    $planDiff = $false
    if ($info -and $overlayOn -and (Test-HmCurrent $info.Version) -and $info.Choice -eq $want) {
        Write-Host '  Checking the hedge tiles ...'
        $plan0 = Get-HmWant $xp $want $wantC
        if ($plan0.Count -ne $info.Tiles.Count) { $planDiff = $true }
        else { foreach ($t in $plan0) { if (-not $info.Tiles.ContainsKey($t)) { $planDiff = $true; break } } }
    }
    $overlayChange = $overlayOn -and ((-not $info) -or (-not (Test-HmCurrent $info.Version)) -or $info.Choice -ne $want -or ((@($info.Countries | Sort-Object) -join ' ') -ne (@($wantC | Sort-Object) -join ' ')) -or $changed.Count -gt 0 -or $planDiff)
    $libChange = $overlayOn -and ((-not $ki.On) -or $ki.H -ne $hf -or $ki.HP -ne $hp -or (-not (Test-HmCurrent (Get-KnickLibVersion $xp))) -or $hchoice -ne $want -or $overlayChange)
    $hedgeChange = $canHedge -and ($want -ne $hchoice -or $overlayChange -or $libChange)
    $hedgeNeed = [long]0; $planTiles = 0; $planNew = 0; $planSec = 0.0
    Write-Host ''
    Write-Host ''
    Write-Host '  Summary'
    Write-Host '  -------'
    $now = if ($tweaked) { Format-Forest $st.X $st.H $st.HP } else { 'original' }
    if ($refresh) { $why = if ($st.NReset) { 'reset by an update' } else { 'not tweaked yet' }; Write-Host "  Forests   $now  ->  apply to $($st.NOrig) files $why" }
    elseif ($tweaked -and $same -and $st.NOld) { Write-Host "  Forests   $now  ->  re-apply with the latest improvements" }
    elseif ($forestChange) { Write-Host "  Forests   $now  ->  $(Format-Forest $fac $hf $hp)" }
    else { Write-Host "  Forests   $now  (unchanged)" }
    if ($canHedge) {
        if ($want -ne $hchoice) { Write-Host "  Hedges    $($ChoiceNames[$hchoice])  ->  $($ChoiceNames[$want])" }
        elseif ($libChange -and $want -eq 'Knicks' -and $ki.On -and ($ki.H -ne $hf -or $ki.HP -ne $hp)) { Write-Host "  Hedges    $($ChoiceNames[$want])  ->  heights follow the new tree height" }
        else { Write-Host ("  Hedges    $($ChoiceNames[$want])" + $(if ($hedgeChange) { '  ->  updated' } else { '  (unchanged)' })) }
        if ($det.Pro.Count -and $overlayOn) {
            $names = if ($wantC -contains 'all') { 'all' } else { (@($CountryTable | Where-Object { $wantC -contains $_[0] } | ForEach-Object { $_[1] }) -join ', ') }
            if (-not $names) { $names = 'none' }
            Write-Host "  Countries $names (X-WORLD Pro)"
        }
        $skipN = @(Get-HmSkip $wantC | ForEach-Object { $k = $_; @($CountryTable | Where-Object { $_[0] -eq $k } | ForEach-Object { $_[1] }) })
        if ($overlayOn -and $skipN.Count) { Write-Host "  Official hedge maps left out: $($skipN -join ', ')" }
    }
    if ($fsCur) { Write-Host ("  Forests from  $(Get-FsText $fsCur)" + $(if ($fsChange) { "  ->  $(Get-FsText $wantFs)" } else { '  (unchanged)' })) }
    Write-Host ''
    Write-Host '  What is changed'
    if ($forestChange) { Write-Host ('    {0,6} forest files      backups kept' -f $st.Files) }
    if ($hedgeChange -and $overlayOn) {
        $plan = Get-HmWant $xp $want $wantC
        if ((-not $info) -or (-not (Test-HmCurrent $info.Version)) -or $info.Choice -ne $want) { $nNew = $plan.Count }
        else { $nNew = @($plan | Where-Object { -not $info.Tiles.ContainsKey($_) -or $changed.Contains($_) }).Count }
        # rough values measured on X-WORLD Pro Europe: tiles with official map data about 1.1 s and 2.7 MB,
        # other tiles about 0.3 s and 1.3 MB (Windows)
        $dataT = Get-HmDataTiles
        $newT = @($plan | Where-Object { $nNew -eq $plan.Count -or -not $info.Tiles.ContainsKey($_) -or $changed.Contains($_) })
        $nD = @($newT | Where-Object { $dataT.Contains($_) }).Count; $nP = $newT.Count - $nD
        # large maps (France, Great Britain): per tile about 6 bytes per map line (single trees) plus 12 bytes per
        # further point (hedge lines, areas), and 1/30000 s (one core) per map line on top
        $big = [long]0; $bigP = [long]0
        foreach ($t in $newT) { $sw = Split-TK $t; $big += [FdtHedgeMap]::LazyLines($sw[0], $sw[1]); $bigP += [FdtHedgeMap]::LazyPoints($sw[0], $sw[1]) }
        $hedgeNeed = [long](($nD * 2.7 + $nP * 1.3) * 1MB) + $big * 6 + [Math]::Max([long]0, $bigP - $big) * 12
        $sec = $nD * 1.1 + $nP * 0.3 + $big / 30000.0 / [Math]::Max(1, (Get-Workers 600MB).N)
        $planTiles = $plan.Count; $planNew = $nNew; $planSec = $sec
        $size = if ($hedgeNeed -ge 1GB) { '{0:N1} GB' -f ($hedgeNeed / 1GB) } else { '{0:N0} MB' -f [Math]::Max(1, $hedgeNeed / 1MB) }
        if ($nNew) { Write-Host ('    {0,6} hedge tiles       {1} to build, {2}, up to about {3}' -f $plan.Count, $nNew, (Format-TimeRange $sec), $size) }
        else { Write-Host ('    {0,6} hedge tiles       up to date' -f $plan.Count) }
        Write-Host '         1 tweak library     hedge types for all four seasons'
    }
    if ($hedgeChange -and $ho.Files.Count -and (($want -ne 'default') -ne ($ho.Overall -eq 'enhanced'))) { Write-Host ('    {0,6} free X-World hedge files' -f $ho.Files.Count) }
    if ($hedgeChange -and -not $overlayOn -and ($ki.On -or (Test-ShInfo $xp))) { Write-Host '         2 tweak folders     removed' }
    if ($fsChange) {
        if ($fsCh.Off.Count) { Write-Host ('    {0,6} simHeaven forest packs switched off in scenery_packs.ini (backup kept)' -f $fsCh.Off.Count) }
        if ($fsCh.On.Count) { Write-Host ('    {0,6} simHeaven forest packs switched on in scenery_packs.ini (backup kept)' -f $fsCh.On.Count) }
        if ($fsCh.Move) { Write-Host '         1 Global Forests v2 moved below the simHeaven forest packs (backup kept)' }
    }
    if ($PlanOnly) {
        $pn = [long]0; $pt = 0.0
        if ($forestChange) {
            if ($hf -lt 1.0) { $pn = [long]((Get-Files $targets | Measure-Object Length -Sum).Sum * 0.35) }
            $pt = Get-Estimate $st $hf $rebuild
        }
        return [pscustomobject]@{ Nothing = (-not $forestChange -and -not $hedgeChange -and -not $fsChange); Forest = $forestChange; Files = $st.Files; FsChange = $fsChange; FsOff = $(if ($fsCh) { $fsCh.Off.Count } else { 0 }); FsOn = $(if ($fsCh) { $fsCh.On.Count } else { 0 }); FsMove = $(if ($fsCh) { $fsCh.Move } else { $false })
            Hedge = $hedgeChange; Tiles = $planTiles; NewTiles = $planNew; Sec = ($pt + $planSec); Bytes = ($pn + $hedgeNeed) }
    }
    if (-not $forestChange -and -not $hedgeChange -and -not $fsChange) { Write-Host '    nothing'; return }
    $need = 0
    if ($forestChange -and $hf -lt 1.0) {
        $need = [long]((Get-Files $targets | Measure-Object Length -Sum).Sum * 0.35)
        Write-Host ''
        Write-Host ("  Disk: about {0:N1} GB backups of the 3D tree models (free: {1:N1} GB)" -f ($need / 1GB), ((Get-Free $xp) / 1GB))
    }
    if (-not (Test-DiskOk $xp $need $hedgeNeed)) { return }
    if ($forestChange) {
        Write-Host "  Time: $(Format-TimeRange (Get-Estimate $st $hf $rebuild)) for the forests (depends on your computer)"
        if ($hasGf -and $fac -lt 1.0) { Write-Host "  Global Forests v2: cropland extra x$(Fmt $CropFac), sparse forests extra x$(Fmt $SparseFac['25']) / x$(Fmt $SparseFac['50'])" }
    }
    Write-Host ''
    if (-not (Ask-Yes '  Apply now? [Y/n]')) { Write-Host '  Cancelled - nothing was changed.'; return }
    TLog "choose: $now -> spacing $fac height $hf $hp; hedges $hchoice -> $want; countries $($wantC -join ' ')$(if ($fsCur) { "; forests from $(Get-FsText $fsCur) -> $(Get-FsText $wantFs)" })"
    $ok = $true
    Write-Host ''
    if ($forestChange) {
        if ($rebuild) {
            Write-Host '  Restoring originals ...'
            if (-not (Invoke-Restore $xp $targets -Quiet)) { Write-Host '  Stopped before applying the new values.' -ForegroundColor Red; return }
        }
        if ($fac -ne 1.0 -or $hf -ne 1.0) { $ok = Invoke-ApplyValues $xp $targets $fac $hf $hp }
        else { Write-Host '  Forests are original again.' -ForegroundColor Green }
    }
    if ($hedgeChange -and $ok) {
        if ($ho.Files.Count) {
            if ($want -eq 'enhanced' -or $want -eq 'Knicks') { if ($ho.Overall -ne 'enhanced') { Apply-Hedges $xp $ho } }
            elseif ($ho.Overall -ne 'default') { Restore-Hedges $xp $ho }
        }
        if ($overlayOn) {
            if ($overlayChange) {
                $only = $null      # $null = build all tiles (a HashSet must not go through 'if' output, it would be unrolled)
                if ($info -and (Test-HmCurrent $info.Version) -and $info.Choice -eq $want) { $only = $changed }
                $built = Build-HedgeOverlay $xp $want $wantC $only @($hf, $hp)
            } else {
                $built = New-Object 'System.Collections.Generic.HashSet[string]'; foreach ($k in $info.Tiles.Keys) { [void]$built.Add($k) }
            }
            Write-Knicks $xp $hf $hp $built $want
            Write-Host "  Tweak library: Custom Scenery\$KnickDir" -ForegroundColor Green
            if (-not (Test-Path -LiteralPath (Get-IniPath $xp))) { Warn '  scenery_packs.ini not found - start X-Plane once, then run Check & repair.' }
        } elseif ($ki.On -or (Test-ShInfo $xp)) { Remove-ShMap $xp; Remove-Knicks $xp; Write-Host '  Hedge overlay and tweak library removed.' -ForegroundColor Green }
    }
    if ($ok -and $fsChange) {
        if (Set-ForestSource $xp $gfT $wantFs) { Write-Host "  Forests from: $(Get-FsText $wantFs)" -ForegroundColor Green }
    }
    if ($ok) { Write-Host ''; Write-Host '  Done. Start X-Plane now.   [Q] Quit' -ForegroundColor Green }
}

# ---------------------------------------------------------------- [5] quick switch tweak <-> original
# Both versions of every tweaked file are kept side by side, so switching is only renaming:
#   tweak active   : file.for = tweak,     file.for.fdt_orig  = original (made at the first switch)
#   original active: file.for = original,  file.for.fdt_tweak = tweak
# The simHeaven hedges are set back / enhanced again (4 small files), the Knick library and the hedgerow
# map are switched off / on in scenery_packs.ini. X-Plane ignores the extra files.
$SideOrig = '.fdt_orig'; $SideTweak = '.fdt_tweak'; $SwitchFile = 'switched_off.json'

function Get-SwitchPath($xp) { Join-Path (Get-TweakDir $xp) $SwitchFile }
function Test-SwitchedOff($xp) { Test-Path -LiteralPath (Get-SwitchPath $xp) }
function Remove-Sides([string]$f) { foreach ($x in $SideOrig, $SideTweak) { if (Test-Path -LiteralPath ($f + $x)) { Remove-Item -LiteralPath ($f + $x) } } }
function Test-LoggedOriginal($fo, $e) { (Same $fo.Lines $e.o) -and ((-not (Has $e 'ot')) -or (Same $fo.TLines $e.ot)) }
function Move-Over([string]$from, [string]$to) { if (Test-Path -LiteralPath $to) { [IO.File]::Replace($from, $to, [NullString]::Value) } else { [IO.File]::Move($from, $to) } }

function Get-OriginalBytes($xp, [string]$f, [string]$rel, $e) {
    # the original file: from the 3D model backup (checked) or by putting the logged lines back
    if (Has $e 'mb') {
        $bp = Get-BackupPath $xp $rel
        try { $data = [FdtMesh14]::Gunzip($bp) } catch { return $null }
        if ((Has $e 'ms') -and [FdtMesh14]::Sha256($data) -ne $e.ms) { return $null }
        return ,$data
    }
    $fo = Read-For $f
    $newHead = Set-Seq $fo.Head $LineRx $e.o
    $newTail = if (Has $e 'ot') { Set-Seq $fo.Tail $TreeRx $e.ot } else { $fo.Tail }
    return ,(Join-For $fo $newHead $newTail)
}

function Set-PackEnabled($xp, [string]$folder, [bool]$on) {
    # switches one pack line on/off in scenery_packs.ini; $true if it was changed
    $ini = Read-Ini $xp
    if (-not $ini) { return $false }
    $new = @(foreach ($l in $ini.Lines) { if (Test-PackLine $l $folder) { $(if ($on) { 'SCENERY_PACK' } else { 'SCENERY_PACK_DISABLED' }) + " Custom Scenery/$folder/" } else { $l } })
    if (($new -join "`n") -eq ($ini.Lines -join "`n")) { return $false }
    Write-Ini $xp $new $ini.NL
    return $true
}

# ---------------------------------------------------------------- forests from simHeaven or Global Forests v2
# Measured in the DSF files (sim/exclude_for, November 2026):
# - Global Forests v2 cuts away the forests of all packs below it for the whole 1x1 degree tile, everywhere.
# - simHeaven X-WORLD Pro Europe-10-forests (and free X-World Europe) does the same for the whole tile.
# - X-WORLD Pro Africa, America, Asia ... -10-forests only cut away their own forest areas.
# So per continent: simHeaven above Global Forests v2 = in Europe only simHeaven forests, elsewhere simHeaven
# forests plus Global Forests v2 in the rest of the tile. "gfv2" = the simHeaven forest pack of that continent
# is switched off (logged in ForestDensityTweak/forest_source.json, Restore original switches it on again).
$FsFile = 'forest_source.json'
$FsNames = @{ 'simheaven' = 'simHeaven (OpenStreetMap)'; 'gfv2' = 'Global Forests v2 (satellite data)'; 'mixed' = 'mixed' }
$FsShort = @{ 'simheaven' = 'simHeaven'; 'gfv2' = 'Global Forests v2'; 'mixed' = 'mixed' }
function Get-FsPackName([string]$line) {
    if ($line -match '(?i)^SCENERY_PACK(?:_DISABLED)?\s+(.+?)\s*$') { return @($Matches[1].TrimEnd('/', '\') -split '[/\\]')[-1] }
    return $null
}
function Test-FsInCs([string]$line) { $line -match '(?i)^SCENERY_PACK(?:_DISABLED)?\s+Custom Scenery[/\\]' }
function Get-FsCont([string]$name) {
    # continent of a simHeaven forest pack ('Europe', 'Asia' ...) or $null
    if ($name -match '(?i)^simHeaven_X-WORLD-Pro_(.+)-10-forests$') { return $Matches[1] }
    if ($name -match '(?i)^simHeaven_X-World_(.+?)-\d+-forests$') { return $Matches[1] }
    return $null
}
function Test-FsPack([string]$name) { [bool](Get-FsCont $name) }
function Get-FsText($d) {
    # ordered table continent -> value -> short text
    $vals = @($d.Values | Select-Object -Unique)
    if ($vals.Count -eq 1) { return $FsNames[[string]$vals[0]] }
    return (@($d.Keys | ForEach-Object { "$_ $($FsShort[[string]$d[$_]])" }) -join ', ')
}
function Get-FsHint([string]$cont, [string]$v) {
    if ($v -eq 'mixed') { return 'mixed (some simHeaven forest packs above, some below Global Forests v2)' }
    if ($v -eq 'gfv2') { return 'Global Forests v2 only' }
    if ($cont -ieq 'europe') { return 'simHeaven only' }
    return 'simHeaven + Global Forests v2 in the gaps'
}
function Get-ForestSource($xp, $gf) {
    # $gf: Global Forests v2 folders in Custom Scenery the tool includes.
    # Conts: ordered continent -> 'simheaven' / 'gfv2' / 'mixed' (empty: not both there); Current: summary or $null
    $o = [pscustomobject]@{ Packs = @(); Gf = $null; Conts = [ordered]@{}; Current = $null; Off = @() }
    $p = Join-Path (Get-TweakDir $xp) $FsFile
    if (Test-Path -LiteralPath $p) { try { $o.Off = @((Get-Content -LiteralPath $p -Raw | ConvertFrom-Json).off | Where-Object { $_ }) } catch { } }
    $ini = Read-Ini $xp
    if (-not $ini -or -not @($gf).Count) { return $o }
    $gfNames = @($gf | ForEach-Object { (Split-Path -Leaf $_).ToLower() })
    for ($i = 0; $i -lt $ini.Lines.Count; $i++) {
        $name = Get-FsPackName $ini.Lines[$i]
        if (-not $name) { continue }
        $on = $ini.Lines[$i] -match '(?i)^SCENERY_PACK\s'
        if (Test-FsPack $name) { $o.Packs += [pscustomobject]@{ Name = $name; On = $on; I = $i; Cont = (Get-FsCont $name) } }
        elseif ($on -and -not $o.Gf -and $gfNames -contains $name.ToLower() -and (Test-FsInCs $ini.Lines[$i])) { $o.Gf = [pscustomobject]@{ Name = $name; I = $i } }
    }
    if (-not $o.Gf) { return $o }
    $keys = @($o.Packs | ForEach-Object { $_.Cont.ToLower() } | Select-Object -Unique | Sort-Object { $_ -ne 'europe' }, { $_ })
    foreach ($k in $keys) {
        $ps = @($o.Packs | Where-Object { $_.Cont -ieq $k })
        if (-not @($ps | Where-Object { $_.On -or ($o.Off -contains $_.Name) }).Count) { continue }
        $on = @($ps | Where-Object { $_.On })
        $wins = @($on | Where-Object { $_.I -lt $o.Gf.I }).Count
        $cont = if ($on.Count) { $on[0].Cont } else { $ps[0].Cont }
        $o.Conts[$cont] = if (-not $on.Count -or $wins -eq 0) { 'gfv2' } elseif ($wins -eq $on.Count) { 'simheaven' } else { 'mixed' }
    }
    if ($o.Conts.Count) {
        $vals = @($o.Conts.Values | Select-Object -Unique)
        $o.Current = if ($vals.Count -eq 1) { [string]$vals[0] } else { 'mixed' }
    }
    return $o
}
function Get-FsWant($fs, $want) {
    # $want: 'simheaven' / 'gfv2' (all continents), a table or $null -> ordered table for all continents of $fs
    $w = [ordered]@{}
    foreach ($c in @($fs.Conts.Keys)) {
        $v = $fs.Conts[$c]
        if ($want -is [System.Collections.IDictionary]) { foreach ($k in @($want.Keys)) { if ([string]$k -ieq $c -and $want[$k]) { $v = [string]$want[$k] } } }
        elseif ($want) { $v = [string]$want }
        $w[$c] = $v
    }
    return $w
}
function Get-FsChanges($fs, $want) {
    # -> Off (packs to switch off), On (packs to switch on), Move (Global Forests v2 has to move down).
    # Only continents whose wanted value differs from the current one are changed.
    $w = Get-FsWant $fs $want
    $off = @(); $on = @()
    foreach ($c in @($w.Keys)) {
        if ($w[$c] -eq $fs.Conts[$c]) { continue }
        $ps = @($fs.Packs | Where-Object { $_.Cont -ieq $c })
        if ($w[$c] -eq 'gfv2') { $off += @($ps | Where-Object { $_.On } | ForEach-Object { $_.Name }) }
        elseif (-not @($ps | Where-Object { $_.On }).Count) {
            # switch on what the tool switched off, else the X-WORLD Pro pack, else the free one
            $cand = @($ps | Where-Object { $fs.Off -contains $_.Name } | ForEach-Object { $_.Name })
            if (-not $cand.Count) { $cand = @($ps | Where-Object { $_.Name -match '(?i)^simHeaven_X-WORLD-Pro_' } | ForEach-Object { $_.Name }) }
            if (-not $cand.Count) { $cand = @($ps | ForEach-Object { $_.Name }) }
            $on += $cand
        }
    }
    $wl = @{}; foreach ($c in @($w.Keys)) { $wl[$c.ToLower()] = $w[$c] }
    $gi = if ($fs.Gf) { $fs.Gf.I } else { -1 }
    $enabled = @($fs.Packs | Where-Object { ($_.On -or ($on -contains $_.Name)) -and ($off -notcontains $_.Name) })
    $last = -1
    foreach ($p in $enabled) { if ($wl[$p.Cont.ToLower()] -eq 'simheaven' -and $p.I -gt $last) { $last = $p.I } }
    $move = $last -gt $gi
    if ($move) {
        # packs of Global Forests v2 continents that would end up above it are switched off
        $off += @($enabled | Where-Object { $wl[$_.Cont.ToLower()] -eq 'gfv2' -and $_.I -lt $last } | ForEach-Object { $_.Name })
    }
    return [pscustomobject]@{ Off = @($off); On = @($on); Move = $move; Want = $w }
}
function Set-ForestSource($xp, $gf, $want) {
    # $true if scenery_packs.ini was changed
    $fs = Get-ForestSource $xp $gf
    if (-not $fs.Conts.Count) { return $false }
    $ch = Get-FsChanges $fs $want
    if (-not $ch.Off.Count -and -not $ch.On.Count -and -not $ch.Move) { return $false }
    $ini = Read-Ini $xp
    $lines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($l in $ini.Lines) { $lines.Add($l) }
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $name = Get-FsPackName $lines[$i]
        if (-not $name) { continue }
        if (($ch.Off -contains $name) -and $lines[$i] -match '(?i)^SCENERY_PACK\s+(.+?)\s*$') { $lines[$i] = 'SCENERY_PACK_DISABLED ' + $Matches[1] }
        elseif (($ch.On -contains $name) -and $lines[$i] -match '(?i)^SCENERY_PACK_DISABLED\s+(.+?)\s*$') { $lines[$i] = 'SCENERY_PACK ' + $Matches[1] }
    }
    if ($ch.Move) {
        # Global Forests v2 below the last enabled simHeaven forest pack of the continents that want simHeaven
        $simc = @($ch.Want.Keys | Where-Object { $ch.Want[$_] -eq 'simheaven' } | ForEach-Object { $_.ToLower() })
        $gi = -1; $last = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $name = Get-FsPackName $lines[$i]
            if (-not $name) { continue }
            if ($name -ieq $fs.Gf.Name -and $gi -lt 0 -and (Test-FsInCs $lines[$i])) { $gi = $i }
            $c = Get-FsCont $name
            if ($c -and ($simc -contains $c.ToLower()) -and $lines[$i] -match '(?i)^SCENERY_PACK\s') { $last = $i }
        }
        if ($gi -ge 0 -and $last -gt $gi) { $g = $lines[$gi]; $lines.RemoveAt($gi); $lines.Insert($last, $g) }
    }
    $logged = @($fs.Off | Where-Object { $ch.On -notcontains $_ }) + @($ch.Off | Where-Object { $fs.Off -notcontains $_ })
    $fp = Join-Path (Get-TweakDir $xp) $FsFile
    if ($logged.Count) {
        $d = Split-Path -Parent $fp; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
        Write-Bytes $fp ($Utf8.GetBytes((@{ off = @($logged) } | ConvertTo-Json -Compress)))
    } elseif (Test-Path -LiteralPath $fp) { Remove-Item -LiteralPath $fp }
    Write-Ini $xp @($lines) $ini.NL
    TLog ("forests from: $(Get-FsText $fs.Conts) -> $(Get-FsText $ch.Want); off $(if ($ch.Off.Count) { $ch.Off -join ', ' } else { '-' }); on $(if ($ch.On.Count) { $ch.On -join ', ' } else { '-' })" + $(if ($ch.Move) { '; Global Forests v2 moved down' } else { '' }))
    return $true
}
function Undo-ForestSource($xp) {
    # Restore original: switches the simHeaven forest packs on again that the tool switched off
    $fp = Join-Path (Get-TweakDir $xp) $FsFile
    if (-not (Test-Path -LiteralPath $fp)) { return $false }
    $names = @()
    try { $names = @((Get-Content -LiteralPath $fp -Raw | ConvertFrom-Json).off | Where-Object { $_ }) } catch { }
    $ini = Read-Ini $xp
    if ($ini -and $names.Count) {
        $new = @(foreach ($l in $ini.Lines) {
            $name = Get-FsPackName $l
            if ($name -and ($names -contains $name) -and $l -match '(?i)^SCENERY_PACK_DISABLED\s+(.+?)\s*$') { 'SCENERY_PACK ' + $Matches[1] } else { $l }
        })
        Write-Ini $xp $new $ini.NL
    }
    Remove-Item -LiteralPath $fp
    TLog "forests from: simHeaven forest packs switched on again ($($names -join ', '))"
    return $true
}
function Read-ForestSource($current) {
    # $current: ordered continent -> value; -> wanted ordered table
    $want = [ordered]@{}; foreach ($c in @($current.Keys)) { $want[$c] = $current[$c] }
    $conts = @($want.Keys)
    Write-Host "  Step 4/$script:StepN  Forests from"
    Write-Host '  simHeaven: forests from OpenStreetMap - exact outlines, also parks, gardens, cemeteries,'
    Write-Host '             vineyards. Europe: only simHeaven forests in the tile, gaps where nothing is mapped.'
    Write-Host '             Other continents: simHeaven cuts away only its own forest areas, Global Forests v2'
    Write-Host '             fills the rest of the tile.'
    Write-Host '  Global Forests v2: forests from satellite data, also in remote areas, no simHeaven park and'
    Write-Host '             garden trees. The simHeaven forest pack of that continent is switched off.'
    while ($true) {
        Write-Host ''
        for ($n = 0; $n -lt $conts.Count; $n++) { Write-Host ('    [{0}] {1,-18} {2}' -f ($n + 1), $conts[$n], (Get-FsHint $conts[$n] $want[$conts[$n]])) }
        Write-Host ''
        Write-Host '    Number = switch that continent   [S] all simHeaven   [G] all Global Forests v2'
        $a = (Read-Host '  Choose (Enter = done)').Trim().ToLower()
        if ($a -eq '') { return $want }
        if ($a -eq 's') { foreach ($c in $conts) { $want[$c] = 'simheaven' } }
        elseif ($a -eq 'g') { foreach ($c in $conts) { $want[$c] = 'gfv2' } }
        elseif ($a -match '^\d+$' -and [int]$a -ge 1 -and [int]$a -le $conts.Count) {
            $c = $conts[[int]$a - 1]
            $want[$c] = $(if ($want[$c] -eq 'simheaven') { 'gfv2' } else { 'simheaven' })
        }
        else { Warn "  Please type 1-$($conts.Count), S, G or press Enter." }
    }
}


function Invoke-SwitchOff($xp, $targets) {
    # tweak -> original; $true if done
    $log = Read-Log (Get-LogPath $xp)
    $todo = @()
    foreach ($f in @(Get-Files $targets | Where-Object { $log.ContainsKey((Rel $xp $_.FullName)) })) {
        if ((Get-State (Read-For $f.FullName -Quick) $log[(Rel $xp $f.FullName)]) -eq 'tweaked') { $todo += $f } else { Remove-Sides $f.FullName }
    }
    $need = [long](($todo | Where-Object { -not (Test-Path -LiteralPath ($_.FullName + $SideOrig)) } | Measure-Object Length -Sum).Sum)
    if ($need -and (Get-Free $xp) -lt $need + $DiskMargin) { Write-Host ("  Not enough free disk space to keep both versions (needs about {0:N1} GB)." -f ($need / 1GB)) -ForegroundColor Red; return $false }
    if ($need) { Write-Host ("  First switch: keeping a copy of the original files ({0:N1} GB, only this time) ..." -f ($need / 1GB)) }
    $t0 = [DateTime]::Now; $p = New-Prog 'Switching to original' $todo.Count; $done = 0; $i = 0; $damaged = @()
    try {
        foreach ($f in $todo) {
            $i++; Step-Prog $p $i $i $todo.Count
            $full = $f.FullName; $rel = Rel $xp $full
            if (-not (Test-Path -LiteralPath ($full + $SideOrig))) {
                $data = Get-OriginalBytes $xp $full $rel $log[$rel]
                if ($null -eq $data) { $damaged += $rel; continue }   # stays tweaked; Check & repair tells more
                Write-Bytes ($full + $SideOrig) $data
            }
            Move-Over $full ($full + $SideTweak)
            Move-Over ($full + $SideOrig) $full
            $done++
        }
    } finally { End-Prog $p }
    $ho = Get-HedgeOverview $xp
    $hedges = $ho.Overall
    if ($ho.Files.Count -and $ho.Overall -eq 'enhanced') { Restore-Hedges $xp $ho }
    $packs = @(foreach ($d in $ShDir, $KnickDir) { if (Set-PackEnabled $xp $d $false) { $d } })
    $info = [ordered]@{ version = $Version; hedges = $hedges; packs = [string[]]$packs; files = $done }
    [IO.File]::WriteAllText((Get-SwitchPath $xp), ($info | ConvertTo-Json -Compress), $Utf8)
    TLog "switch: original ($done files, $($damaged.Count) damaged backups, hedges $hedges, packs off $($packs -join ' '), $(Took $t0))"
    Write-Host ("  Switched to ORIGINAL: $done forest files" + $(if ($hedges -eq 'enhanced') { ', simHeaven hedges default' } else { '' }) + $(if ($packs.Count) { ', Knicks off' } else { '' }) + "   ($(Took $t0))") -ForegroundColor Green
    if ($damaged.Count) { Warn "  $($damaged.Count) files stay tweaked (their 3D model backup is missing or damaged) - see Check & repair." }
    return $true
}

function Invoke-SwitchOn($xp, $targets, [switch]$Quiet) {
    # original -> tweak; $true if done
    $info = $null
    try { $info = [IO.File]::ReadAllText((Get-SwitchPath $xp), $Utf8) | ConvertFrom-Json } catch { }
    $log = Read-Log (Get-LogPath $xp)
    $t0 = [DateTime]::Now; $done = 0; $stale = 0; $i = 0
    $files = @(Get-Files $targets | Where-Object { $log.ContainsKey((Rel $xp $_.FullName)) })
    $p = New-Prog 'Switching to tweak' $files.Count
    try {
        foreach ($f in $files) {
            $i++; Step-Prog $p $i $i $files.Count
            $full = $f.FullName
            if (-not (Test-Path -LiteralPath ($full + $SideTweak))) { continue }
            if (Test-LoggedOriginal (Read-For $full -Quick) $log[(Rel $xp $full)]) {
                Move-Over $full ($full + $SideOrig)
                Move-Over ($full + $SideTweak) $full
                $done++
            } else { Remove-Item -LiteralPath ($full + $SideTweak); $stale++ }   # updated meanwhile -> tweak it again
        }
    } finally { End-Prog $p }
    if ($info -and $info.hedges -eq 'enhanced') {
        $ho = Get-HedgeOverview $xp
        if ($ho.Files.Count -and $ho.Overall -ne 'enhanced') { Apply-Hedges $xp $ho }
    }
    if ($info -and $info.packs) { foreach ($d in @($info.packs)) { [void](Set-PackEnabled $xp $d $true) } }
    Remove-Item -LiteralPath (Get-SwitchPath $xp)
    TLog "switch: tweak ($done files, $stale updated meanwhile, $(Took $t0))"
    if (-not $Quiet -or $stale) { Write-Host "  Switched to TWEAK: $done forest files   ($(Took $t0))" -ForegroundColor Green }
    if ($stale) { Warn "  $stale files were updated by X-Plane or Global Forests meanwhile - run Choose settings to tweak them again." }
    return $true
}

function Repair-Sides($xp, $targets) {
    # after an interrupted switch: puts every file back into the tweak state, drops outdated copies
    $log = Read-Log (Get-LogPath $xp); $fixed = 0
    foreach ($t in $targets) {
        foreach ($s in @(Get-ChildItem -LiteralPath $t -Recurse -File | Where-Object { $_.Name.EndsWith($SideOrig) -or $_.Name.EndsWith($SideTweak) })) {
            $full = $s.FullName
            if (-not (Test-Path -LiteralPath $full)) { continue }          # handled together with its partner
            $base = if ($full.EndsWith($SideOrig)) { $full.Substring(0, $full.Length - $SideOrig.Length) } else { $full.Substring(0, $full.Length - $SideTweak.Length) }
            $e = $log[(Rel $xp $base)]
            if (-not (Test-Path -LiteralPath $base)) {
                $src = if (Test-Path -LiteralPath ($base + $SideTweak)) { $base + $SideTweak } else { $full }
                Move-Over $src $base; $fixed++; continue
            }
            if (-not $e) { Remove-Sides $base; $fixed++; continue }
            if ((Test-Path -LiteralPath ($base + $SideTweak)) -and (Test-LoggedOriginal (Read-For $base -Quick) $e)) {
                Move-Over $base ($base + $SideOrig); Move-Over ($base + $SideTweak) $base; $fixed++
            } elseif ((Get-State (Read-For $base -Quick) $e) -ne 'tweaked') { Remove-Sides $base; $fixed++ }
            elseif (Test-Path -LiteralPath ($base + $SideTweak)) { Remove-Item -LiteralPath ($base + $SideTweak); $fixed++ }
        }
    }
    return $fixed
}

# ---------------------------------------------------------------- profiles (1.7.1)
# Saved settings in <X-Plane>\ForestDensityTweak\profiles.json (made in the window; the console version only loads
# them). Templates 'VFR low' and 'Airliner' are used when the file has no changed version of them.
$ProfileTemplates = @(
    [ordered]@{ name = 'VFR low'; template = 'vfr'; density = 0.7; height = 0.7; hedges = $true; countries = 'all'; towns = $false; forests = [ordered]@{} },
    [ordered]@{ name = 'Airliner'; template = 'airliner'; density = 0.8; height = 1.0; hedges = $false; countries = 'all'; towns = $false; forests = [ordered]@{} })
function Get-Profiles($xp) {
    $file = @()
    $p = Join-Path (Get-TweakDir $xp) 'profiles.json'
    try {
        if (Test-Path -LiteralPath $p) {
            $j = [IO.File]::ReadAllText($p) | ConvertFrom-Json
            foreach ($o in @($j.profiles)) {
                if (-not $o -or -not $o.name -or [double]$o.density -le 0 -or [double]$o.height -le 0) { continue }
                $fo = [ordered]@{}
                if ($o.forests) { foreach ($pr in $o.forests.PSObject.Properties) { if ([string]$pr.Value -in @('simheaven', 'gfv2')) { $fo[[string]$pr.Name] = [string]$pr.Value } } }
                if ($o.countries -is [string]) { $c = 'all' } else { $c = [string[]]@(@($o.countries) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                $t = [string]$o.template; if ($t -notin @('vfr', 'airliner')) { $t = '' }
                $file += [ordered]@{ name = ([string]$o.name).Trim(); template = $t; density = [double]$o.density; height = [double]$o.height
                                     hedges = [bool]$o.hedges; countries = $c; towns = [bool]$o.towns; forests = $fo }
            }
        }
    } catch { Warn "  profiles.json could not be read: $($_.Exception.Message)" }
    $out = New-Object System.Collections.ArrayList
    foreach ($t in $ProfileTemplates) { $f = @($file | Where-Object { $_.template -eq $t.template }) | Select-Object -First 1; [void]$out.Add($(if ($f) { $f } else { $t })) }
    foreach ($f in $file) { if (-not $f.template) { [void]$out.Add($f) } }
    return , $out
}
function ConvertTo-ProfilePreset($xp, $f) {
    # profile -> preset of Invoke-ChooseSettings (same tokens as the window: country keys, 'x<key>' = official maps left out)
    $mk = @(foreach ($h in $HmFiles) { if (Get-HmFile $h[1]) { $HmFileCountry[$h[0]] } }) | Sort-Object -Unique
    $pk = @(); if ((Get-HmDetect $xp).Pro.Count) { $pk = @((Get-ProCountries $xp) | ForEach-Object { $_[0] }) }
    $c = @()
    if ($f.hedges) {
        foreach ($k in @(@($mk) + @($pk) | Sort-Object -Unique)) {
            $sel = $f.countries -is [string] -or @($f.countries) -contains $k
            if ($sel) { $c += $k } elseif (@($mk) -contains $k) { $c += "x$k" }
        }
        if ($f.towns -and (Get-HmFile 'hedgerow_map_gb.dat')) { $c += 'towns' }
    }
    $fs = $null; if ($f.forests.Count) { $fs = $f.forests }
    @{ Fac = [double]$f.density; H = [double]$f.height; Hedges = $(if ($f.hedges) { 'Knicks' } else { 'default' }); Countries = @($c); ForestSrc = $fs }
}
function Get-ProfileText($f) {
    $dn = @{ 1.0 = 'as X-Plane'; 0.8 = 'Natural'; 0.7 = 'Dense'; 0.6 = 'Very dense' }; $hn = @{ 1.0 = 'original height'; 0.8 = '20 % smaller'; 0.7 = '30 % smaller'; 0.6 = '40 % smaller' }
    $a = @($(if ($dn.ContainsKey($f.density)) { $dn[$f.density] } else { "density $($f.density.ToString([Globalization.CultureInfo]::InvariantCulture))" }))
    $a += $(if ($hn.ContainsKey($f.height)) { $hn[$f.height] } else { "height $($f.height.ToString([Globalization.CultureInfo]::InvariantCulture))" })
    $a += $(if (-not $f.hedges) { 'no hedges' } elseif ($f.countries -is [string]) { 'hedges: all countries' } elseif (@($f.countries).Count) { "hedges: $(@($f.countries) -join ', ')" } else { 'hedges: no country' })
    if ($f.forests.Count) { $a += 'own forest sources' }
    $a -join ', '
}
function Invoke-ProfileMenu($xp, $targets) {
    $l = Get-Profiles $xp
    Write-Host ''
    Write-Host '  Profiles (saved in the window, file ForestDensityTweak\profiles.json):'
    for ($i = 0; $i -lt $l.Count; $i++) { Write-Host ("  [{0}] {1,-18} {2}" -f ($i + 1), $l[$i].name, (Get-ProfileText $l[$i])) }
    $a = (Read-Host '  Load which profile? (number, Enter = back)').Trim()
    $n = 0
    if (-not [int]::TryParse($a, [ref]$n) -or $n -lt 1 -or $n -gt $l.Count) { return }
    Write-Host "  Profile: $($l[$n - 1].name)"
    Invoke-ChooseSettings $xp $targets -Preset (ConvertTo-ProfilePreset $xp $l[$n - 1])
}

function Invoke-SwitchMenu($xp, $targets) {
    if (Test-Blocked) { return }
    if (Test-SwitchedOff $xp) {
        if (Ask-Yes '  Switch back to your tweak? [Y/n]') { [void](Invoke-SwitchOn $xp $targets); Write-Host '  Done! You can start X-Plane now.' -ForegroundColor Green }
        return
    }
    $st = Get-ForestState $xp $targets
    if (-not $st.N -and -not (Get-KnickInfo $xp).On) { Write-Host '  Nothing is tweaked - nothing to switch.'; return }
    Write-Host '  Switches to the original forests (and hedges/Knicks) without losing your tweak.'
    Write-Host '  [5] again switches back in a few seconds. The first time a copy of the originals is kept.'
    if (Ask-Yes '  Switch to original now? [Y/n]') { if (Invoke-SwitchOff $xp $targets) { Write-Host '  Done! You can start X-Plane now.' -ForegroundColor Green } }
}

function Confirm-TweakActive($xp, $targets) {
    # Choose settings, Restore and Check & repair work on the tweak: switch back first if needed
    if (Test-SwitchedOff $xp) { Write-Host '  The tweak is switched off - switching back first ...'; [void](Invoke-SwitchOn $xp $targets -Quiet) }
}

# ---------------------------------------------------------------- [2] restore, [3] status, [4] check & repair
function Invoke-RestoreAll($xp, $targets) {
    if (Test-Blocked) { return }
    Confirm-TweakActive $xp $targets
    if (-not (Ask-Yes '  Restore the original forests and hedges? [Y/n]')) { Write-Host '  Cancelled - nothing was changed.'; return }
    $ok = Invoke-Restore $xp $targets
    $ho = Get-HedgeOverview $xp
    if ($ho.Files.Count -and $ho.Overall -ne 'default') { Restore-Hedges $xp $ho }
    if ((Get-KnickInfo $xp).On -or (Test-ShInfo $xp)) { Remove-ShMap $xp; Remove-Knicks $xp; Write-Host '  Knicks removed.' -ForegroundColor Green }
    if (Undo-ForestSource $xp) { Write-Host '  simHeaven forest packs switched on again.' -ForegroundColor Green }
    if ($ok) { Write-Host ''; Write-Host '  Done! You can start X-Plane now. Type Q and press Enter to close this window.' -ForegroundColor Green }
}

function Show-Status($xp, $targets) {
    if (Test-SwitchedOff $xp) {
        Write-Host ''
        Write-Host '  Switched to ORIGINAL with [5]: forests, hedges and Knicks are original right now.' -ForegroundColor Cyan
        Write-Host '  Your tweak is kept next to the files - [5] switches back in a few seconds.'
        return
    }
    $st = $script:StCache
    if (-not $st) { $st = Get-ForestState $xp $targets; $script:StCache = $st }
    $ho = Get-HedgeOverview $xp
    Write-Host ''
    Write-Host "  Forest files checked : $($st.Files)"
    Write-Host "  Tweaked              : $($st.N)" -ForegroundColor Green -NoNewline
    if ($st.N) { Write-Host "   ($(Format-Forest $st.X $st.H $st.HP))" -ForegroundColor Green } else { Write-Host '' }
    Write-Host ("  Original (tweakable) : $($st.NOrig)" + $(if ($st.N -and $st.NOrig) { '   -> run Choose settings to tweak them' } else { '' }))
    Write-Host "  Grass/shrubs (kept)  : $($st.NSkip)"
    if ($st.NOld) { Warn "  From an older version: $($st.NOld) files -> run Choose settings once for the latest improvements" }
    Write-Host "  simHeaven hedges     : $(Get-HedgeStatusText $ho)"
    $det = Get-HmDetect $xp
    $dl = @()
    if ($det.Pro.Count) { $dl += "X-WORLD Pro ($($det.Pro -join ', '))" }
    if ($det.Free.Count) { $dl += "X-World free ($($det.Free -join ', '))" }
    Write-Host ('  simHeaven            : ' + $(if ($dl.Count) { $dl -join ', ' } else { 'not found' }))
    foreach ($l in (Get-HmSourceReport $xp)) { Write-Host "                         $l" }
    if ($det.Both.Count) { Warn "  Free X-World and X-WORLD Pro are both on for $($det.Both -join ', ') - Choose settings can turn the free packs off" }
    if ($det.ProOff.Count) { Write-Host "                         X-WORLD Pro hedges ($($det.ProOff -join ', ')): the pack is off in X-Plane, the tool still builds its hedges from it" }
    $fs = Get-ForestSource $xp @($targets | Where-Object { (Rel $xp $_) -match '^Custom Scenery' })
    if ($fs.Conts.Count) {
        Write-Host ("  Forests from         : " + (@($fs.Conts.Keys | ForEach-Object { "$_ $($FsShort[[string]$fs.Conts[$_]])" }) -join ', '))
        Write-Host '                         Europe: only one of them per tile. Other continents: simHeaven cuts away only'
        Write-Host '                         its own forest areas. Change it in Choose settings.'
    }
    foreach ($g in @(Get-GfOutside $xp)) {
        Write-Host "  Global Forests v2    : $g (outside Custom Scenery, listed in scenery_packs.ini)"
        Write-Host '                         found, but not tweaked and not moved by the tool'
    }
    if ((Get-KnickInfo $xp).On) {
        Write-Host "  Hedges               : $($ChoiceNames[(Get-HedgeChoice $xp $ho.Overall)])"
        $info = Get-HmInfo $xp
        if ($info) {
            $names = if ($info.Countries -contains 'all') { 'all' } else { (@($CountryTable | Where-Object { $info.Countries -contains $_[0] } | ForEach-Object { $_[1] }) -join ', ') }
            Write-Host ("  Hedge overlay        : $($info.Tiles.Count) tiles (Custom Scenery/$ShDir)" + $(if ($names) { ", X-WORLD Pro: $names" } else { '' }))
            Write-Host '                         official hedge maps: see DATA_LICENSES.txt'
        }
        $hint = Get-HedgeHint $xp
        if ($hint) { Warn "                         $hint" }
    }
    $other = @(Get-OtherForestAddons $xp)
    if ($other.Count) {
        Write-Host ''
        Warn '  Other scenery that may bring its own forests (not changed by this tool):'
        foreach ($o in ($other | Select-Object -First 8)) { Warn "    $o" }
        Warn '  Where it covers an area, its forests are shown instead of the tweaked ones.'
    }
    Write-Host ''
    Write-Host '  The visible effect is limited by the vegetation slider in X-Plane and by the forest data of'
    Write-Host '  the scenery: where the scenery has no forest areas, no trees are added.'
}

function Repair-Hedges($xp) {
    # rebuilds hedge tiles that are missing (interrupted build) or whose simHeaven source changed, rewrites
    # the tweak library and fixes scenery_packs.ini
    $ki = Get-KnickInfo $xp
    if ($ki.On) {
        # rebuild overlay tiles whose simHeaven source changed, rewrite the tweak library, fix scenery_packs.ini
        $info = Get-HmInfo $xp
        $choice = Get-HedgeChoice $xp $null
        $built = New-Object 'System.Collections.Generic.HashSet[string]'
        if ($info) {
            foreach ($t in $info.Tiles.Keys) { [void]$built.Add($t) }
            $ch = $null
            if ((Test-HmCurrent $info.Version)) { $ch = Get-HmChanged $xp }
            if ($null -eq $ch -or $ch.Count -or $info.Incomplete) {
                $what = if ($null -eq $ch) { 'all tiles out of date' } elseif ($ch.Count) { "$($ch.Count) tiles out of date" } else { '' }
                if ($info.Incomplete -and $null -ne $ch) { $what = $(if ($what) { "$what, " } else { '' }) + 'interrupted build' }
                Write-Host "  Hedge overlay                  : $what - building again"
                $built = Build-HedgeOverlay $xp $choice $info.Countries $ch @($ki.H, $ki.HP)
            }
            [void](Set-ShIniPlace $xp)
            Write-Host '  Hedge overlay                  : checked, listed above simHeaven'
        }
        Write-Knicks $xp $ki.H $ki.HP $built $choice
        Write-Host '  Tweak library                  : checked, listed above the simHeaven libraries'
    }
}

function Invoke-CheckRepair($xp, $targets) {
    if (Test-Blocked) { return }
    Confirm-TweakActive $xp $targets
    Write-Host '  Checking backups and log ...'
    $t0 = [DateTime]::Now
    $logPath = Get-LogPath $xp
    $log = Read-Log $logPath
    $tmp = Remove-TempFiles $xp $targets
    $sides = Repair-Sides $xp $targets
    $roots = @($targets | ForEach-Object { (Rel $xp $_) + $Sep })
    $gone = 0; $reset = 0; $bad = 0; $okGz = 0; $badFiles = @()
    $items = @($log.Keys | Where-Object { $k = $_; @($roots | Where-Object { $k.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count })
    $p = New-Prog 'Checking' $items.Count; $i = 0
    foreach ($rel in $items) {
        $i++; Step-Prog $p $i $i $items.Count
        $e = $log[$rel]; $f = Join-Path $xp $rel; $bp = Get-BackupPath $xp $rel
        if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
            $gone++; $log.Remove($rel); if (Test-Path -LiteralPath $bp) { Remove-Item -LiteralPath $bp }; continue
        }
        if ((Get-State (Read-For $f -Quick) $e) -ne 'tweaked') {
            $reset++; $log.Remove($rel); if (Test-Path -LiteralPath $bp) { Remove-Item -LiteralPath $bp }; continue   # reset by an update
        }
        if (Has $e 'mb') {
            $good = $false
            try {
                if (Test-Path -LiteralPath $bp) {
                    if (Has $e 'ms') { $good = ([FdtMesh14]::Sha256Gz($bp) -eq $e.ms) }
                    else { [void][FdtMesh14]::Gunzip($bp); $good = $true }      # 1.3 backup without checksum: test it reads to the end
                }
            } catch { $good = $false }
            if ($good) { $okGz++ } else { $bad++; $badFiles += $rel }
        }
    }
    End-Prog $p
    # backups that belong to no tweaked file
    $orphans = 0; $bk = Get-BackupRoot $xp
    if (Test-Path -LiteralPath $bk) {
        $bkFull = (Get-Item -LiteralPath $bk).FullName.TrimEnd('\', '/')
        foreach ($g in @(Get-ChildItem -LiteralPath $bk -Recurse -File)) {
            $r = $g.FullName.Substring($bkFull.Length).TrimStart('\', '/')
            if ($r.EndsWith('.gz')) { $r = $r.Substring(0, $r.Length - 3) }
            $e = $log[$r]
            if (-not (Has $e 'mb')) { Remove-Item -LiteralPath $g.FullName; $orphans++ }
        }
    }
    $empty = Remove-EmptyDirs $bk
    Write-Log $logPath $log.Values
    # hedges log
    $hl = Read-Log (Get-HedgeLogPath $xp)
    $hgone = @($hl.Keys | Where-Object { -not (Test-Path -LiteralPath (Join-Path $xp $_) -PathType Leaf) })
    foreach ($k in $hgone) { $hl.Remove($k) }
    if (Test-Path -LiteralPath (Get-HedgeLogPath $xp)) { Write-Log (Get-HedgeLogPath $xp) $hl.Values }
    Write-Host ''
    Write-Host "  3D model backups OK            : $okGz" -ForegroundColor Green
    Write-Host ("  Log lines of reset files       : $reset removed" + $(if ($reset) { '  (run Choose settings to tweak them again)' } else { '' }))
    Write-Host "  Log lines of missing files     : $($gone + $hgone.Count) removed"
    Write-Host "  Unused backups / temp files    : $orphans / $tmp removed"
    Write-Host "  Empty backup folders           : $empty removed"
    if ($sides) { Write-Host "  Quick switch copies            : $sides fixed or removed" }
    Repair-Hedges $xp
    TLog "check: ok $okGz, reset $reset, gone $gone, orphans $orphans, tmp $tmp, empty dirs $empty, bad $bad ($(Took $t0))"
    if ($bad) {
        Write-Host ''
        Write-Host "  $bad backups are missing or damaged. These files stay tweaked (safe), but can't be" -ForegroundColor Red
        Write-Host '  restored exactly. Run the X-Plane installer (Update) or reinstall Global Forests v2,' -ForegroundColor Red
        Write-Host "  then run Check & repair again. First file: $($badFiles[0])" -ForegroundColor Red
        foreach ($r in $badFiles) { TLog "check: damaged backup $r" }
    } else { Write-Host '  Everything is fine.' -ForegroundColor Green }
}

# ---------------------------------------------------------------- main
if ($FdtLib) { return }      # loaded by the window (XP12_ForestTweak_Gui.ps1): functions only
$upd = Start-UpdateCheck
$t0Main = [DateTime]::Now
try {
    Write-Host ''
    Write-Host "  XP12 Forest Tweak $Version - Windows" -ForegroundColor Cyan
    Write-Host '  ------------------------------------------------------------'
    $xp = (Get-Item -LiteralPath (Find-XPlane @args)).FullName.TrimEnd('\', '/')
    $script:ToolLog = Join-Path (Get-TweakDir $xp) 'tool.log'
    $ver = Get-XPVersion $xp
    Write-Host ("  X-Plane : $xp" + $(if ($ver[1]) { "   ($($ver[1]))" } else { '' }))
    $gf = @(Find-GFv2 $xp)
    $targets = @(Get-Targets $xp $gf)
    TLog "start $Version (Windows, PowerShell $($PSVersionTable.PSVersion)), X-Plane $($ver[1]) at $xp, folders: $((@($targets | ForEach-Object { Rel $xp $_ })) -join ', ')"
    if ($script:FdtBinNote) { TLog $script:FdtBinNote }
    Write-Host "  Folders : $((@($targets | ForEach-Object { Rel $xp $_ })) -join ', ')"
    if (Test-XPRunning) { Warn '  X-Plane is running - please quit it before changing anything.' }
    foreach ($l in (Get-HmSourceReport $xp)) { TLog "simHeaven: $l" }
    $st = Get-ForestState $xp $targets
    $script:StCache = $st      # reused by Choose settings and Status until a menu action changes files
    $ho = Get-HedgeOverview $xp
    if (Test-SwitchedOff $xp) { Write-Host '  Status  : switched to ORIGINAL - your tweak is kept, [5] switches back' -ForegroundColor Cyan }
    else {
        Write-Host "  Status  : $(Get-StatusLine $st $(if ($ho.Overall -or (Get-KnickInfo $xp).On) { Get-HedgeChoice $xp $ho.Overall } else { $null }))"
        $det = Get-HmDetect $xp
        $dl = @()
        if ($det.Pro.Count) { $dl += "X-WORLD Pro ($($det.Pro -join ', '))" }
        if ($det.Free.Count) { $dl += "X-World free ($($det.Free -join ', '))" }
        if ($dl.Count) { Write-Host "  simHeaven: $($dl -join ', ')" }
        $hint = Get-HedgeHint $xp
        if ($hint) { Warn "  Hedges  : $hint" }
    }
    Show-EnvHints $xp $targets $gf $ver[0] $ver[1]
    if ($upd) {
        try {
            $wait = [Math]::Max(0, 3000 - [int]([DateTime]::Now - $t0Main).TotalMilliseconds)
            if ($upd.Wait($wait)) {
                $tag = ($upd.Result | ConvertFrom-Json).tag_name
                if ($tag -and (Get-VTuple $tag) -gt (Get-VTuple $Version)) {
                    Write-Host "  Update  : version $($tag.TrimStart('v', 'V')) is available - github.com/$Repo/releases" -ForegroundColor Cyan
                    if ((Read-Host '  Open the download page in your browser? [y/N]').Trim() -match '^[yYjJ]') {
                        try { Start-Process "https://github.com/$Repo/releases/latest" } catch { }
                    }
                }
            }
        } catch { }
    }
    Invoke-StartOffers $xp $targets $st
    while ($true) {
        Write-Host ''
        $sw = if (Test-SwitchedOff $xp) { '[5] Switch back to tweak' } else { '[5] Switch to original' }
        Write-Host '  [0] Recommended setup   [1] Choose settings   [2] Restore original   [3] Status'
        Write-Host "  [4] Check & repair   $sw   [6] Profiles   [Q] Quit"
        $menuKey = (Read-Host '  Choice').Trim()
        switch -Regex ($menuKey) {
            '^0$'    { Invoke-ChooseSettings $xp $targets -Quick }
            '^1$'    { Invoke-ChooseSettings $xp $targets }
            '^2$'    { Invoke-RestoreAll $xp $targets }
            '^3$'    { Show-Status $xp $targets }
            '^4$'    { Invoke-CheckRepair $xp $targets }
            '^5$'    { Invoke-SwitchMenu $xp $targets }
            '^6$'    { Invoke-ProfileMenu $xp $targets }
            '^[qQ]$' { return }
        }
        if ($menuKey -match '^[012456]$') { $script:StCache = $null }      # files may have changed: read the state again next time
    }
} catch {
    Write-Host ''
    Write-Host "  ERROR: $($_.Exception.Message)" -ForegroundColor Red
    TLog "ERROR: $($_.Exception.Message)"
    exit 1          # the .bat keeps the window open only after an error
}
