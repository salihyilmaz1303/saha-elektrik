// sahadwgx: Saha Elektrik DWG yazıcısı (ACadSharp, MIT).
//
// Kullanım: sahadwgx girdi.sdwi cikti.dwg
//
// Girdi: UTF-8 metin, her satır bir kayıt, alanlar TAB ile ayrılır:
//   E <minx> <miny> <maxx> <maxy>            kapsam (görünüm)
//   L <ad> <aci>                             katman (sırası = numarası, 0 = "0")
//   P <katman> <aci|256> <kapalı 0/1> <n> <x1> <y1> ... <xn> <yn>
//   T <katman> <aci|256> <x> <y> <z> <yükseklik> <açı°> <yatay 0-2> <dikey 0-3> <metin>
//   O <katman> <aci|256> <x> <y> <z>          nokta
// aci 256 = katman rengi (BYLAYER).
//
// Çıktı AutoCAD 2004 (AC1018) DWG'dir; AutoCAD 2004-2026, NetCAD, BricsCAD,
// DWG FastView vb. açar. Koordinatlar girdideki gibi (ITRF96 TM, metre).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using ACadSharp;
using ACadSharp.Entities;
using ACadSharp.IO;
using ACadSharp.Tables;
using ACadSharp.Types.Units;
using CSMath;

static class SahaDwgx
{
	static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

	static double D(string s) => double.Parse(s, NumberStyles.Float, Inv);
	static int I(string s) => int.Parse(s, NumberStyles.Integer, Inv);
	static Color C(string s)
	{
		var v = I(s);
		return v <= 0 || v >= 256 ? Color.ByLayer : new Color((short)v);
	}

	static int Main(string[] args)
	{
		if (args.Length != 2)
		{
			Console.Error.WriteLine("kullanım: sahadwgx girdi.sdwi cikti.dwg");
			return 2;
		}
		try
		{
			var doc = Build(File.ReadAllLines(args[0], Encoding.UTF8));
			DwgWriter.Write(args[1], doc, null, (s, e) =>
			{
				if (e.NotificationType == NotificationType.Error)
					Console.Error.WriteLine("uyarı: " + e.Message);
			});
			return 0;
		}
		catch (Exception ex)
		{
			Console.Error.WriteLine("hata: " + ex.Message);
			return 1;
		}
	}

	static CadDocument Build(string[] lines)
	{
		var doc = new CadDocument(ACadVersion.AC1018);
		doc.Header.CodePage = "ANSI_1254";
		doc.Header.InsUnits = UnitsType.Meters;
		var layers = new List<Layer>();
		double minX = double.NaN, minY = 0, maxX = 0, maxY = 0;

		Layer layer(string idx)
		{
			var i = I(idx);
			return i >= 0 && i < layers.Count ? layers[i] : doc.Layers["0"];
		}

		foreach (var raw in lines)
		{
			if (raw.Length == 0)
				continue;
			var f = raw.Split('\t');
			switch (f[0])
			{
				case "E":
					minX = D(f[1]);
					minY = D(f[2]);
					maxX = D(f[3]);
					maxY = D(f[4]);
					break;
				case "L":
					{
						Layer l;
						if (f[1] == "0" || doc.Layers.Contains(f[1]))
						{
							l = doc.Layers[f[1]];
						}
						else
						{
							l = new Layer(f[1]);
							doc.Layers.Add(l);
						}
						var c = I(f[2]);
						if (c > 0 && c < 256)
							l.Color = new Color((short)c);
						layers.Add(l);
						break;
					}
				case "P":
					{
						var n = I(f[4]);
						var pl = new LwPolyline { Layer = layer(f[1]), Color = C(f[2]), IsClosed = f[3] == "1" };
						for (var k = 0; k < n; k++)
							pl.Vertices.Add(new LwPolyline.Vertex(D(f[5 + 2 * k]), D(f[6 + 2 * k])));
						doc.Entities.Add(pl);
						break;
					}
				case "T":
					{
						var p = new XYZ(D(f[3]), D(f[4]), D(f[5]));
						var ha = (TextHorizontalAlignment)I(f[8]);
						var va = (TextVerticalAlignmentType)I(f[9]);
						var t = new TextEntity
						{
							Layer = layer(f[1]),
							Color = C(f[2]),
							InsertPoint = p,
							Height = D(f[6]),
							Rotation = D(f[7]) * Math.PI / 180.0,
							HorizontalAlignment = ha,
							VerticalAlignment = va,
							Value = string.Join("\t", f, 10, f.Length - 10),
						};
						if (ha != TextHorizontalAlignment.Left || va != TextVerticalAlignmentType.Baseline)
							t.AlignmentPoint = p;
						doc.Entities.Add(t);
						break;
					}
				case "O":
					doc.Entities.Add(new Point(new XYZ(D(f[3]), D(f[4]), D(f[5]))) { Layer = layer(f[1]), Color = C(f[2]) });
					break;
			}
		}

		if (!double.IsNaN(minX))
		{
			doc.Header.ModelSpaceExtMin = new XYZ(minX, minY, 0);
			doc.Header.ModelSpaceExtMax = new XYZ(maxX, maxY, 0);
			doc.Header.ModelSpaceLimitsMin = new XY(minX, minY);
			doc.Header.ModelSpaceLimitsMax = new XY(maxX, maxY);
			var vp = doc.VPorts["*Active"];
			if (vp != null)
			{
				vp.Center = new XY((minX + maxX) / 2, (minY + maxY) / 2);
				vp.ViewHeight = Math.Max(maxY - minY, (maxX - minX) / vp.AspectRatio) * 1.1;
			}
		}
		return doc;
	}
}
