# YOKOZE Atlas 2026 / MORIGAWA: 横瀬の札所はどこに建つ？ データ生成スクリプト v0.2.0
#
# 入力（data/raw/）
#   ksj_L03-b-21/L03-b-21_{5339,5439}-jgd2011_GML.zip   国土数値情報 土地利用細分メッシュ 2021年度（JGD2011, CC BY 4.0）
#   ksj_L03-b-76/L03-b-76_{5339,5439}_GML.zip           国土数値情報 土地利用細分メッシュ 1976年度（旧日本測地系, 商用可）
#   wikidata/wikidata_yokoze_temples_shrines_raw.json   Wikidata SPARQL 結果（CC0）
#   yokozeatlas/*.geojson                               YOKOZE Atlas 2026 の流域界・町境界（CC0）
#
# 出力（data/）
#   YOKOZEatlas2026_morigawa_landuse100m_{2021,1976}_v0.2.0.geojson   町境界3kmバッファ内の土地利用（共通7分類）
#   YOKOZEatlas2026_morigawa_temples_v0.2.0.geojson / .csv            寺社ポイント＋年度別の周辺土地利用
#   YOKOZEatlas2026_morigawa_temples_summary_v0.2.0.json              年度別の平均と比較用の基準値
#
# 両年度の分類を比べられるよう、共通7分類にまとめる（括弧内は元のコード）
#   rice 田（2021: 0100 / 1976: 1）
#   farm 畑・果樹園など（0200 / 2 畑, 3 果樹園, 4 その他の樹木畑＝桑畑・茶畑など）
#   forest 森林（0500 / 5）
#   waste 荒地（0600 / 6）※採鉱地を含む
#   built 建物用地（0700 / 7 建物用地A, 8 建物用地B）
#   water 河川・湖沼（1100, 1400, 1500 / B, C, D, E, F）
#   other 道路・鉄道・その他の用地（0901, 0902, 1000, 1600 / 9, A）
#
# 1976年度版は旧日本測地系（Tokyo Datum）のメッシュなので、国土地理院の近似式で JGD に変換して重ねる。
#
# 実行: powershell -ExecutionPolicy Bypass -File scripts/build_data.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent

$cs = @'
using System;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Linq;
using System.Collections.Generic;
using System.Globalization;
using System.Web.Script.Serialization;

public class Poly
{
    public List<double[][]> Rings = new List<double[][]>();
    public double MinX = 999, MinY = 999, MaxX = -999, MaxY = -999;
    public bool Contains(double x, double y)
    {
        if (x < MinX || x > MaxX || y < MinY || y > MaxY) return false;
        bool inside = false;
        foreach (var r in Rings)
            for (int i = 0, j = r.Length - 1; i < r.Length; j = i++)
            {
                double xi = r[i][0], yi = r[i][1], xj = r[j][0], yj = r[j][1];
                if (((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / (yj - yi) + xi)) inside = !inside;
            }
        return inside;
    }
}

public class Grid
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;
    const double DLAT = 3.0 / 3600.0, DLON = 4.5 / 3600.0;   // 100mメッシュ（3秒 × 4.5秒）

    public string Year;
    public bool Tokyo;                                        // 旧日本測地系なら true
    public Dictionary<long, string> Cells = new Dictionary<long, string>();   // key → 共通分類
    public Grid(string year, bool tokyo) { Year = year; Tokyo = tokyo; }

    static readonly Dictionary<string, string> MAP2021 = new Dictionary<string, string> {
        {"0100","rice"},{"0200","farm"},{"0500","forest"},{"0600","waste"},{"0700","built"},
        {"1100","water"},{"1400","water"},{"1500","water"},{"0901","other"},{"0902","other"},{"1000","other"},{"1600","other"}
    };
    static readonly Dictionary<string, string> MAP1976 = new Dictionary<string, string> {
        {"1","rice"},{"2","farm"},{"3","farm"},{"4","farm"},{"5","forest"},{"6","waste"},{"7","built"},{"8","built"},
        {"9","other"},{"A","other"},{"B","water"},{"C","water"},{"D","water"},{"E","water"},{"F","water"}
    };

