/*
 * sahadwgw: Saha Elektrik DWG yazıcısı.
 *
 * Haritadaki verileri (çizgiler, yazılar, noktalar) GNU LibreDWG'nin
 * belge oluşturma API'siyle (dwg_new_Document + dwg_add_*) doğrudan DWG
 * olarak yazar. DXF'ten çevirmek (dxf2dwg) yerine boş bir AutoCAD belgesi
 * şablonu kurulur (tablolar, sözlükler, Model/Layout düzenleri), öğeler
 * ona eklenir; LibreDWG'nin güvenilir yazdığı en yeni sürüm olan AutoCAD
 * 2000 (AC1015) biçiminde kaydedilir. AC1015'i AutoCAD 2000-2026, NetCAD,
 * BricsCAD, DraftSight, LibreCAD vb. açar.
 *
 * Kullanım: sahadwgw girdi.txt cikti.dwg
 *
 * Girdi: UTF-8 metin, her satır bir kayıt, alanlar TAB ile ayrılır:
 *   E <minx> <miny> <maxx> <maxy>            kapsam (görünüm)
 *   L <ad> <aci>                             katman (sırası = numarası)
 *   P <katman> <aci|256> <kapalı 0/1> <n> <x1> <y1> ... <xn> <yn>
 *   T <katman> <aci|256> <x> <y> <z> <yükseklik> <açı°> <yatay 0-2> <dikey 0-3> <metin>
 *   O <katman> <aci|256> <x> <y> <z>          nokta
 * aci 256 = katman rengi (BYLAYER).
 *
 * GPL-3.0-or-later (LibreDWG ile aynı).
 */
#include "config.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <dwg.h>
#include <dwg_api.h>
#include "codepages.h"

#ifndef M_PI
#  define M_PI 3.14159265358979323846
#endif

#define MAX_LAYERS 4096

static Dwg_Data *dwg;
static Dwg_Object_BLOCK_HEADER *hdr;
static BITCODE_RLL layer_hdl[MAX_LAYERS];
static int num_layers = 0;

static char *
field (char **p)
{
  char *s = *p, *t;
  if (!s)
    return NULL;
  t = strchr (s, '\t');
  if (t)
    {
      *t = 0;
      *p = t + 1;
    }
  else
    *p = NULL;
  return s;
}

static double
num (char **p)
{
  char *s = field (p);
  return s ? strtod (s, NULL) : 0.0;
}

static void
set_common (Dwg_Object_Entity *ent, int layer, int aci)
{
  if (layer >= 0 && layer < num_layers)
    ent->layer = dwg_add_handleref (dwg, 5, layer_hdl[layer], NULL);
  if (aci >= 0 && aci <= 256)
    ent->color.index = (BITCODE_BS)aci;
}

