/*
 * sahadwg: DWG dosyasını GNU LibreDWG ile doğrudan okur ve uygulamanın
 * çizim okuyucusunun beklediği öğe kayıtlarını küçük bir ikili akış olarak
 * yazar. DXF metni üretilmez ve yeniden ayrıştırılmaz; bu yüzden DWG açmak
 * dwg2dxf + DXF okumaya göre birkaç kat hızlıdır.
 *
 * Kullanım: sahadwg [--3d] GİRDİ.dwg ÇIKTI.bin
 *   --3d: 3 boyutlu görünüm için yükseklikler (30, 38, 210 …), çokyüzlü
 *         köşe bağları, MESH ve ACIS (3DSOLID, REGION …) verisi de yazılır.
 *
 * Akış (küçük-endian):
 *   "SAHADWG1"
 *   kayıt*: u16 grup kodu, u8 tür (0 metin: u32 uzunluk + UTF-8,
 *           1 double, 2 int32, 3 bayt dizisi: u32 uzunluk + baytlar)
 *   bitiş: u16 0xFFFF
 *
 * Grup kodları DXF ile aynıdır (0 öğe türü, 8 katman, 10/20 nokta …), böylece
 * Dart tarafındaki DXF öğe kurucusu aynen kullanılır. Yalnızca haritada
 * gösterilen öğeler, katman tablosu ve bloklar yazılır; kağıt alanı atlanır.
 *
 * Bu dosya GNU LibreDWG ile birlikte derlenir (GPLv3+). tool/build_dwg2dxf.sh
 */
#include "config.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "dwg.h"
#include "dwg_api.h"
#include "bits.h"
#include "geom.h"

static FILE *out;
static Dwg_Data dwg;
static int is_tu; /* R2007+: dizgiler UTF-16 */
static int mode3d; /* --3d */

/* ---- yazıcı ---- */

static void w_code (int code, int kind)
{
  uint16_t c = (uint16_t)code;
  uint8_t k = (uint8_t)kind;
  fwrite (&c, 2, 1, out);
  fwrite (&k, 1, 1, out);
}

static void w_str (int code, const char *s)
{
  uint32_t n = s ? (uint32_t)strlen (s) : 0;
  w_code (code, 0);
  fwrite (&n, 4, 1, out);
  if (n)
    fwrite (s, 1, n, out);
}

static void w_dbl (int code, double v)
{
  if (!isfinite (v))
    v = 0;
  w_code (code, 1);
  fwrite (&v, 8, 1, out);
}

static void w_int (int code, long v)
{
  int32_t i = (int32_t)v;
  w_code (code, 2);
  fwrite (&i, 4, 1, out);
}

static void w_bytes (int code, const void *p, size_t len)
{
  uint32_t n = (uint32_t)len;
  w_code (code, 3);
  fwrite (&n, 4, 1, out);
  fwrite (p, 1, len, out);
}

/* Yalnız 3B kipte yazılan değerler: 2B akış küçük ve hızlı kalsın. */
static void z_dbl (int code, double v)
{
  if (mode3d)
    w_dbl (code, v);
}

static void z_ext (double x, double y, double z)
{
  if (mode3d && (x != 0 || y != 0 || z != 1))
    {
      w_dbl (210, x);
      w_dbl (220, y);
      w_dbl (230, z);
    }
}

/* Kalınlık iki kipte de yazılır: 2B okuyucu çizimin 3B olduğunu anlar. */
static void w_thick (double t)
{
  if (t != 0)
    w_dbl (39, t);
}

/* DWG dizgisini UTF-8'e çevirir (sonuç serbest bırakılmaz; süreç kısa). */
static const char *utf8 (BITCODE_T s)
{
  char *r;
  if (!s)
    return "";
  if (is_tu)
    r = bit_convert_TU ((BITCODE_TU)s);
  else
    r = bit_TV_to_utf8 ((const char *)s, dwg.header.codepage);
  return r ? r : "";
}