    // 旧日本測地系 ⇔ JGD の近似変換（国土地理院の簡易式, 精度は数m〜十数m）
    public static void TokyoToJgd(double lon, double lat, out double jlon, out double jlat)
    {
        jlat = lat - 0.00010695 * lat + 0.000017464 * lon + 0.0046017;
        jlon = lon - 0.000046038 * lat - 0.000083043 * lon + 0.010040;
    }
    public static void JgdToTokyo(double lon, double lat, out double tlon, out double tlat)
    {
        tlon = lon; tlat = lat;
        for (int i = 0; i < 4; i++)   // 逆変換は反復で求める
        {
            double jl, jt; TokyoToJgd(tlon, tlat, out jl, out jt);
            tlon += lon - jl; tlat += lat - jt;
        }
    }
    void ToJgd(double lon, double lat, out double x, out double y) { if (Tokyo) TokyoToJgd(lon, lat, out x, out y); else { x = lon; y = lat; } }
    void FromJgd(double lon, double lat, out double x, out double y) { if (Tokyo) JgdToTokyo(lon, lat, out x, out y); else { x = lon; y = lat; } }

    static void MeshToRC(string m, out int row, out int col)
    {
        int p = int.Parse(m.Substring(0, 2)), u = int.Parse(m.Substring(2, 2));
        int q = m[4] - '0', v = m[5] - '0', r = m[6] - '0', w = m[7] - '0', s = m[8] - '0', x = m[9] - '0';
        row = ((p * 8 + q) * 10 + r) * 10 + s;
        col = ((u * 8 + v) * 10 + w) * 10 + x;
    }
    static long Key(int row, int col) { return (long)row * 1000000L + col; }
    static double CLat(int row) { return (row + 0.5) * DLAT; }
    static double CLon(int col) { return 100.0 + (col + 0.5) * DLON; }
    static double MLat(double lat) { double f = lat * Math.PI / 180; return 111132.92 - 559.82 * Math.Cos(2 * f) + 1.175 * Math.Cos(4 * f); }
    static double MLon(double lat) { double f = lat * Math.PI / 180; return 111412.84 * Math.Cos(f) - 93.5 * Math.Cos(3 * f); }
    static double Dist(double lon1, double lat1, double lon2, double lat2)
    {
        double ml = MLat((lat1 + lat2) / 2), mo = MLon((lat1 + lat2) / 2);
        double dy = (lat2 - lat1) * ml, dx = (lon2 - lon1) * mo;
        return Math.Sqrt(dx * dx + dy * dy);
    }

    // bbox は JGD で指定（旧日本測地系のメッシュも少し広めに読む）
    public int LoadZip(string zipPath, string tmpDir, double minLon, double minLat, double maxLon, double maxLat)
    {
        Directory.CreateDirectory(tmpDir);
        string dbf = null;
        using (var z = ZipFile.OpenRead(zipPath))
            foreach (var e in z.Entries)
                if (e.FullName.EndsWith(".dbf", StringComparison.OrdinalIgnoreCase))
                {
                    dbf = Path.Combine(tmpDir, Year + "_" + Path.GetFileName(e.FullName));
                    e.ExtractToFile(dbf, true);
                }
        if (dbf == null) throw new Exception("dbf not found in " + zipPath);
        var map = Year == "1976" ? MAP1976 : MAP2021;
        int added = 0;
        using (var fs = File.OpenRead(dbf))
        using (var br = new BinaryReader(fs))
        {
            var h = br.ReadBytes(32);
            int n = BitConverter.ToInt32(h, 4), hl = BitConverter.ToInt16(h, 8), rl = BitConverter.ToInt16(h, 10);
            int codeLen = rl - 11;                                // L03b_001(10桁) の後ろが土地利用種別
            if (Year == "2021") codeLen = 4;                      // 2021年度は撮影日(8桁)が続く
            fs.Position = hl;
            for (int i = 0; i < n; i++)
            {
                var r = br.ReadBytes(rl);
                if (r.Length < rl || r[0] == 0x2A) continue;
                string mesh = Encoding.ASCII.GetString(r, 1, 10);
                string code = Encoding.ASCII.GetString(r, 11, codeLen).Trim();
                int row, col; MeshToRC(mesh, out row, out col);
                double x, y; ToJgd(CLon(col), CLat(row), out x, out y);
                if (x < minLon || x > maxLon || y < minLat || y > maxLat) continue;
                string cls;
                if (!map.TryGetValue(code, out cls)) continue;   // 解析範囲外など
                Cells[Key(row, col)] = cls; added++;
            }
        }
        return added;
    }

