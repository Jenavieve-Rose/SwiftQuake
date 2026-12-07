// SPDX-License-Identifier: GPL-2.0-or-later
// Read-only oracle over WinQuake's loaded model structures. Runs in a private test directory.
#include "quakedef.h"

extern int SV_HullPointContents(hull_t *hull, int num, vec3_t p);

// The reference uses the null audio driver. GetWavinfo needs no device.
volatile dma_t *shm;
cvar_t loadas8bit;

static void sound_metadata(FILE *out, char *path) {
    byte *data = COM_LoadTempFile(path);
    wavinfo_t w;
    if (!data) Sys_Error("Missing sound %s", path);
    w = GetWavinfo(path, data, com_filesize);
    fprintf(out, "sound\t%s\t%d\t%d\t%d\t%d\n", path, w.rate, w.width*8, w.samples, w.loopstart);
}

static uint64_t digest;
static void bytes(const byte *p, int n) {
    int i;
    for (i = 0; i < n; ++i) digest = (digest ^ p[i]) * UINT64_C(1099511628211);
}
static void word(uint32_t n) {
    int i;
    for (i = 0; i < 4; ++i) { byte b = (n >> (8*i)) & 255; bytes(&b, 1); }
}
static uint32_t bits(float f) { uint32_t n; memcpy(&n, &f, sizeof(n)); return n; }
static void floats(const float *p, int n) {
    int i;
    for (i = 0; i < n; ++i) word(bits(p[i]));
}
static void alias_data(byte *base, aliashdr_t *header, mdl_t *mdl, maliasskindesc_t *skins) {
    stvert_t *uv = (stvert_t *)(base + header->stverts);
    mtriangle_t *tri = (mtriangle_t *)(base + header->triangles);
    int i, j;
    floats(mdl->scale, 3); floats(mdl->scale_origin, 3); floats(mdl->eyeposition, 3);
    word(bits(mdl->boundingradius)); word(bits(mdl->size));
    for (i = 0; i < mdl->numskins; ++i) {
        int size = mdl->skinwidth * mdl->skinheight;
        if (skins[i].type) {
            maliasskingroup_t *g = (maliasskingroup_t *)(base + skins[i].skin);
            floats((float *)(base + g->intervals), g->numskins);
            for (j = 0; j < g->numskins; ++j) bytes(base + g->skindescs[j].skin, size);
        } else bytes(base + skins[i].skin, size);
    }
    for (i = 0; i < mdl->numverts; ++i) { word(!!uv[i].onseam); word(uv[i].s >> 16); word(uv[i].t >> 16); }
    for (i = 0; i < mdl->numtris; ++i) {
        word(!!tri[i].facesfront);
        for (j = 0; j < 3; ++j) word(tri[i].vertindex[j]);
    }
    for (i = 0; i < mdl->numframes; ++i) {
        maliasframedesc_t *f = header->frames + i;
        bytes(f->bboxmin.v, 3); bytes(f->bboxmax.v, 3);
        if (f->type) {
            maliasgroup_t *g = (maliasgroup_t *)(base + f->frame);
            floats((float *)(base + g->intervals), g->numframes);
            for (j = 0; j < g->numframes; ++j) {
                bytes(g->frames[j].bboxmin.v, 3); bytes(g->frames[j].bboxmax.v, 3);
                bytes(base + g->frames[j].frame, mdl->numverts * sizeof(trivertx_t));
            }
        } else {
            bytes(f->bboxmin.v, 3); bytes(f->bboxmax.v, 3);
            bytes(base + f->frame, mdl->numverts * sizeof(trivertx_t));
        }
    }
}
static void sprite_frame(mspriteframe_t *f) {
    word((int)f->left); word((int)f->up); word(f->width); word(f->height);
    bytes(f->pixels, f->width * f->height);
}

static void model_metadata(FILE *out, char *path) {
    model_t *m = Mod_ForName(path, true);
    int i;
    digest = UINT64_C(14695981039346656037);
    if (m->type == mod_alias) {
        byte *base = Mod_Extradata(m);
        aliashdr_t *header = (aliashdr_t *)base;
        mdl_t *mdl = (mdl_t *)(base + header->model);
        maliasskindesc_t *skins = (maliasskindesc_t *)(base + header->skindesc);
        fprintf(out, "alias\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d", path, mdl->skinwidth,
                mdl->skinheight, mdl->numverts, mdl->numtris, mdl->numskins, mdl->numframes, m->flags, m->synctype);
        for (i = 0; i < mdl->numskins; ++i)
            fprintf(out, "\t%d", skins[i].type ? ((maliasskingroup_t *)(base + skins[i].skin))->numskins : 1);
        for (i = 0; i < mdl->numframes; ++i)
            fprintf(out, "\t%d", header->frames[i].type ? ((maliasgroup_t *)(base + header->frames[i].frame))->numframes : 1);
        alias_data(base, header, mdl, skins);
        fprintf(out, "\naliasData\t%s\t%llu", path, (unsigned long long)digest);
    } else if (m->type == mod_sprite) {
        msprite_t *s = m->cache.data;
        fprintf(out, "sprite\t%s\t%d\t%d\t%d\t%d\t%d", path, s->type, s->maxwidth, s->maxheight, s->numframes, m->synctype);
        for (i = 0; i < s->numframes; ++i)
            fprintf(out, "\t%d", s->frames[i].type ? ((mspritegroup_t *)s->frames[i].frameptr)->numframes : 1);
        word(bits(s->beamlength));
        for (i = 0; i < s->numframes; ++i) {
            if (s->frames[i].type) {
                int j;
                mspritegroup_t *g = (mspritegroup_t *)s->frames[i].frameptr;
                floats(g->intervals, g->numframes);
                for (j = 0; j < g->numframes; ++j) sprite_frame(g->frames[j]);
            } else sprite_frame(s->frames[i].frameptr);
        }
        fprintf(out, "\nspriteData\t%s\t%llu", path, (unsigned long long)digest);
    } else Sys_Error("Expected alias or sprite %s", path);
    fputc('\n', out);
}