static const char *table_name (BITCODE_H ref)
{
  Dwg_Object *o;
  if (!ref)
    return NULL;
  o = ref->obj ? ref->obj : dwg_ref_object (&dwg, ref);
  if (!o || o->supertype != DWG_SUPERTYPE_OBJECT || !o->tio.object
      || !o->tio.object->tio.LAYER)
    return NULL;
  /* Tüm tablo kayıtları COMMON_TABLE_FIELDS ile başlar: name aynı yerde. */
  return utf8 (o->tio.object->tio.LAYER->name);
}

/* out_dxf.c dxf_CMC ile aynı kural: 62 (ACI) ve gerekirse 420 (RGB). */
static void w_color (const Dwg_Color *c, int off)
{
  int idx = c->index;
  if (dwg.header.version >= R_2004)
    {
      if (c->method == 0xc3)
        idx = (abs (idx) > 0 && abs (idx) < 256) ? idx : (int)(c->rgb & 0xff);
      else if (c->method == 0xc8)
        idx = 257;
      else if (!idx && c->method == 0xc0)
        idx = 256;
    }
  if (off >= 0)
    idx = off ? -abs (idx) : abs (idx);
  w_int (62, idx);
  if (dwg.header.version >= R_2004 && c->method == 0xc2)
    w_int (420, (long)(c->rgb & 0x00FFFFFF));
}

/* Öğe rengi: R2004+ ENC kodlaması (common_entity_data.spec ile aynı). */
static void w_ent_color (const Dwg_Color *c)
{
  if (dwg.header.version < R_2004)
    {
      w_color (c, -1);
      return;
    }
  if (c->index != 256)
    w_int (62, c->index);
  if (!(c->flag & 0x40) && (c->flag & 0x80))
    w_int (420, (long)(c->rgb & 0x00FFFFFF));
}

static const double R2D = 180.0 / M_PI;

/* ---- öğeler ---- */

static void common (const char *type, Dwg_Object_Entity *ent)
{
  const char *layer = table_name (ent->layer);
  w_str (0, type);
  w_str (8, layer && *layer ? layer : "0");
  w_ent_color (&ent->color);
  if (ent->invisible)
    w_int (60, 1);
}

static void text_like (Dwg_Object *obj, const char *type, BITCODE_T value,
                       BITCODE_2DPOINT ins, BITCODE_2DPOINT al, double h,
                       double rot, int ha, int va, double elev,
                       BITCODE_BE ext)
{
  common (type, obj->tio.entity);
  w_str (1, utf8 (value));
  w_dbl (10, ins.x);
  w_dbl (20, ins.y);
  w_dbl (11, al.x);
  w_dbl (21, al.y);
  w_dbl (40, h);
  w_dbl (50, rot * R2D);
  w_int (72, ha);
  w_int (73, va);
  z_dbl (30, elev);
  z_ext (ext.x, ext.y, ext.z);
}

static void attribs (Dwg_Object *owner)
{
  Dwg_Object *a = get_first_owned_subentity (owner);
  int guard = 0;
  while (a && guard++ < 100000)
    {
      if (a->fixedtype == DWG_TYPE_ATTRIB && a->tio.entity)
        {
          Dwg_Entity_ATTRIB *t = a->tio.entity->tio.ATTRIB;
          text_like (a, "ATTRIB", t->text_value, t->ins_pt, t->alignment_pt,
                     t->height, t->rotation, t->horiz_alignment,
                     t->vert_alignment, t->elevation, t->extrusion);
          w_int (70, t->flags);
        }
      a = get_next_owned_subentity (owner, a);
    }
  w_str (0, "SEQEND");
}