    // JGD の地点から半径 r[m] 以内（セル中心で判定）の分類ごとの数
    public Dictionary<string, int> Around(double jlon, double jlat, double r)
    {
        double lon, lat; FromJgd(jlon, jlat, out lon, out lat);
        var res = new Dictionary<string, int>();
        int row0 = (int)Math.Floor(lat / DLAT), col0 = (int)Math.Floor((lon - 100.0) / DLON);
        int dr = (int)Math.Ceiling(r / (DLAT * MLat(lat))) + 1, dc = (int)Math.Ceiling(r / (DLON * MLon(lat))) + 1;
        for (int a = row0 - dr; a <= row0 + dr; a++)
            for (int b = col0 - dc; b <= col0 + dc; b++)
            {
                string c;
                if (!Cells.TryGetValue(Key(a, b), out c)) continue;
                if (Dist(lon, lat, CLon(b), CLat(a)) > r) continue;
                int k; res.TryGetValue(c, out k); res[c] = k + 1;
            }
        return res;
    }

    public static double Pct(Dictionary<string, int> d, params string[] cls)
    {
        int tot = d.Values.Sum(); if (tot == 0) return 0;
        int s = 0; foreach (var c in cls) { int v; if (d.TryGetValue(c, out v)) s += v; }
        return Math.Round(100.0 * s / tot, 1);
    }

    static double R6(double v) { return Math.Round(v, 6); }

    public int WriteLanduse(string outPath, Poly clip)
    {
        var sb = new StringBuilder();
        sb.Append("{\"type\":\"FeatureCollection\",\"name\":\"YOKOZEatlas2026_morigawa_landuse100m_" + Year + "\",\"features\":[\n");
        int n = 0;
        foreach (var kv in Cells.OrderBy(k => k.Key))
        {
            int row = (int)(kv.Key / 1000000L), col = (int)(kv.Key % 1000000L);
            double cx, cy; ToJgd(CLon(col), CLat(row), out cx, out cy);
            if (!clip.Contains(cx, cy)) continue;
            double y0 = row * DLAT, x0 = 100.0 + col * DLON, y1 = y0 + DLAT, x1 = x0 + DLON;
            double ax, ay, bx, by, ccx, ccy, dx, dy;
            ToJgd(x0, y0, out ax, out ay); ToJgd(x1, y0, out bx, out by); ToJgd(x1, y1, out ccx, out ccy); ToJgd(x0, y1, out dx, out dy);
            if (n > 0) sb.Append(",\n");
            sb.AppendFormat(IC, "{{\"type\":\"Feature\",\"properties\":{{\"c\":\"{0}\"}},\"geometry\":{{\"type\":\"Polygon\",\"coordinates\":[[[{1},{2}],[{3},{4}],[{5},{6}],[{7},{8}],[{1},{2}]]]}}}}",
                kv.Value, R6(ax), R6(ay), R6(bx), R6(by), R6(ccx), R6(ccy), R6(dx), R6(dy));
            n++;
        }
        sb.Append("\n]}\n");
        File.WriteAllText(outPath, sb.ToString(), new UTF8Encoding(false));
        return n;
    }

    // 町内（JGD のポリゴン）にある建物用地セルそれぞれの周り r[m] の森林率
    public List<double> BaselineForest(Poly area, double r)
    {
        var list = new List<double>();
        foreach (var kv in Cells)
        {
            if (kv.Value != "built") continue;
            int row = (int)(kv.Key / 1000000L), col = (int)(kv.Key % 1000000L);
            double x, y; ToJgd(CLon(col), CLat(row), out x, out y);
            if (!area.Contains(x, y)) continue;
            list.Add(Pct(Around(x, y, r), "forest"));
        }
        list.Sort();
        return list;
    }
}