void Ref_InspectAssets(void) {
    char path[MAX_QPATH];
    dheader_t *disk;
    model_t *m;
    int leaf_count, i, j;
    FILE *out = fopen("captures/assets.tsv", "wb");
    FILE *models = fopen("models.txt", "r");
    if (!out || !models || !getenv("QUAKE_REFERENCE_MAP")) Sys_Error("Missing asset comparison input");
    snprintf(path, sizeof(path), "maps/%s.bsp", getenv("QUAKE_REFERENCE_MAP"));
    disk = (dheader_t *)COM_LoadTempFile(path);
    if (!disk) Sys_Error("Missing map %s", path);
    // WinQuake repurposes numleafs for the visible world count after loading submodels.
    leaf_count = LittleLong(disk->lumps[LUMP_LEAFS].filelen) / sizeof(dleaf_t);
    m = Mod_ForName(path, true);
    fprintf(out, "counts\t%d\t%d\t%d\t%d\n", m->numsurfaces, leaf_count, m->numsubmodels, m->numtextures);
    for (i = 0; i < m->numsurfaces; ++i) {
        msurface_t *s = m->surfaces + i;
        fprintf(out, "face\t%d", i);
        for (j = 0; j < s->numedges; ++j) {
            int edge = m->surfedges[s->firstedge + j];
            fprintf(out, "\t%d", m->edges[abs(edge)].v[edge < 0]);
        }
        fputc('\n', out);
    }
    for (i = 0; i <= m->numleafs; ++i) {
        mleaf_t *leaf = m->leafs + i;
        byte *vis = Mod_LeafPVS(leaf, m);
        vec3_t point;
        fprintf(out, "pvs\t%d\t", i);
        for (j = 0; j < (m->numleafs + 7)/8; ++j) fprintf(out, "%02x", vis[j]);
        for (j = 0; j < 3; ++j) point[j] = (leaf->minmaxs[j] + leaf->minmaxs[3+j]) * 0.5f;
        fprintf(out, "\npoint\t%d\t%ld", i, (long)(Mod_PointInLeaf(point, m) - m->leafs));
        for (j = 0; j < 3; ++j)
            fprintf(out, "\t%d", SV_HullPointContents(m->hulls+j, m->hulls[j].firstclipnode, point));
        fputc('\n', out);
    }
    for (i = 0; i < m->numtextures; ++i) {
        texture_t *t = m->textures[i];
        if (!t) { fprintf(out, "missingTexture\t%d\n", i); continue; }
        fprintf(out, "texture\t%.16s\t%d\t%d\t%d", t->name, i, t->width, t->height);
        for (j = 0; j < MIPLEVELS; ++j) {
            int n = (t->width >> j) * (t->height >> j);
            byte *pixels = (byte *)t + t->offsets[j];
            fprintf(out, "\t%d\t%d\t%d", pixels[0], pixels[n/2], pixels[n-1]);
        }
        fputc('\n', out);
    }
    for (i = 0; i < m->numsubmodels; ++i) {
        dmodel_t *b = m->submodels + i;
        fprintf(out, "brush\t%d\t%d\t%d\t%d", i, b->firstface, b->numfaces, b->visleafs);
        for (j = 0; j < MAX_MAP_HULLS; ++j) fprintf(out, "\t%d", b->headnode[j]);
        for (j = 0; j < 3; ++j) fprintf(out, "\t%u", bits(b->mins[j]));
        for (j = 0; j < 3; ++j) fprintf(out, "\t%u", bits(b->maxs[j]));
        for (j = 0; j < 3; ++j) fprintf(out, "\t%u", bits(b->origin[j]));
        fputc('\n', out);
    }
    while (fgets(path, sizeof(path), models)) {
        path[strcspn(path, "\r\n")] = 0;
        if (strstr(path, ".wav")) sound_metadata(out, path);
        else model_metadata(out, path);
    }
    fclose(models);
    if (fclose(out)) Sys_Error("Could not finish comparison file");
}