static void vertices (Dwg_Object *owner, int is3d)
{
  Dwg_Object *v = get_first_owned_subentity (owner);
  int guard = 0;
  while (v && guard++ < 10000000)
    {
      if (v->tio.entity)
        {
          if (v->fixedtype == DWG_TYPE_VERTEX_2D)
            {
              Dwg_Entity_VERTEX_2D *p = v->tio.entity->tio.VERTEX_2D;
              w_str (0, "VERTEX");
              w_int (70, p->flag);
              w_dbl (10, p->point.x);
              w_dbl (20, p->point.y);
              if (p->bulge != 0)
                w_dbl (42, p->bulge);
            }
          else if (v->fixedtype == DWG_TYPE_VERTEX_3D
                   || v->fixedtype == DWG_TYPE_VERTEX_MESH
                   || v->fixedtype == DWG_TYPE_VERTEX_PFACE)
            {
              /* Üçü de aynı yerleşimde (flag, point). */
              Dwg_Entity_VERTEX_3D *p = v->tio.entity->tio.VERTEX_3D;
              w_str (0, "VERTEX");
              w_int (70, p->flag);
              w_dbl (10, p->point.x);
              w_dbl (20, p->point.y);
              z_dbl (30, p->point.z);
            }
          else if (v->fixedtype == DWG_TYPE_VERTEX_PFACE_FACE)
            {
              w_str (0, "VERTEX");
              w_int (70, 128);
              if (mode3d)
                {
                  Dwg_Entity_VERTEX_PFACE_FACE *p
                      = v->tio.entity->tio.VERTEX_PFACE_FACE;
                  int k;
                  for (k = 0; k < 4; k++)
                    w_int (71 + k, p->vertind[k]);
                }
            }
        }
      v = get_next_owned_subentity (owner, v);
    }
  (void)is3d;
  w_str (0, "SEQEND");
}

/* Blok adı. Adsız bloklarda (*D, *U, *T …) BLOCK_HEADER kısaltılmış adı
   tutar; asıl ad ("*D30") BLOCK öğesindedir (out_dxf.c ile aynı). */
static const char *header_name (Dwg_Object *o)
{
  Dwg_Object_BLOCK_HEADER *h;
  const char *n;
  if (!o || o->fixedtype != DWG_TYPE_BLOCK_HEADER || !o->tio.object
      || !(h = o->tio.object->tio.BLOCK_HEADER))
    return "";
  n = utf8 (h->name);
  if (n[0] == '*' && h->block_entity)
    {
      Dwg_Object *b = dwg_ref_object (&dwg, h->block_entity);
      if (b && b->fixedtype == DWG_TYPE_BLOCK && b->tio.entity
          && b->tio.entity->tio.BLOCK && b->tio.entity->tio.BLOCK->name)
        {
          const char *bn = utf8 (b->tio.entity->tio.BLOCK->name);
          if (*bn)
            return bn;
        }
    }
  return n;
}

static const char *block_name (BITCODE_H ref)
{
  Dwg_Object *o;
  if (!ref)
    return "";
  o = ref->obj ? ref->obj : dwg_ref_object (&dwg, ref);
  return header_name (o);
}

static void insert (Dwg_Object *obj, int minsert)
{
  Dwg_Object_Entity *ent = obj->tio.entity;
  BITCODE_3DPOINT ins, sc;
  BITCODE_BE ext;
  double rot;
  BITCODE_H blk;
  int has_attribs;
  if (minsert)
    {
      Dwg_Entity_MINSERT *m = ent->tio.MINSERT;
      ins = m->ins_pt;
      sc = m->scale;
      ext = m->extrusion;
      rot = m->rotation;
      blk = m->block_header;
      has_attribs = m->has_attribs;
    }
  else
    {
      Dwg_Entity_INSERT *m = ent->tio.INSERT;
      ins = m->ins_pt;
      sc = m->scale;
      ext = m->extrusion;
      rot = m->rotation;
      blk = m->block_header;
      has_attribs = m->has_attribs;
    }
  common ("INSERT", ent);
  w_str (2, block_name (blk));
  w_dbl (10, ins.x);
  w_dbl (20, ins.y);
  w_dbl (41, sc.x);
  w_dbl (42, sc.y);
  w_dbl (50, rot * R2D);
  z_dbl (30, ins.z);
  z_dbl (43, sc.z);
  z_ext (ext.x, ext.y, ext.z);
  if (minsert)
    {
      Dwg_Entity_MINSERT *m = ent->tio.MINSERT;
      w_int (70, m->num_cols);
      w_int (71, m->num_rows);
      w_dbl (44, m->col_spacing);
      w_dbl (45, m->row_spacing);
    }
  if (has_attribs)
    {
      w_int (66, 1);
      attribs (obj);
    }
}