public static class Util
{
    static readonly CultureInfo IC = CultureInfo.InvariantCulture;
    static JavaScriptSerializer NewJs() { var js = new JavaScriptSerializer(); js.MaxJsonLength = int.MaxValue; return js; }
    static double D(object o) { return Convert.ToDouble(o, IC); }
    public static object FromJson(string s) { return NewJs().DeserializeObject(s); }

    public static Poly LoadPoly(string path)
    {
        var root = (Dictionary<string, object>)NewJs().DeserializeObject(File.ReadAllText(path, Encoding.UTF8));
        var poly = new Poly();
        foreach (var fo in (object[])root["features"])
        {
            var geom = (Dictionary<string, object>)((Dictionary<string, object>)fo)["geometry"];
            string type = (string)geom["type"];
            var coords = (object[])geom["coordinates"];
            var polys = new List<object[]>();
            if (type == "Polygon") polys.Add(coords);
            else if (type == "MultiPolygon") foreach (var p in coords) polys.Add((object[])p);
            foreach (var p in polys)
                foreach (var ro in p)
                {
                    var ring = ((object[])ro).Select(c => { var a = (object[])c; return new double[] { D(a[0]), D(a[1]) }; }).ToArray();
                    poly.Rings.Add(ring);
                    foreach (var c in ring)
                    {
                        poly.MinX = Math.Min(poly.MinX, c[0]); poly.MaxX = Math.Max(poly.MaxX, c[0]);
                        poly.MinY = Math.Min(poly.MinY, c[1]); poly.MaxY = Math.Max(poly.MaxY, c[1]);
                    }
                }
        }
        return poly;
    }
}
'@

Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Web.Extensions, System.IO.Compression, System.IO.Compression.FileSystem, System.Core

$raw = Join-Path $root 'data\raw'
$out = Join-Path $root 'data'
$tmp = Join-Path $env:TEMP 'yokozeatlas_l03b'
$R = 300           # 集計半径[m]
$VER = 'v0.2.0'
$YEARS = @(
    @{ year = '2021'; tokyo = $false; dir = 'ksj_L03-b-21' },
    @{ year = '1976'; tokyo = $true;  dir = 'ksj_L03-b-76' }
)

$buffer    = [Util]::LoadPoly("$raw\yokozeatlas\YokozeTownBoundary_OSM_3kmBuffer.geojson")
$town      = [Util]::LoadPoly("$raw\yokozeatlas\YokozeTownBoundary_OSM.geojson")
$watershed = [Util]::LoadPoly("$raw\yokozeatlas\YOKOZEriverWatershed.geojson")

function Get-Median($l) { if ($l.Count -eq 0) { return 0 }; $c = $l.Count; if ($c % 2) { $l[($c - 1) / 2] } else { ($l[$c / 2 - 1] + $l[$c / 2]) / 2 } }
function Get-Mean($l) { if (@($l).Count -eq 0) { return $null }; [Math]::Round((@($l) | Measure-Object -Average).Average, 1) }
# 町内の建物用地セルのうち、森林率がこの値より低いものの割合[%]
function Get-Rank($l, $v) { if ($l.Count -eq 0) { return 0 }; [Math]::Round(100.0 * (@($l | Where-Object { $_ -lt $v }).Count) / $l.Count, 1) }
function Get-Position($forest) { if ($forest -ge 60) { '山の寺社' } elseif ($forest -ge 20) { '境目の寺社' } else { '里の寺社' } }