int
main (int argc, char **argv)
{
  FILE *in;
  char *line = NULL;
  size_t cap = 0;
  ssize_t len;
  int error, n_ent = 0;
  double ext[4] = { 0, 0, 0, 0 };
  int have_ext = 0;
  Dwg_Object *mspace;

  if (argc != 3)
    {
      fprintf (stderr, "Kullanım: %s girdi.txt cikti.dwg\n", argv[0]);
      return 2;
    }
  in = fopen (argv[1], "rb");
  if (!in)
    {
      perror (argv[1]);
      return 2;
    }

  dwg = dwg_new_Document (R_2000, 0 /* metrik */, 0);
  if (!dwg)
    {
      fprintf (stderr, "Belge oluşturulamadı\n");
      return 1;
    }
  dwg->header.codepage = CP_ANSI_1254; /* Türkçe karakterler */
  dwg->header_vars.INSUNITS = 6;       /* metre */
  mspace = dwg_model_space_object (dwg);
  hdr = mspace ? mspace->tio.object->tio.BLOCK_HEADER : NULL;
  if (!hdr)
    {
      fprintf (stderr, "Model alanı yok\n");
      return 1;
    }

  while ((len = getline (&line, &cap, in)) > 0)
    {
      char *p = line, *kind;
      while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r'))
        line[--len] = 0;
      kind = field (&p);
      if (!kind || !*kind)
        continue;
      switch (kind[0])
        {
        case 'E':
          ext[0] = num (&p);
          ext[1] = num (&p);
          ext[2] = num (&p);
          ext[3] = num (&p);
          have_ext = 1;
          break;
        case 'L':
          {
            char *name = field (&p);
            int aci = (int)num (&p);
            Dwg_Object_LAYER *lay;
            Dwg_Object *o;
            if (num_layers >= MAX_LAYERS || !name)
              break;
            if (!strcmp (name, "0"))
              {
                /* Şablondaki "0" katmanı. */
                o = dwg_get_first_object (dwg, DWG_TYPE_LAYER);
                if (o)
                  {
                    o->tio.object->tio.LAYER->color.index = (BITCODE_BS)aci;
                    layer_hdl[num_layers++] = o->handle.value;
                    break;
                  }
              }
            lay = dwg_add_LAYER (dwg, name);
            if (!lay)
              {
                layer_hdl[num_layers++] = 0;
                break;
              }
            lay->color.index = (BITCODE_BS)(aci > 0 && aci < 256 ? aci : 7);
            o = dwg_obj_generic_to_object (lay, &error);
            layer_hdl[num_layers++] = o ? o->handle.value : 0;
          }
          break;
        case 'P':
          {
            int layer = (int)num (&p), aci = (int)num (&p);
            int closed = (int)num (&p), n = (int)num (&p), i;
            dwg_point_2d *pts;
            Dwg_Entity_LWPOLYLINE *pl;
            if (n < 2 || n > 1000000)
              break;
            pts = (dwg_point_2d *)calloc (n, sizeof (dwg_point_2d));
            if (!pts)
              break;
            for (i = 0; i < n; i++)
              {
                pts[i].x = num (&p);
                pts[i].y = num (&p);
              }
            pl = dwg_add_LWPOLYLINE (hdr, n, pts);
            free (pts);
            if (!pl)
              break;
            if (closed)
              pl->flag |= 512; /* kapalı */
            set_common (pl->parent, layer, aci);
            n_ent++;
          }
          break;
        case 'T':
          {
            int layer = (int)num (&p), aci = (int)num (&p);
            dwg_point_3d pt;
            double h, rot;
            int ha, va;
            char *text;
            Dwg_Entity_TEXT *t;
            pt.x = num (&p);
            pt.y = num (&p);
            pt.z = num (&p);
            h = num (&p);
            rot = num (&p);
            ha = (int)num (&p);
            va = (int)num (&p);
            text = p ? p : (char *)"";
            if (!*text)
              break;
            t = dwg_add_TEXT (hdr, text, &pt, h > 0 ? h : 1.0);
            if (!t)
              break;
            t->rotation = rot * M_PI / 180.0;
            t->width_factor = 1.0;
            if (ha > 0 || va > 0)
              {
                t->horiz_alignment = (BITCODE_BS)ha;
                t->vert_alignment = (BITCODE_BS)va;
                t->alignment_pt.x = pt.x;
                t->alignment_pt.y = pt.y;
              }
            set_common (t->parent, layer, aci);
            n_ent++;
          }
          break;
        case 'O':
          {
            int layer = (int)num (&p), aci = (int)num (&p);
            dwg_point_3d pt;
            Dwg_Entity_POINT *o;
            pt.x = num (&p);
            pt.y = num (&p);
            pt.z = num (&p);
            o = dwg_add_POINT (hdr, &pt);
            if (!o)
              break;
            set_common (o->parent, layer, aci);
            n_ent++;
          }
          break;
        default:
          break;
        }
    }
  free (line);
  fclose (in);

  if (have_ext)
    {
      Dwg_Object *vp;
      double w = ext[2] - ext[0], h = ext[3] - ext[1];
      if (w < 1)
        w = 1;
      if (h < 1)
        h = 1;
      dwg->header_vars.EXTMIN.x = ext[0];
      dwg->header_vars.EXTMIN.y = ext[1];
      dwg->header_vars.EXTMAX.x = ext[2];
      dwg->header_vars.EXTMAX.y = ext[3];
      dwg->header_vars.LIMMIN.x = ext[0];
      dwg->header_vars.LIMMIN.y = ext[1];
      dwg->header_vars.LIMMAX.x = ext[2];
      dwg->header_vars.LIMMAX.y = ext[3];
      /* Açılışta çizime yakınlaş: etkin görünüm (*Active VPORT). */
      vp = dwg_get_first_object (dwg, DWG_TYPE_VPORT);
      if (vp)
        {
          Dwg_Object_VPORT *v = vp->tio.object->tio.VPORT;
          v->VIEWCTR.x = (ext[0] + ext[2]) / 2;
          v->VIEWCTR.y = (ext[1] + ext[3]) / 2;
          v->VIEWSIZE = (h > w / 1.6 ? h : w / 1.6) * 1.1;
          v->aspect_ratio = 1.6;
          v->view_width = v->VIEWSIZE * 1.6;
        }
    }

  error = dwg_write_file (argv[2], dwg);
  dwg_free (dwg);
  if (error >= DWG_ERR_CRITICAL)
    {
      fprintf (stderr, "DWG yazılamadı (0x%x)\n", error);
      return 1;
    }
  printf ("%d öğe yazıldı\n", n_ent);
  return 0;
}