/* ACIS gövdeli öğeler. Hepsi 3DSOLID ile aynı alanlarla başlar. 2B kipte
   yalnız adı yazılır (çizim 3B mi sorusu için). SAT ya da SAB verisi
   çözülmüş haliyle 310 kodunda gider; ayrıştırma Dart tarafındadır. */
static void acis (Dwg_Object_Entity *ent, const char *type)
{
  Dwg_Entity_3DSOLID *e = ent->tio._3DSOLID;
  size_t n;
  common (type, ent);
  if (!mode3d || !e || !e->acis_data)
    return;
  if (e->version >= 2 || e->sab_size)
    n = e->sab_size;
  else
    n = strlen ((const char *)e->acis_data);
  if (n > 0 && n < 0x7fffffff)
    w_bytes (310, e->acis_data, n);
}

static void mesh (Dwg_Object_Entity *ent)
{
  Dwg_Entity_MESH *e = ent->tio.MESH;
  BITCODE_BL i;
  common ("MESH", ent);
  if (!mode3d || !e->vertex || !e->faces)
    return;
  w_int (92, e->num_vertex);
  for (i = 0; i < e->num_vertex; i++)
    {
      w_dbl (10, e->vertex[i].x);
      w_dbl (20, e->vertex[i].y);
      w_dbl (30, e->vertex[i].z);
    }
  w_int (93, e->num_faces);
  for (i = 0; i < e->num_faces; i++)
    w_int (90, e->faces[i]);
}

static int is_dimension (unsigned t)
{
  return t == DWG_TYPE_DIMENSION_ORDINATE || t == DWG_TYPE_DIMENSION_LINEAR
         || t == DWG_TYPE_DIMENSION_ALIGNED || t == DWG_TYPE_DIMENSION_ANG3PT
         || t == DWG_TYPE_DIMENSION_ANG2LN || t == DWG_TYPE_DIMENSION_RADIUS
         || t == DWG_TYPE_DIMENSION_DIAMETER;
}