# 1) 年度ごとに土地利用を読み込み、メッシュを書き出す
$grids = @{}
$baselines = @{}
$m = 0.015
foreach ($y in $YEARS) {
    $g = New-Object Grid($y.year, $y.tokyo)
    foreach ($z in Get-ChildItem (Join-Path $raw $y.dir) -Filter *.zip) {
        $n = $g.LoadZip($z.FullName, $tmp, $buffer.MinX - $m, $buffer.MinY - $m, $buffer.MaxX + $m, $buffer.MaxY + $m)
        Write-Host ("{0} {1}: {2} cells" -f $y.year, $z.Name, $n)
    }
    $nLu = $g.WriteLanduse((Join-Path $out "YOKOZEatlas2026_morigawa_landuse100m_$($y.year)_$VER.geojson"), $buffer)
    Write-Host ("{0} landuse cells in 3km buffer: {1}" -f $y.year, $nLu)
    $grids[$y.year] = $g
    $baselines[$y.year] = $g.BaselineForest($town, $R)
}

# 2) Wikidata の寺社を整理
$wd = [Util]::FromJson([IO.File]::ReadAllText("$raw\wikidata\wikidata_yokoze_temples_shrines_raw.json", [Text.Encoding]::UTF8))
$items = [ordered]@{}
foreach ($b in $wd['results']['bindings']) {
    $qid = ($b['item']['value'] -split '/')[-1]
    if (-not $items.Contains($qid)) {
        $items[$qid] = [ordered]@{ qid = $qid; name = $b['label']['value']; kind = $null; lon = $null; lat = $null; fudasho = $null; sect = $null; jawiki = $null }
    }
    $it = $items[$qid]
    $typeQ = ($b['type']['value'] -split '/')[-1]
    if ($typeQ -eq 'Q160742' -or $b['typeLabel']['value'] -match '寺') { $it.kind = '寺院' } elseif (-not $it.kind) { $it.kind = '神社' }
    if ($b.ContainsKey('coord') -and $b['coord']['value'] -match 'Point\(([\d\.]+) ([\d\.]+)\)') { $it.lon = [double]$Matches[1]; $it.lat = [double]$Matches[2] }
    if ($b.ContainsKey('ord') -and $b['partLabel']['value'] -match '秩父') { $it.fudasho = [int]$b['ord']['value'] }
    if ($b.ContainsKey('sectLabel')) { $it.sect = $b['sectLabel']['value'] }
    if ($b.ContainsKey('jawiki')) { $it.jawiki = $b['jawiki']['value'] }
}

# 3) 寺社ごとに年度別の周辺土地利用を集計
$features = New-Object System.Collections.ArrayList
$csv = New-Object System.Collections.ArrayList
$noCoord = @()
foreach ($it in $items.Values) {
    if ($null -eq $it.lon) { $noCoord += "$($it.name)（$($it.qid)）"; continue }
    $p = [ordered]@{
        qid = $it.qid; name = $it.name; kind = $it.kind; fudasho = $it.fudasho; sect = $it.sect
        wikidata = "https://www.wikidata.org/wiki/$($it.qid)"; jawiki = $it.jawiki
        in_watershed = $watershed.Contains($it.lon, $it.lat)
    }
    foreach ($y in $YEARS) {
        $yy = $y.year
        $a = $grids[$yy].Around($it.lon, $it.lat, $R)
        $f = [Grid]::Pct($a, 'forest'); $fa = [Grid]::Pct($a, 'rice', 'farm'); $bu = [Grid]::Pct($a, 'built'); $wa = [Grid]::Pct($a, 'waste')
        $p["forest_pct_$yy"] = $f
        $p["farm_pct_$yy"] = $fa
        $p["building_pct_$yy"] = $bu
        $p["wasteland_pct_$yy"] = $wa
        $p["other_pct_$yy"] = [Math]::Round([Math]::Max(0, 100 - $f - $fa - $bu - $wa), 1)
        $p["position_$yy"] = Get-Position $f
        $p["forest_rank_vs_town_buildings_$yy"] = Get-Rank $baselines[$yy] $f
    }
    [void]$features.Add([ordered]@{ type = 'Feature'; properties = $p; geometry = [ordered]@{ type = 'Point'; coordinates = @([Math]::Round($it.lon, 6), [Math]::Round($it.lat, 6)) } })
    $row = [ordered]@{ lon = $it.lon; lat = $it.lat }
    foreach ($k in $p.Keys) { $row[$k] = $p[$k] }
    [void]$csv.Add([pscustomobject]$row)
}

