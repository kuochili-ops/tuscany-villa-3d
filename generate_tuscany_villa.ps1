$ErrorActionPreference = "Stop"

$outDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$glbPath = Join-Path $outDir "tuscany_villa.glb"

$csharpCode = @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Text;

public class TuscanyVillaBuilder
{
    public struct Vec3
    {
        public float X, Y, Z;
        public Vec3(float x, float y, float z) { X = x; Y = y; Z = z; }
        public static Vec3 operator +(Vec3 a, Vec3 b) { return new Vec3(a.X + b.X, a.Y + b.Y, a.Z + b.Z); }
        public static Vec3 operator -(Vec3 a, Vec3 b) { return new Vec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z); }
        public static Vec3 operator *(Vec3 a, float s) { return new Vec3(a.X * s, a.Y * s, a.Z * s); }
        public static Vec3 Cross(Vec3 a, Vec3 b) { return new Vec3(
            a.Y * b.Z - a.Z * b.Y,
            a.Z * b.X - a.X * b.Z,
            a.X * b.Y - a.Y * b.X); }
        public float Len() { return (float)Math.Sqrt(X * X + Y * Y + Z * Z); }
        public Vec3 Norm()
        {
            float l = Len();
            return l > 1e-6f ? new Vec3(X / l, Y / l, Z / l) : new Vec3(0, 1, 0);
        }
    }

    public class MeshBucket
    {
        public string Name;
        public int MaterialIndex;
        public List<float> Pos = new List<float>();
        public List<float> Norm = new List<float>();
        public List<float> UV = new List<float>();
        public List<int> Indices = new List<int>();

        public MeshBucket(string name, int matIdx)
        {
            Name = name;
            MaterialIndex = matIdx;
        }

        public int AddVertex(Vec3 p, Vec3 n, float u, float v)
        {
            int idx = Pos.Count / 3;
            Pos.Add(p.X); Pos.Add(p.Y); Pos.Add(p.Z);
            Norm.Add(n.X); Norm.Add(n.Y); Norm.Add(n.Z);
            UV.Add(u); UV.Add(v);
            return idx;
        }

        public void AddTri(int a, int b, int c)
        {
            Indices.Add(a); Indices.Add(b); Indices.Add(c);
        }

        // CCW quad facing outward (v0 -> v1 -> v2 -> v3)
        public void AddQuad(Vec3 v0, Vec3 v1, Vec3 v2, Vec3 v3, float uScale = 1f, float vScale = 1f)
        {
            Vec3 n = Vec3.Cross(v1 - v0, v2 - v0).Norm();
            float w = (v1 - v0).Len();
            float h = (v3 - v0).Len();
            float u1 = w * uScale;
            float v1t = h * vScale;
            int i0 = AddVertex(v0, n, 0, v1t);
            int i1 = AddVertex(v1, n, u1, v1t);
            int i2 = AddVertex(v2, n, u1, 0);
            int i3 = AddVertex(v3, n, 0, 0);
            AddTri(i0, i1, i2);
            AddTri(i0, i2, i3);
        }

        public void AddTriFace(Vec3 v0, Vec3 v1, Vec3 v2, float uvScale = 0.25f)
        {
            Vec3 n = Vec3.Cross(v1 - v0, v2 - v0).Norm();
            float w = (v1 - v0).Len() * uvScale;
            float h = (v2 - v0).Len() * uvScale;
            int i0 = AddVertex(v0, n, 0, h);
            int i1 = AddVertex(v1, n, w, h);
            int i2 = AddVertex(v2, n, w * 0.5f, 0);
            AddTri(i0, i1, i2);
        }

        public void AddBox(float cx, float cy, float cz, float sx, float sy, float sz, float uvScale = 0.28f)
        {
            float hx = sx * 0.5f, hy = sy * 0.5f, hz = sz * 0.5f;
            float x0 = cx - hx, x1 = cx + hx;
            float y0 = cy - hy, y1 = cy + hy;
            float z0 = cz - hz, z1 = cz + hz;

            // +Z front
            AddQuad(new Vec3(x0, y0, z1), new Vec3(x1, y0, z1), new Vec3(x1, y1, z1), new Vec3(x0, y1, z1), uvScale, uvScale);
            // -Z back
            AddQuad(new Vec3(x1, y0, z0), new Vec3(x0, y0, z0), new Vec3(x0, y1, z0), new Vec3(x1, y1, z0), uvScale, uvScale);
            // +X right
            AddQuad(new Vec3(x1, y0, z1), new Vec3(x1, y0, z0), new Vec3(x1, y1, z0), new Vec3(x1, y1, z1), uvScale, uvScale);
            // -X left
            AddQuad(new Vec3(x0, y0, z0), new Vec3(x0, y0, z1), new Vec3(x0, y1, z1), new Vec3(x0, y1, z0), uvScale, uvScale);
            // +Y top
            AddQuad(new Vec3(x0, y1, z1), new Vec3(x1, y1, z1), new Vec3(x1, y1, z0), new Vec3(x0, y1, z0), uvScale, uvScale);
            // -Y bottom
            AddQuad(new Vec3(x0, y0, z0), new Vec3(x1, y0, z0), new Vec3(x1, y0, z1), new Vec3(x0, y0, z1), uvScale, uvScale);
        }

        // Gable prism: ridge runs along X (from x0 to x1), slopes down in +Z and -Z
        public void AddGableWallX(float x0, float x1, float yBase, float yRidge, float z0, float z1, float uvScale = 0.28f)
        {
            float zMid = (z0 + z1) * 0.5f;
            // +X gable triangle
            AddTriFace(new Vec3(x1, yBase, z1), new Vec3(x1, yBase, z0), new Vec3(x1, yRidge, zMid), uvScale);
            // -X gable triangle
            AddTriFace(new Vec3(x0, yBase, z0), new Vec3(x0, yBase, z1), new Vec3(x0, yRidge, zMid), uvScale);
        }

        // Sloped roof slab (ridge along X or single-slope lean-to)
        public void AddRoofPlane(Vec3 p0, Vec3 p1, Vec3 p2, Vec3 p3, float thick, float uvScale = 0.45f)
        {
            Vec3 n = Vec3.Cross(p1 - p0, p2 - p0).Norm();
            Vec3 off = n * thick;
            // Top
            AddQuad(p0 + off, p1 + off, p2 + off, p3 + off, uvScale, uvScale);
            // Bottom
            AddQuad(p3, p2, p1, p0, uvScale, uvScale);
            // 4 edges
            AddQuad(p0, p1, p1 + off, p0 + off, uvScale, uvScale);
            AddQuad(p1, p2, p2 + off, p1 + off, uvScale, uvScale);
            AddQuad(p2, p3, p3 + off, p2 + off, uvScale, uvScale);
            AddQuad(p3, p0, p0 + off, p3 + off, uvScale, uvScale);
        }

        public void AddCylinderY(float cx, float y0, float y1, float cz, float rBot, float rTop, int segs)
        {
            int baseIdx = Pos.Count / 3;
            for (int i = 0; i <= segs; i++)
            {
                float ang = (float)(2.0 * Math.PI * i / segs);
                float nx = (float)Math.Cos(ang);
                float nz = (float)Math.Sin(ang);
                Vec3 n = new Vec3(nx, 0, nz);
                AddVertex(new Vec3(cx + rBot * nx, y0, cz + rBot * nz), n, (float)i / segs, 0);
                AddVertex(new Vec3(cx + rTop * nx, y1, cz + rTop * nz), n, (float)i / segs, 1);
            }
            for (int i = 0; i < segs; i++)
            {
                int a = baseIdx + i * 2;
                int b = a + 1;
                int c = a + 2;
                int d = a + 3;
                AddTri(a, b, c);
                AddTri(b, d, c);
            }
            // Top cap
            int ct = AddVertex(new Vec3(cx, y1, cz), new Vec3(0, 1, 0), 0.5f, 0.5f);
            int ring = Pos.Count / 3;
            for (int i = 0; i <= segs; i++)
            {
                float ang = (float)(2.0 * Math.PI * i / segs);
                float nx = (float)Math.Cos(ang);
                float nz = (float)Math.Sin(ang);
                AddVertex(new Vec3(cx + rTop * nx, y1, cz + rTop * nz), new Vec3(0, 1, 0), 0.5f + 0.5f * nx, 0.5f + 0.5f * nz);
            }
            for (int i = 0; i < segs; i++) AddTri(ct, ring + i + 1, ring + i);
        }

        public void AddStrut(Vec3 a, Vec3 b, float radius)
        {
            Vec3 d = b - a;
            float len = d.Len();
            if (len < 1e-5f) return;
            Vec3 dir = d * (1f / len);
            Vec3 up = Math.Abs(dir.Y) < 0.9f ? new Vec3(0, 1, 0) : new Vec3(1, 0, 0);
            Vec3 right = Vec3.Cross(dir, up).Norm();
            Vec3 fwd = Vec3.Cross(right, dir).Norm();
            int segs = 8;
            int baseIdx = Pos.Count / 3;
            for (int i = 0; i <= segs; i++)
            {
                float ang = (float)(2.0 * Math.PI * i / segs);
                Vec3 radial = right * (float)Math.Cos(ang) + fwd * (float)Math.Sin(ang);
                AddVertex(a + radial * radius, radial, (float)i / segs, 0);
                AddVertex(b + radial * radius, radial, (float)i / segs, 1);
            }
            for (int i = 0; i < segs; i++)
            {
                int i0 = baseIdx + i * 2;
                AddTri(i0, i0 + 1, i0 + 2);
                AddTri(i0 + 1, i0 + 3, i0 + 2);
            }
        }
    }

    static byte[] GenerateTuscanStonePng()
    {
        var rng = new Random(42);
        using (var bmp = new Bitmap(512, 512, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.FromArgb(255, 138, 118, 92)); // Warm mortar
            int y = 0;
            int row = 0;
            while (y < 512)
            {
                int rh = rng.Next(26, 44);
                int x = (row % 2 == 0) ? 0 : -rng.Next(20, 45);
                while (x < 512)
                {
                    int rw = rng.Next(42, 92);
                    int r = 152 + rng.Next(-26, 34);
                    int gr = 114 + rng.Next(-24, 28);
                    int b = 74 + rng.Next(-20, 22);
                    r = Math.Max(70, Math.Min(215, r));
                    gr = Math.Max(55, Math.Min(175, gr));
                    b = Math.Max(40, Math.Min(130, b));
                    using (var br = new SolidBrush(Color.FromArgb(255, r, gr, b)))
                    using (var pen = new Pen(Color.FromArgb(140, 92, 76, 56), 2f))
                    {
                        var rect = new Rectangle(x + 2, y + 2, rw - 4, rh - 4);
                        g.FillRectangle(br, rect);
                        g.DrawRectangle(pen, rect);
                    }
                    x += rw;
                }
                y += rh;
                row++;
            }
            using (var ms = new MemoryStream()) { bmp.Save(ms, ImageFormat.Png); return ms.ToArray(); }
        }
    }

    static byte[] GenerateTerracottaRoofPng()
    {
        var rng = new Random(77);
        using (var bmp = new Bitmap(512, 512, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.FromArgb(255, 132, 68, 46));
            int tileW = 24;
            int tileH = 38;
            for (int y = 0; y < 512; y += tileH)
            {
                for (int x = 0; x < 512; x += tileW)
                {
                    int r = 166 + rng.Next(-26, 26);
                    int gr = 88 + rng.Next(-20, 22);
                    int b = 56 + rng.Next(-14, 18);
                    using (var br = new SolidBrush(Color.FromArgb(255, r, gr, b)))
                    using (var shadow = new Pen(Color.FromArgb(140, 68, 34, 22), 3f))
                    using (var hi = new Pen(Color.FromArgb(90, 220, 148, 108), 2f))
                    {
                        g.FillRectangle(br, x + 1, y + 1, tileW - 2, tileH - 2);
                        g.DrawLine(shadow, x, y + tileH - 2, x + tileW, y + tileH - 2);
                        g.DrawLine(shadow, x + tileW - 2, y, x + tileW - 2, y + tileH);
                        g.DrawLine(hi, x + 5, y + 2, x + 5, y + tileH - 4);
                    }
                }
            }
            using (var ms = new MemoryStream()) { bmp.Save(ms, ImageFormat.Png); return ms.ToArray(); }
        }
    }

    static byte[] GenerateStuccoPng()
    {
        var rng = new Random(99);
        using (var bmp = new Bitmap(256, 256, PixelFormat.Format32bppArgb))
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.FromArgb(255, 222, 184, 148));
            for (int i = 0; i < 600; i++)
            {
                int x = rng.Next(256), y = rng.Next(256);
                int s = rng.Next(6, 22);
                int delta = rng.Next(-14, 14);
                using (var br = new SolidBrush(Color.FromArgb(35, 218 + delta, 178 + delta, 142 + delta)))
                    g.FillEllipse(br, x, y, s, s);
            }
            using (var ms = new MemoryStream()) { bmp.Save(ms, ImageFormat.Png); return ms.ToArray(); }
        }
    }

    public static void Build(string outputPath)
    {
        // Materials:
        // 0: Tuscan Stone Masonry (texture 0)
        // 1: Terracotta Roof Tiles (texture 1)
        // 2: Peach Tuscan Stucco (texture 2)
        // 3: Dark Timber / Wood Beams (#4a3220)
        // 4: Window Glass (#1c2b3a, metallic 0.3, rough 0.08, subtle warm interior emissive)
        // 5: Terracotta Brick / Paving / Pots (#a85438)
        // 6: Dark Wrought Iron (#22252a, metallic 0.7)
        // 7: Light Limestone Trim (#d8ccb8)
        // 8: Foliage Green (#3d6334)

        var buckets = new MeshBucket[9];
        for (int i = 0; i < 9; i++) buckets[i] = new MeshBucket("Mat_" + i, i);

        var stone = buckets[0];
        var roof = buckets[1];
        var stucco = buckets[2];
        var wood = buckets[3];
        var glass = buckets[4];
        var terra = buckets[5];
        var iron = buckets[6];
        var trim = buckets[7];
        var foliage = buckets[8];

        // ============================================================
        // 1. MAIN TUSCAN STONE FARMHOUSE (CASALE) — centered near (-4, 0, -2)
        // ============================================================
        float mx = -4.2f;
        float mz = -1.5f;

        // Brick/Terracotta ground walkway patio wrapping front & left side
        terra.AddBox(mx - 1.2f, 0.04f, mz + 0.6f, 15.8f, 0.08f, 10.2f, 0.6f);

        // --- Central 2-Story Main Volume (10.5m wide x 6.4m high x 7.4m deep) ---
        // Ground floor + Upper floor core
        stone.AddBox(mx, 3.05f, mz - 0.6f, 10.0f, 6.1f, 7.2f, 0.34f);
        // Gable triangles on left/right of 2-story block (ridge along X)
        stone.AddGableWallX(mx - 5.0f, mx + 5.0f, 6.1f, 7.55f, mz - 4.2f, mz + 3.0f, 0.34f);

        // 2nd-Story Terracotta Gable Roof (with overhanging eaves)
        float rX0 = mx - 5.45f, rX1 = mx + 5.45f;
        float rZ0 = mz - 4.65f, rZ1 = mz + 3.45f, rZm = mz - 0.6f;
        // Front slope (+Z)
        roof.AddRoofPlane(
            new Vec3(rX0, 5.95f, rZ1), new Vec3(rX1, 5.95f, rZ1),
            new Vec3(rX1, 7.62f, rZm), new Vec3(rX0, 7.62f, rZm), 0.16f, 0.55f);
        // Back slope (-Z)
        roof.AddRoofPlane(
            new Vec3(rX1, 5.95f, rZ0), new Vec3(rX0, 5.95f, rZ0),
            new Vec3(rX0, 7.62f, rZm), new Vec3(rX1, 7.62f, rZm), 0.16f, 0.55f);
        // Ridge cap
        terra.AddBox(mx, 7.72f, rZm, 10.95f, 0.18f, 0.28f);

        // Iconic Brick/Stone Chimney on the roof ridge (like photo!)
        stone.AddBox(mx + 2.2f, 8.15f, rZm + 0.3f, 0.72f, 1.35f, 0.72f, 0.45f);
        terra.AddBox(mx + 2.2f, 8.88f, rZm + 0.3f, 0.88f, 0.14f, 0.88f);
        terra.AddBox(mx + 2.2f, 9.05f, rZm + 0.3f, 0.58f, 0.22f, 0.58f);

        // --- 2nd-Floor Covered Corner Loggia / Balcony (front-right corner of 2nd floor, matching photo!) ---
        float lx0 = mx + 1.8f, lx1 = mx + 5.15f;
        float lz0 = mz + 2.95f, lz1 = mz + 4.45f;
        // Floor slab & stone parapet wall
        stone.AddBox((lx0 + lx1) * 0.5f, 3.65f, (lz0 + lz1) * 0.5f, lx1 - lx0, 0.95f, lz1 - lz0, 0.4f);
        // 3 stone/brick loggia pillars
        stone.AddBox(lx0 + 0.22f, 4.95f, lz1 - 0.22f, 0.36f, 1.75f, 0.36f, 0.5f);
        stone.AddBox((lx0 + lx1) * 0.5f, 4.95f, lz1 - 0.22f, 0.36f, 1.75f, 0.36f, 0.5f);
        stone.AddBox(lx1 - 0.22f, 4.95f, lz1 - 0.22f, 0.36f, 1.75f, 0.36f, 0.5f);
        // Wooden lintel beam & sloped loggia roof
        wood.AddBox((lx0 + lx1) * 0.5f, 5.88f, lz1 - 0.22f, lx1 - lx0 + 0.1f, 0.18f, 0.22f);
        roof.AddRoofPlane(
            new Vec3(lx0 - 0.25f, 5.82f, lz1 + 0.25f), new Vec3(lx1 + 0.25f, 5.82f, lz1 + 0.25f),
            new Vec3(lx1 + 0.25f, 6.42f, lz0 - 0.1f), new Vec3(lx0 - 0.25f, 6.42f, lz0 - 0.1f), 0.14f, 0.55f);
        // Terracotta flowerpots on loggia parapet!
        foreach (float fx in new float[] { lx0 + 0.95f, lx1 - 0.95f })
        {
            terra.AddCylinderY(fx, 4.12f, 4.42f, lz1 - 0.16f, 0.13f, 0.18f, 12);
            foliage.AddCylinderY(fx, 4.40f, 4.62f, lz1 - 0.16f, 0.16f, 0.22f, 10);
        }

        // --- Ground-Floor Front Extension & Covered Corner Portico (left-front, matching photo!) ---
        // Enclosed ground-floor wing extending forward (+Z) and left (-X)
        stone.AddBox(mx - 3.6f, 1.65f, mz + 1.8f, 7.6f, 3.3f, 5.4f, 0.34f);
        // Right ground-floor protruding stone wall next to portico
        stone.AddBox(mx + 3.4f, 1.65f, mz + 3.65f, 3.2f, 3.3f, 2.2f, 0.34f);
        // Ground-floor covered portico pillars (front-center-left)
        float px0 = mx - 0.15f, px1 = mx + 1.65f, pzFront = mz + 4.45f;
        stone.AddBox(px0, 1.65f, pzFront, 0.44f, 3.3f, 0.44f, 0.48f);
        stone.AddBox(px1, 1.65f, pzFront, 0.44f, 3.3f, 0.44f, 0.48f);
        // Wooden portico beam
        wood.AddBox((px0 + px1) * 0.5f, 3.18f, pzFront, 2.6f, 0.22f, 0.28f);

        // Single-slope Terracotta Roof over Ground-Floor Left Wing & Portico
        roof.AddRoofPlane(
            new Vec3(mx - 7.75f, 3.12f, mz + 4.95f), new Vec3(mx + 5.25f, 3.12f, mz + 4.95f),
            new Vec3(mx + 5.25f, 4.05f, mz + 2.25f), new Vec3(mx - 7.75f, 4.05f, mz + 2.25f), 0.15f, 0.55f);

        // Side lower extension on far right (+X)
        stone.AddBox(mx + 6.4f, 1.55f, mz - 0.8f, 3.2f, 3.1f, 5.6f, 0.34f);
        // Triangular stone filler walls under the shed roof slope (+Z and -Z)
        stone.AddTriFace(new Vec3(mx + 4.8f, 3.05f, mz + 2.0f), new Vec3(mx + 8.0f, 3.05f, mz + 2.0f), new Vec3(mx + 4.8f, 3.72f, mz + 2.0f), 0.34f);
        stone.AddTriFace(new Vec3(mx + 8.0f, 3.05f, mz - 3.6f), new Vec3(mx + 4.8f, 3.05f, mz - 3.6f), new Vec3(mx + 4.8f, 3.72f, mz - 3.6f), 0.34f);
        roof.AddRoofPlane(
            new Vec3(mx + 5.0f, 3.72f, mz + 2.3f), new Vec3(mx + 8.3f, 2.85f, mz + 2.3f),
            new Vec3(mx + 8.3f, 2.85f, mz - 3.9f), new Vec3(mx + 5.0f, 3.72f, mz - 3.9f), 0.14f, 0.55f);

        // --- WINDOWS, DOORS & SHUTTERS ON MAIN FARMHOUSE ---
        Action<float, float, float, float, float, int> AddWindow = (float wx, float wy, float wz, float ww, float wh, int axis) =>
        {
            if (axis == 0) // facing +Z
            {
                wood.AddBox(wx, wy, wz, ww + 0.16f, wh + 0.16f, 0.12f);
                glass.AddBox(wx, wy, wz + 0.03f, ww, wh, 0.08f);
                wood.AddBox(wx, wy, wz + 0.07f, 0.05f, wh, 0.04f); // mullion
                wood.AddBox(wx, wy, wz + 0.07f, ww, 0.05f, 0.04f);
                trim.AddBox(wx, wy - wh * 0.5f - 0.08f, wz + 0.08f, ww + 0.24f, 0.10f, 0.22f); // sill
            }
            else // facing +X
            {
                wood.AddBox(wx, wy, wz, 0.12f, wh + 0.16f, ww + 0.16f);
                glass.AddBox(wx + 0.03f, wy, wz, 0.08f, wh, ww);
                wood.AddBox(wx + 0.07f, wy, wz, 0.04f, wh, 0.05f);
                wood.AddBox(wx + 0.07f, wy, wz, 0.04f, 0.05f, ww);
                trim.AddBox(wx + 0.08f, wy - wh * 0.5f - 0.08f, wz, 0.22f, 0.10f, ww + 0.24f);
            }
        };

        // Upper floor front (+Z) windows
        AddWindow(mx - 3.1f, 4.95f, mz + 3.02f, 0.88f, 1.25f, 0);
        AddWindow(mx - 0.6f, 4.95f, mz + 3.02f, 0.88f, 1.25f, 0);
        // Ground floor front (+Z) windows
        AddWindow(mx - 5.4f, 1.95f, mz + 4.52f, 0.92f, 1.28f, 0);
        AddWindow(mx - 2.6f, 1.95f, mz + 4.52f, 0.92f, 1.28f, 0);
        // Right side (+X) doorway & upper window (matching photo 1 & 2!)
        wood.AddBox(mx + 5.02f, 1.15f, mz + 3.55f, 0.14f, 2.25f, 1.05f);
        glass.AddBox(mx + 5.05f, 1.55f, mz + 3.55f, 0.10f, 1.15f, 0.72f);
        AddWindow(mx + 5.02f, 4.85f, mz + 1.2f, 0.86f, 1.22f, 1);
        AddWindow(mx + 5.02f, 4.85f, mz - 1.5f, 0.86f, 1.22f, 1);

        // Terracotta pot next to entrance & classic bench along front wall
        terra.AddCylinderY(mx + 4.85f, 0.08f, 0.62f, mz + 4.65f, 0.20f, 0.28f, 14);
        // Wrought iron & wood bench on left front patio
        wood.AddBox(mx - 4.0f, 0.52f, mz + 5.05f, 1.45f, 0.08f, 0.48f);
        wood.AddBox(mx - 4.0f, 0.92f, mz + 4.82f, 1.45f, 0.36f, 0.06f);
        iron.AddBox(mx - 4.65f, 0.45f, mz + 5.02f, 0.06f, 0.82f, 0.48f);
        iron.AddBox(mx - 3.35f, 0.45f, mz + 5.02f, 0.06f, 0.82f, 0.48f);

        // ============================================================
        // 2. SECOND OUTBUILDING (PEACH STUCCO COTTAGE) — right background (12.5, 0, -14.5)
        // ============================================================
        float cx = 12.2f;
        float cz = -13.5f;
        stucco.AddBox(cx, 1.85f, cz, 7.6f, 3.7f, 5.6f, 0.3f);
        // Gable ends along Z (front/back gable facing Z, just like the photo!)
        float gBase = 3.7f, gTop = 5.15f;
        // Front +Z gable triangle
        stucco.AddTriFace(new Vec3(cx - 3.8f, gBase, cz + 2.8f), new Vec3(cx + 3.8f, gBase, cz + 2.8f), new Vec3(cx, gTop, cz + 2.8f), 0.3f);
        // Back -Z gable triangle
        stucco.AddTriFace(new Vec3(cx + 3.8f, gBase, cz - 2.8f), new Vec3(cx - 3.8f, gBase, cz - 2.8f), new Vec3(cx, gTop, cz - 2.8f), 0.3f);

        // Pitched Terracotta Roof (ridge along Z)
        roof.AddRoofPlane(
            new Vec3(cx - 4.25f, 3.55f, cz + 3.2f), new Vec3(cx, 5.25f, cz + 3.2f),
            new Vec3(cx, 5.25f, cz - 3.2f), new Vec3(cx - 4.25f, 3.55f, cz - 3.2f), 0.14f, 0.55f);
        roof.AddRoofPlane(
            new Vec3(cx, 5.25f, cz + 3.2f), new Vec3(cx + 4.25f, 3.55f, cz + 3.2f),
            new Vec3(cx + 4.25f, 3.55f, cz - 3.2f), new Vec3(cx, 5.25f, cz - 3.2f), 0.14f, 0.55f);
        // Small chimney on left eave (like photo!)
        stucco.AddBox(cx - 3.1f, 4.35f, cz + 1.4f, 0.42f, 0.95f, 0.42f);
        terra.AddBox(cx - 3.1f, 4.88f, cz + 1.4f, 0.54f, 0.10f, 0.54f);
        // Cottage wooden door & window
        wood.AddBox(cx + 0.7f, 1.12f, cz + 2.82f, 1.18f, 2.24f, 0.12f);
        AddWindow(cx - 1.35f, 1.85f, cz + 2.82f, 0.88f, 1.12f, 0);

        // ============================================================
        // 3. RUSTIC TIMBER GARDEN BENCHES & TRIPOD HANGING FIREPIT (lawn foreground!)
        // ============================================================
        // Heavy rustic timber seating set (right lawn, matching photo 1 & 2!)
        Action<float, float, float> AddRusticBench = (float bx, float bz, float rot90) =>
        {
            if (rot90 < 0.5f)
            {
                wood.AddBox(bx, 0.42f, bz, 2.25f, 0.24f, 0.52f, 0.5f);
                wood.AddBox(bx, 0.82f, bz - 0.22f, 2.25f, 0.26f, 0.16f, 0.5f);
                wood.AddBox(bx - 0.85f, 0.20f, bz, 0.28f, 0.40f, 0.48f, 0.5f);
                wood.AddBox(bx + 0.85f, 0.20f, bz, 0.28f, 0.40f, 0.48f, 0.5f);
            }
            else
            {
                wood.AddBox(bx, 0.42f, bz, 0.52f, 0.24f, 2.25f, 0.5f);
                wood.AddBox(bx + 0.22f, 0.82f, bz, 0.16f, 0.26f, 2.25f, 0.5f);
                wood.AddBox(bx, 0.20f, bz - 0.85f, 0.48f, 0.40f, 0.28f, 0.5f);
                wood.AddBox(bx, 0.20f, bz + 0.85f, 0.48f, 0.40f, 0.28f, 0.5f);
            }
        };
        AddRusticBench(7.4f, 3.6f, 0f);
        AddRusticBench(9.4f, 5.0f, 1f);
        // Low timber fire/coffee table with solid timber legs
        wood.AddBox(7.4f, 0.38f, 5.2f, 1.35f, 0.18f, 0.95f, 0.5f);
        wood.AddBox(6.92f, 0.16f, 5.2f, 0.24f, 0.32f, 0.78f, 0.5f);
        wood.AddBox(7.88f, 0.16f, 5.2f, 0.24f, 0.32f, 0.78f, 0.5f);

        // Iconic Iron Tripod Hanging Grill / Firepit on the lawn (photo 2!)
        float tx = 4.2f, tz = 4.8f;
        Vec3 apex = new Vec3(tx, 2.45f, tz);
        iron.AddStrut(apex, new Vec3(tx - 1.15f, 0f, tz + 0.85f), 0.032f);
        iron.AddStrut(apex, new Vec3(tx + 1.15f, 0f, tz + 0.75f), 0.032f);
        iron.AddStrut(apex, new Vec3(tx + 0.05f, 0f, tz - 1.25f), 0.032f);
        // Hanging chain & iron fire bowl
        iron.AddStrut(apex, new Vec3(tx, 0.82f, tz), 0.014f);
        iron.AddCylinderY(tx, 0.56f, 0.78f, tz, 0.36f, 0.52f, 18);

        byte[] stonePng = GenerateTuscanStonePng();
        byte[] roofPng = GenerateTerracottaRoofPng();
        byte[] stuccoPng = GenerateStuccoPng();

        WriteGlb(outputPath, buckets, stonePng, roofPng, stuccoPng);
    }

    static void PadTo4(MemoryStream ms, byte padByte = 0)
    {
        while ((ms.Length % 4) != 0) ms.WriteByte(padByte);
    }

    static void WriteGlb(string path, MeshBucket[] buckets, byte[] stonePng, byte[] roofPng, byte[] stuccoPng)
    {
        var bin = new MemoryStream();
        var bufferViews = new List<string>();
        var accessors = new List<string>();
        var primitives = new List<string>();

        Func<byte[], int, int> addBufferView = (byte[] data, int target) =>
        {
            PadTo4(bin, 0);
            int offset = (int)bin.Length;
            bin.Write(data, 0, data.Length);
            int idx = bufferViews.Count;
            string tStr = target > 0 ? ",\"target\":" + target : "";
            bufferViews.Add("{\"buffer\":0,\"byteOffset\":" + offset + ",\"byteLength\":" + data.Length + tStr + "}");
            return idx;
        };

        int bvStoneImg = addBufferView(stonePng, 0);
        int bvRoofImg = addBufferView(roofPng, 0);
        int bvStuccoImg = addBufferView(stuccoPng, 0);

        foreach (var b in buckets)
        {
            if (b.Indices.Count == 0) continue;
            int vCount = b.Pos.Count / 3;
            float minX = float.MaxValue, minY = float.MaxValue, minZ = float.MaxValue;
            float maxX = float.MinValue, maxY = float.MinValue, maxZ = float.MinValue;
            for (int i = 0; i < vCount; i++)
            {
                float x = b.Pos[i * 3], y = b.Pos[i * 3 + 1], z = b.Pos[i * 3 + 2];
                if (x < minX) minX = x; if (x > maxX) maxX = x;
                if (y < minY) minY = y; if (y > maxY) maxY = y;
                if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
            }

            byte[] posBytes = new byte[b.Pos.Count * 4];
            Buffer.BlockCopy(b.Pos.ToArray(), 0, posBytes, 0, posBytes.Length);
            int bvPos = addBufferView(posBytes, 34962);

            byte[] normBytes = new byte[b.Norm.Count * 4];
            Buffer.BlockCopy(b.Norm.ToArray(), 0, normBytes, 0, normBytes.Length);
            int bvNorm = addBufferView(normBytes, 34962);

            byte[] uvBytes = new byte[b.UV.Count * 4];
            Buffer.BlockCopy(b.UV.ToArray(), 0, uvBytes, 0, uvBytes.Length);
            int bvUv = addBufferView(uvBytes, 34962);

            uint[] idxArr = new uint[b.Indices.Count];
            for (int i = 0; i < b.Indices.Count; i++) idxArr[i] = (uint)b.Indices[i];
            byte[] idxBytes = new byte[idxArr.Length * 4];
            Buffer.BlockCopy(idxArr, 0, idxBytes, 0, idxBytes.Length);
            int bvIdx = addBufferView(idxBytes, 34963);

            int accPos = accessors.Count;
            accessors.Add(string.Format(CultureInfo.InvariantCulture,
                "{{\"bufferView\":{0},\"componentType\":5126,\"count\":{1},\"type\":\"VEC3\",\"min\":[{2:F4},{3:F4},{4:F4}],\"max\":[{5:F4},{6:F4},{7:F4}]}}",
                bvPos, vCount, minX, minY, minZ, maxX, maxY, maxZ));

            int accNorm = accessors.Count;
            accessors.Add(string.Format(CultureInfo.InvariantCulture,
                "{{\"bufferView\":{0},\"componentType\":5126,\"count\":{1},\"type\":\"VEC3\"}}", bvNorm, vCount));

            int accUv = accessors.Count;
            accessors.Add(string.Format(CultureInfo.InvariantCulture,
                "{{\"bufferView\":{0},\"componentType\":5126,\"count\":{1},\"type\":\"VEC2\"}}", bvUv, vCount));

            int accIdx = accessors.Count;
            accessors.Add(string.Format(CultureInfo.InvariantCulture,
                "{{\"bufferView\":{0},\"componentType\":5125,\"count\":{1},\"type\":\"SCALAR\"}}", bvIdx, idxArr.Length));

            primitives.Add(string.Format(CultureInfo.InvariantCulture,
                "{{\"attributes\":{{\"POSITION\":{0},\"NORMAL\":{1},\"TEXCOORD_0\":{2}}},\"indices\":{3},\"material\":{4}}}",
                accPos, accNorm, accUv, accIdx, b.MaterialIndex));
        }

        PadTo4(bin, 0);
        byte[] binData = bin.ToArray();

        string materialsJson = "[" +
            // 0: Tuscan stone masonry
            "{\"name\":\"TuscanStone\",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":0},\"metallicFactor\":0.02,\"roughnessFactor\":0.88}}," +
            // 1: Terracotta roof tiles
            "{\"name\":\"TerracottaRoof\",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":1},\"metallicFactor\":0.04,\"roughnessFactor\":0.78}}," +
            // 2: Peach Tuscan stucco
            "{\"name\":\"PeachStucco\",\"pbrMetallicRoughness\":{\"baseColorTexture\":{\"index\":2},\"metallicFactor\":0.02,\"roughnessFactor\":0.85}}," +
            // 3: Timber wood
            "{\"name\":\"TimberWood\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.34,0.22,0.13,1.0],\"metallicFactor\":0.04,\"roughnessFactor\":0.82}}," +
            // 4: Window glass
            "{\"name\":\"WindowGlass\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.11,0.17,0.23,1.0],\"metallicFactor\":0.30,\"roughnessFactor\":0.08}}," +
            // 5: Terracotta brick / pots
            "{\"name\":\"TerracottaBrick\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.66,0.34,0.22,1.0],\"metallicFactor\":0.03,\"roughnessFactor\":0.82}}," +
            // 6: Wrought iron
            "{\"name\":\"WroughtIron\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.14,0.15,0.17,1.0],\"metallicFactor\":0.72,\"roughnessFactor\":0.42}}," +
            // 7: Limestone trim
            "{\"name\":\"LimestoneTrim\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.84,0.79,0.70,1.0],\"metallicFactor\":0.02,\"roughnessFactor\":0.84}}," +
            // 8: Foliage green
            "{\"name\":\"PotFoliage\",\"pbrMetallicRoughness\":{\"baseColorFactor\":[0.24,0.40,0.20,1.0],\"metallicFactor\":0.02,\"roughnessFactor\":0.85}}" +
        "]";

        string json = "{" +
            "\"asset\":{\"version\":\"2.0\",\"generator\":\"TuscanyVillaBuilder\"}," +
            "\"scene\":0," +
            "\"scenes\":[{\"nodes\":[0]}]," +
            "\"nodes\":[{\"name\":\"Tuscany_Villa_Estate\",\"mesh\":0}]," +
            "\"meshes\":[{\"name\":\"Tuscany_Villa_Mesh\",\"primitives\":[" + string.Join(",", primitives.ToArray()) + "]}]," +
            "\"materials\":" + materialsJson + "," +
            "\"textures\":[{\"sampler\":0,\"source\":0},{\"sampler\":0,\"source\":1},{\"sampler\":0,\"source\":2}]," +
            "\"samplers\":[{\"magFilter\":9729,\"minFilter\":9987,\"wrapS\":10497,\"wrapT\":10497}]," +
            "\"images\":[{\"bufferView\":" + bvStoneImg + ",\"mimeType\":\"image/png\"},{\"bufferView\":" + bvRoofImg + ",\"mimeType\":\"image/png\"},{\"bufferView\":" + bvStuccoImg + ",\"mimeType\":\"image/png\"}]," +
            "\"accessors\":[" + string.Join(",", accessors.ToArray()) + "]," +
            "\"bufferViews\":[" + string.Join(",", bufferViews.ToArray()) + "]," +
            "\"buffers\":[{\"byteLength\":" + binData.Length + "}]" +
        "}";

        byte[] jsonBytesRaw = Encoding.UTF8.GetBytes(json);
        int jsonPad = (4 - (jsonBytesRaw.Length % 4)) % 4;
        byte[] jsonBytes = new byte[jsonBytesRaw.Length + jsonPad];
        Array.Copy(jsonBytesRaw, jsonBytes, jsonBytesRaw.Length);
        for (int i = 0; i < jsonPad; i++) jsonBytes[jsonBytesRaw.Length + i] = 0x20;

        int totalLen = 12 + 8 + jsonBytes.Length + 8 + binData.Length;

        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write))
        using (var bw = new BinaryWriter(fs))
        {
            bw.Write((uint)0x46546C67);
            bw.Write((uint)2);
            bw.Write((uint)totalLen);

            bw.Write((uint)jsonBytes.Length);
            bw.Write((uint)0x4E4F534A);
            bw.Write(jsonBytes);

            bw.Write((uint)binData.Length);
            bw.Write((uint)0x004E4942);
            bw.Write(binData);
        }

        Console.WriteLine("Wrote GLB: " + path + " (" + totalLen + " bytes, " + primitives.Count + " primitives)");
    }
}
"@

Add-Type -TypeDefinition $csharpCode -Language CSharp -ReferencedAssemblies System.Drawing
[TuscanyVillaBuilder]::Build($glbPath)