static void entity (Dwg_Object *obj)
{
  Dwg_Object_Entity *ent;
  unsigned t;
  BITCODE_BL i;
  if (!obj || obj->supertype != DWG_SUPERTYPE_ENTITY || !obj->tio.entity)
    return;
  ent = obj->tio.entity;
  t = obj->fixedtype;
  if (!ent->tio.LINE)
    return;

  if (is_dimension (t))
    {
      common ("DIMENSION", ent);
      w_str (2, block_name (ent->tio.DIMENSION_common->block));
      return;
    }

  switch (t)
    {
    case DWG_TYPE_LINE:
      {
        Dwg_Entity_LINE *e = ent->tio.LINE;
        common ("LINE", ent);
        w_dbl (10, e->start.x);
        w_dbl (20, e->start.y);
        w_dbl (11, e->end.x);
        w_dbl (21, e->end.y);
        z_dbl (30, e->start.z);
        z_dbl (31, e->end.z);
        w_thick (e->thickness);
        z_ext (e->extrusion.x, e->extrusion.y, e->extrusion.z);
        break;
      }
    case DWG_TYPE_LWPOLYLINE:
      {
        Dwg_Entity_LWPOLYLINE *e = ent->tio.LWPOLYLINE;
        common ("LWPOLYLINE", ent);
        w_int (70, (e->flag & 512) ? 1 : 0);
        z_dbl (210, e->extrusion.x);
        z_dbl (220, e->extrusion.y);
        w_dbl (230, e->extrusion.z);
        z_dbl (38, e->elevation);
        w_thick (e->thickness);
        for (i = 0; e->points && i < e->num_points; i++)
          {
            w_dbl (10, e->points[i].x);
            w_dbl (20, e->points[i].y);
            if (e->bulges && i < e->num_bulges && e->bulges[i] != 0)
              w_dbl (42, e->bulges[i]);
          }
        break;
      }
    case DWG_TYPE_POLYLINE_2D:
      {
        Dwg_Entity_POLYLINE_2D *e = ent->tio.POLYLINE_2D;
        common ("POLYLINE", ent);
        w_int (70, e->flag);
        z_dbl (30, e->elevation);
        w_thick (e->thickness);
        z_ext (e->extrusion.x, e->extrusion.y, e->extrusion.z);
        vertices (obj, 0);
        break;
      }
    case DWG_TYPE_POLYLINE_3D:
      {
        Dwg_Entity_POLYLINE_3D *e = ent->tio.POLYLINE_3D;
        common ("POLYLINE", ent);
        w_int (70, e->flag | 8);
        vertices (obj, 1);
        break;
      }
    case DWG_TYPE_POLYLINE_PFACE:
      common ("POLYLINE", ent);
      w_int (70, 64);
      vertices (obj, 1);
      break;
    case DWG_TYPE_POLYLINE_MESH:
      common ("POLYLINE", ent);
      w_int (70, ent->tio.POLYLINE_MESH->flag | 16);
      w_int (71, ent->tio.POLYLINE_MESH->num_m_verts);
      w_int (72, ent->tio.POLYLINE_MESH->num_n_verts);
      w_int (73, ent->tio.POLYLINE_MESH->m_density);
      w_int (74, ent->tio.POLYLINE_MESH->n_density);
      vertices (obj, 1);
      break;
    case DWG_TYPE_CIRCLE:
      {
        Dwg_Entity_CIRCLE *e = ent->tio.CIRCLE;
        common ("CIRCLE", ent);
        w_dbl (10, e->center.x);
        w_dbl (20, e->center.y);
        w_dbl (40, e->radius);
        z_dbl (30, e->center.z);
        z_dbl (210, e->extrusion.x);
        z_dbl (220, e->extrusion.y);
        w_dbl (230, e->extrusion.z);
        w_thick (e->thickness);
        break;
      }
    case DWG_TYPE_ARC:
      {
        Dwg_Entity_ARC *e = ent->tio.ARC;
        common ("ARC", ent);
        w_dbl (10, e->center.x);
        w_dbl (20, e->center.y);
        w_dbl (40, e->radius);
        w_dbl (50, e->start_angle * R2D);
        w_dbl (51, e->end_angle * R2D);
        z_dbl (30, e->center.z);
        z_dbl (210, e->extrusion.x);
        z_dbl (220, e->extrusion.y);
        w_dbl (230, e->extrusion.z);
        w_thick (e->thickness);
        break;
      }
    case DWG_TYPE_ELLIPSE:
      {
        Dwg_Entity_ELLIPSE *e = ent->tio.ELLIPSE;
        common ("ELLIPSE", ent);
        w_dbl (10, e->center.x);
        w_dbl (20, e->center.y);
        w_dbl (11, e->sm_axis.x);
        w_dbl (21, e->sm_axis.y);
        w_dbl (40, e->axis_ratio);
        w_dbl (41, e->start_angle);
        w_dbl (42, e->end_angle);
        z_dbl (30, e->center.z);
        z_dbl (31, e->sm_axis.z);
        z_ext (e->extrusion.x, e->extrusion.y, e->extrusion.z);
        break;
      }
    case DWG_TYPE_SPLINE:
      {
        Dwg_Entity_SPLINE *e = ent->tio.SPLINE;
        Dwg_Entity_SPLINE fit;
        int weighted = e->rational || e->weighted;
        common ("SPLINE", ent);
        w_int (70, e->flag);
        w_int (71, e->degree);
        /* Yalnız uydurma noktalı spline: AutoCAD gibi kontrol noktalarını
           hesapla (out_dxf ile aynı), yoksa kırık çizgi görünür. */
        if (!(e->scenario & 1) && e->num_fit_pts
            && spline_from_fit_points (e, &fit))
          {
            for (i = 0; fit.knots && i < fit.num_knots; i++)
              w_dbl (40, fit.knots[i]);
            for (i = 0; fit.ctrl_pts && i < fit.num_ctrl_pts; i++)
              {
                w_dbl (10, fit.ctrl_pts[i].x);
                w_dbl (20, fit.ctrl_pts[i].y);
                z_dbl (30, fit.ctrl_pts[i].z);
              }
            for (i = 0; e->fit_pts && i < e->num_fit_pts; i++)
              {
                w_dbl (11, e->fit_pts[i].x);
                w_dbl (21, e->fit_pts[i].y);
                z_dbl (31, e->fit_pts[i].z);
              }
            break;
          }
        for (i = 0; e->knots && i < e->num_knots; i++)
          w_dbl (40, e->knots[i]);
        for (i = 0; e->ctrl_pts && i < e->num_ctrl_pts; i++)
          {
            w_dbl (10, e->ctrl_pts[i].x);
            w_dbl (20, e->ctrl_pts[i].y);
            z_dbl (30, e->ctrl_pts[i].z);
            if (weighted)
              w_dbl (41, e->ctrl_pts[i].w);
          }
        for (i = 0; e->fit_pts && i < e->num_fit_pts; i++)
          {
            w_dbl (11, e->fit_pts[i].x);
            w_dbl (21, e->fit_pts[i].y);
            z_dbl (31, e->fit_pts[i].z);
          }
        break;
      }
    case DWG_TYPE_SOLID:
    case DWG_TYPE_TRACE:
      {
        /* SOLID ve TRACE aynı yerleşimde. */
        Dwg_Entity_SOLID *e = ent->tio.SOLID;
        common (t == DWG_TYPE_SOLID ? "SOLID" : "TRACE", ent);
        w_dbl (10, e->corner1.x);
        w_dbl (20, e->corner1.y);
        w_dbl (11, e->corner2.x);
        w_dbl (21, e->corner2.y);
        w_dbl (12, e->corner3.x);
        w_dbl (22, e->corner3.y);
        w_dbl (13, e->corner4.x);
        w_dbl (23, e->corner4.y);
        z_dbl (30, e->elevation);
        w_thick (e->thickness);
        z_ext (e->extrusion.x, e->extrusion.y, e->extrusion.z);
        break;
      }
    case DWG_TYPE__3DFACE:
      {
        Dwg_Entity__3DFACE *e = ent->tio._3DFACE;
        common ("3DFACE", ent);
        w_dbl (10, e->corner1.x);
        w_dbl (20, e->corner1.y);
        w_dbl (11, e->corner2.x);
        w_dbl (21, e->corner2.y);
        w_dbl (12, e->corner3.x);
        w_dbl (22, e->corner3.y);
        w_dbl (13, e->corner4.x);
        w_dbl (23, e->corner4.y);
        w_dbl (30, e->corner1.z);
        w_dbl (31, e->corner2.z);
        w_dbl (32, e->corner3.z);
        w_dbl (33, e->corner4.z);
        if (e->invis_flags)
          w_int (70, e->invis_flags);
        break;
      }
    case DWG_TYPE_LEADER:
      {
        Dwg_Entity_LEADER *e = ent->tio.LEADER;
        common ("LEADER", ent);
        for (i = 0; e->points && i < e->num_points; i++)
          {
            w_dbl (10, e->points[i].x);
            w_dbl (20, e->points[i].y);
            z_dbl (30, e->points[i].z);
          }
        break;
      }
    case DWG_TYPE_POINT:
      {
        Dwg_Entity_POINT *e = ent->tio.POINT;
        common ("POINT", ent);
        w_dbl (10, e->x);
        w_dbl (20, e->y);
        z_dbl (30, e->z);
        break;
      }
    case DWG_TYPE_TEXT:
      {
        Dwg_Entity_TEXT *e = ent->tio.TEXT;
        text_like (obj, "TEXT", e->text_value, e->ins_pt, e->alignment_pt,
                   e->height, e->rotation, e->horiz_alignment,
                   e->vert_alignment, e->elevation, e->extrusion);
        break;
      }
    case DWG_TYPE_MTEXT:
      {
        Dwg_Entity_MTEXT *e = ent->tio.MTEXT;
        common ("MTEXT", ent);
        w_str (1, utf8 (e->text));
        w_dbl (10, e->ins_pt.x);
        w_dbl (20, e->ins_pt.y);
        w_dbl (40, e->text_height);
        w_int (71, e->attachment);
        w_dbl (11, e->x_axis_dir.x);
        w_dbl (21, e->x_axis_dir.y);
        z_dbl (30, e->ins_pt.z);
        z_dbl (31, e->x_axis_dir.z);
        z_ext (e->extrusion.x, e->extrusion.y, e->extrusion.z);
        break;
      }
    case DWG_TYPE_INSERT:
      insert (obj, 0);
      break;
    case DWG_TYPE_MINSERT:
      insert (obj, 1);
      break;
    case DWG_TYPE__3DSOLID:
      acis (ent, "3DSOLID");
      break;
    case DWG_TYPE_REGION:
      acis (ent, "REGION");
      break;
    case DWG_TYPE_BODY:
      acis (ent, "BODY");
      break;
    case DWG_TYPE_PLANESURFACE:
    case DWG_TYPE_EXTRUDEDSURFACE:
    case DWG_TYPE_LOFTEDSURFACE:
    case DWG_TYPE_REVOLVEDSURFACE:
    case DWG_TYPE_SWEPTSURFACE:
    case DWG_TYPE_NURBSURFACE:
      acis (ent, "SURFACE");
      break;
    case DWG_TYPE_MESH:
      mesh (ent);
      break;
    default:
      /* Okunamayan öğeler (AEC_WALL, vekil nesneler …) sayılabilsin. */
      if (mode3d && obj->dxfname && t != DWG_TYPE_SEQEND
          && t != DWG_TYPE_BLOCK && t != DWG_TYPE_ENDBLK
          && t != DWG_TYPE_ATTDEF)
        common (obj->dxfname, ent);
      break;
    }
}