# 4) 年度別のまとめ
$byYear = [ordered]@{}
foreach ($y in $YEARS) {
    $yy = $y.year
    $fud = @($features | Where-Object { $_.properties.fudasho } | ForEach-Object { $_.properties["forest_pct_$yy"] })
    $oth = @($features | Where-Object { $_.properties.kind -eq '寺院' -and -not $_.properties.fudasho } | ForEach-Object { $_.properties["forest_pct_$yy"] })
    $tem = @($features | Where-Object { $_.properties.kind -eq '寺院' } | ForEach-Object { $_.properties["forest_pct_$yy"] })
    $bl = $baselines[$yy]
    $byYear[$yy] = [ordered]@{
        temples_forest_pct_mean = Get-Mean $tem
        fudasho_forest_pct_mean = Get-Mean $fud
        non_fudasho_temples_forest_pct_mean = Get-Mean $oth
        baseline_town_buildings = [ordered]@{ n = $bl.Count; mean = Get-Mean $bl; median = [Math]::Round((Get-Median $bl), 1) }
    }
}

$summary = [ordered]@{
    title = '横瀬の札所はどこに建つ？ 集計サマリー'
    version = $VER
    radius_m = $R
    classification = [ordered]@{ '山の寺社' = '半径300m内の森林率 60%以上'; '境目の寺社' = '20%以上60%未満'; '里の寺社' = '20%未満' }
    baseline_description = '横瀬町内の建物用地メッシュそれぞれについて、半径300m内の森林率'
    temples_count = @($features | Where-Object { $_.properties.kind -eq '寺院' }).Count
    fudasho_count = @($features | Where-Object { $_.properties.fudasho }).Count
    non_fudasho_temples_count = @($features | Where-Object { $_.properties.kind -eq '寺院' -and -not $_.properties.fudasho }).Count
    years = $byYear
    no_coordinates_in_wikidata = $noCoord
    sources = @(
        '国土数値情報（土地利用細分メッシュデータ 2021年度・1976年度）国土交通省 を加工して作成',
        'Wikidata（CC0）',
        'YOKOZE Atlas 2026 流域界・町境界（CC0）'
    )
    generated = (Get-Date).ToString('yyyy-MM-dd')
}

$enc = New-Object System.Text.UTF8Encoding($false)
$fc = [ordered]@{ type = 'FeatureCollection'; name = 'YOKOZEatlas2026_morigawa_temples'; features = $features }
[IO.File]::WriteAllText((Join-Path $out "YOKOZEatlas2026_morigawa_temples_$VER.geojson"), ($fc | ConvertTo-Json -Depth 10 -Compress), $enc)
[IO.File]::WriteAllText((Join-Path $out "YOKOZEatlas2026_morigawa_temples_summary_$VER.json"), ($summary | ConvertTo-Json -Depth 10), $enc)
$csvText = ($csv | ConvertTo-Csv -NoTypeInformation) -join "`r`n"
[IO.File]::WriteAllText((Join-Path $out "YOKOZEatlas2026_morigawa_temples_$VER.csv"), $csvText, (New-Object System.Text.UTF8Encoding($true)))

Copy-Item "$raw\yokozeatlas\YOKOZEriverWatershed.geojson" (Join-Path $out 'YOKOZEriverWatershed.geojson') -Force
Copy-Item "$raw\yokozeatlas\YokozeTownBoundary_OSM.geojson" (Join-Path $out 'YokozeTownBoundary_OSM.geojson') -Force

Write-Host ("temples/shrines with coords: {0}, without: {1}" -f $features.Count, ($noCoord -join ', '))
foreach ($yy in $byYear.Keys) { Write-Host ("{0}: fudasho {1} / others {2} / town buildings {3} (n={4})" -f $yy, $byYear[$yy].fudasho_forest_pct_mean, $byYear[$yy].non_fudasho_temples_forest_pct_mean, $byYear[$yy].baseline_town_buildings.mean, $byYear[$yy].baseline_town_buildings.n) }