static void owned (Dwg_Object *hdr)
{
  Dwg_Object *o = get_first_owned_entity (hdr);
  BITCODE_BL guard = 0;
  while (o && guard++ < dwg.num_objects + 10)
    {
      entity (o);
      o = get_next_owned_block_entity (hdr, o);
    }
}

int main (int argc, char **argv)
{
  Dwg_Object *ms, *ps;
  BITCODE_BL i;
  char ver[7] = { 0 };
  FILE *f;
  int err;

  if (argc == 4 && strcmp (argv[1], "--3d") == 0)
    {
      mode3d = 1;
      argv++;
      argc--;
    }
  if (argc != 3)
    {
      fprintf (stderr, "Kullanım: %s [--3d] GİRDİ.dwg ÇIKTI.bin\n", argv[0]);
      return 2;
    }
  f = fopen (argv[1], "rb");
  if (!f)
    {
      fprintf (stderr, "Dosya açılamadı\n");
      return 2;
    }
  if (fread (ver, 1, 6, f) != 6)
    ver[0] = 0;
  fclose (f);

  memset (&dwg, 0, sizeof (dwg));
  dwg.opts = 0;
  err = dwg_read_file (argv[1], &dwg);
  if (err >= DWG_ERR_CRITICAL)
    {
      fprintf (stderr, "DWG okunamadı (hata 0x%x)\n", err);
      return 3;
    }
  if (dwg.header.version < R_13b1)
    {
      /* R12 ve öncesi: çağıran dwg2dxf'e döner. */
      fprintf (stderr, "Eski DWG sürümü\n");
      return 4;
    }
  is_tu = dwg.header.version >= R_2007;
  ms = dwg_model_space_object (&dwg);
  ps = dwg_paper_space_object (&dwg);
  if (!ms)
    {
      fprintf (stderr, "Model alanı bulunamadı\n");
      return 3;
    }

  out = fopen (argv[2], "wb");
  if (!out)
    {
      fprintf (stderr, "Çıktı yazılamadı\n");
      return 2;
    }
  setvbuf (out, NULL, _IOFBF, 1 << 20);
  fwrite ("SAHADWG1", 1, 8, out);

  w_str (0, "SECTION");
  w_str (2, "HEADER");
  w_str (9, "$ACADVER");
  w_str (1, ver);
  w_str (0, "ENDSEC");

  /* Katmanlar */
  w_str (0, "SECTION");
  w_str (2, "TABLES");
  w_str (0, "TABLE");
  w_str (2, "LAYER");
  for (i = 0; i < dwg.num_objects; i++)
    {
      Dwg_Object *o = &dwg.object[i];
      Dwg_Object_LAYER *l;
      if (o->fixedtype != DWG_TYPE_LAYER || !o->tio.object
          || !o->tio.object->tio.LAYER)
        continue;
      l = o->tio.object->tio.LAYER;
      w_str (0, "LAYER");
      w_str (2, utf8 (l->name));
      w_int (70, l->frozen ? 1 : 0);
      w_color (&l->color, l->off || l->color.index < 0);
    }
  w_str (0, "ENDTAB");
  w_str (0, "ENDSEC");

  /* Bloklar */
  w_str (0, "SECTION");
  w_str (2, "BLOCKS");
  for (i = 0; i < dwg.num_objects; i++)
    {
      Dwg_Object *o = &dwg.object[i];
      Dwg_Object_BLOCK_HEADER *h;
      if (o->fixedtype != DWG_TYPE_BLOCK_HEADER || o == ms || o == ps
          || !o->tio.object || !o->tio.object->tio.BLOCK_HEADER)
        continue;
      h = o->tio.object->tio.BLOCK_HEADER;
      {
        const char *name = header_name (o);
        /* *Paper_Space0 … düzen blokları haritada gösterilmez. */
        if (strncmp (name, "*Paper_Space", 12) == 0
            || strncmp (name, "*PAPER_SPACE", 12) == 0
            || strncmp (name, "*Model_Space", 12) == 0
            || strncmp (name, "*MODEL_SPACE", 12) == 0)
          continue;
        w_str (0, "BLOCK");
        w_str (2, name);
        w_dbl (10, h->base_pt.x);
        w_dbl (20, h->base_pt.y);
        z_dbl (30, h->base_pt.z);
        owned (o);
        w_str (0, "ENDBLK");
      }
    }
  w_str (0, "ENDSEC");

  /* Model alanı */
  w_str (0, "SECTION");
  w_str (2, "ENTITIES");
  owned (ms);
  w_str (0, "ENDSEC");
  w_str (0, "EOF");

  {
    uint16_t end = 0xFFFF;
    fwrite (&end, 2, 1, out);
  }
  if (fclose (out) != 0)
    {
      fprintf (stderr, "Çıktı yazılamadı\n");
      return 2;
    }
  return 0;
}
