// SPDX-License-Identifier: GPL-2.0-or-later
// The vkQuake reference harness (2.0 chunk 11.5). It replaces vkQuake's main_sdl.c and mirrors Reference/capture.c:
// the same injected clock, the same seeded random generator and the same trace formats, so a vkQuake run can be
// compared byte for byte with a WinQuake run and with quaketool. Developer-only; nothing here ships.
#include "quakedef.h"
#include <stddef.h>

// --- Determinism: the clock and the random generator (Reference/capture.c, Ref_Rand and Ref_Time) ---
static double	wall_clock;
static uint32_t random_state = 1;

int Ref_Rand (void)
{
	random_state = random_state * 214013u + 2531011u;
	return (random_state >> 16) & 32767;
}
double Ref_Time (void)
{
	return wall_clock;
}

static FILE *output (const char *name)
{
	char  path[128];
	FILE *file;
	q_snprintf (path, sizeof (path), "captures/%s", name);
	file = fopen (path, "wb");
	if (!file)
		Sys_Error ("Cannot open %s", path);
	return file;
}

static void frames (int count)
{
	for (int i = 0; i < count; i++)
	{
		wall_clock += 1.0f / 60;
		Host_Frame (1.0f / 60);
	}
}

// --- spawn: SV_SpawnServer's trace, in capture.c's format ---
static FILE *spawn_trace, *spawn_calls;

void Ref_QCCall (int slot)
{
	if (spawn_calls)
		fprintf (spawn_calls, "call %d\n", slot);
}
void Ref_QCWrite (int op, int address, const int *value)
{
	int entity, field;
	if (!spawn_calls)
		return;
	entity = address / qcvm->edict_size;
	field = (address % qcvm->edict_size - (int)offsetof (edict_t, v)) / 4;
	fprintf (spawn_calls, "write %d %d %d ", op, entity, field);
	if (op == OP_STOREP_S)
		fputs (PR_GetString (*value), spawn_calls);
	else if (op == OP_STOREP_ENT)
		fprintf (spawn_calls, "%d", *value / qcvm->edict_size);
	else if (op == OP_STOREP_V)
		fprintf (spawn_calls, "%u,%u,%u", (unsigned)value[0], (unsigned)value[1], (unsigned)value[2]);
	else
		fprintf (spawn_calls, "%u", (unsigned)*value);
	fputc ('\n', spawn_calls);
}
static void spawn_value (const char *prefix, ddef_t *def, int *base)
{
	int	 type = def->type & ~DEF_SAVEGLOBAL;
	int *v = base + def->ofs;
	fprintf (spawn_trace, "%s %s=", prefix, PR_GetString (def->s_name));
	if (type == ev_string)
		fputs (PR_GetString (*v), spawn_trace);
	else if (type == ev_entity)
		fprintf (spawn_trace, "%d", *v / qcvm->edict_size);
	else if (type == ev_vector)
		fprintf (spawn_trace, "%u,%u,%u", (unsigned)v[0], (unsigned)v[1], (unsigned)v[2]);
	else
		fprintf (spawn_trace, "%u", (unsigned)*v);
	fputc ('\n', spawn_trace);
}
void Ref_SpawnEntity (int id, const char *name)
{
	if (spawn_trace)
		fprintf (spawn_trace, "entity %d %s\n", id, name);
}
void Ref_SpawnComplete (void)
{
	int i, j;
	if (!spawn_trace)
		return;
	for (i = 1; i < MAX_MODELS && sv.model_precache[i]; i++)
		fprintf (spawn_trace, "model %s\n", sv.model_precache[i]);
	for (i = 1; i < MAX_SOUNDS && sv.sound_precache[i]; i++)
		fprintf (spawn_trace, "sound %s\n", sv.sound_precache[i]);
	if (spawn_calls)
	{
		int ch;
		rewind (spawn_calls);
		while ((ch = fgetc (spawn_calls)) != EOF)
			fputc (ch, spawn_trace);
		fclose (spawn_calls);
		for (i = 0; i < qcvm->progs->numglobaldefs; i++)
		{
			ddef_t	   *d = &qcvm->globaldefs[i];
			const char *name = PR_GetString (d->s_name);
			if ((d->type & DEF_SAVEGLOBAL) || !strcmp (name, "self") || !strcmp (name, "time") || !strcmp (name, "mapname"))
				spawn_value ("global", d, (int *)qcvm->globals);
		}
		for (i = 0; i < qcvm->num_edicts; i++)
		{
			char prefix[32];
			q_snprintf (prefix, sizeof (prefix), "field %d", i);
			for (j = 0; j < qcvm->progs->numfielddefs; j++)
				if (*PR_GetString (qcvm->fielddefs[j].s_name))
					spawn_value (prefix, &qcvm->fielddefs[j], (int *)&EDICT_NUM (i)->v);
		}
		// vkQuake splits the sign-on into buffers; WinQuake has one. The bytes are compared end to end.
		fputs ("signon ", spawn_trace);
		for (i = 0; i < sv.num_signon_buffers; i++)
			for (j = 0; j < sv.signon_buffers[i]->cursize; j++)
				fprintf (spawn_trace, "%02x", sv.signon_buffers[i]->data[j]);
		fputc ('\n', spawn_trace);
		// The statics and ambient sounds vkQuake queues for prespawn (ledger L04); none when the revert is in.
		for (i = 0; i < sv.num_statics; i++)
		{
			entity_state_t *s = &sv.static_entities[i];
			fprintf (
				spawn_trace, "static model=%u frame=%u colormap=%u skin=%u effects=%u alpha=%u scale=%u colormod=%u,%u,%u", s->modelindex, s->frame,
				s->colormap, s->skin, s->effects, s->alpha, s->scale, s->colormod[0], s->colormod[1], s->colormod[2]);
			fprintf (spawn_trace, " origin=%u,%u,%u", *(unsigned *)&s->origin[0], *(unsigned *)&s->origin[1], *(unsigned *)&s->origin[2]);
			fprintf (spawn_trace, " angles=%u,%u,%u\n", *(unsigned *)&s->angles[0], *(unsigned *)&s->angles[1], *(unsigned *)&s->angles[2]);
		}
		for (i = 0; i < sv.num_ambients; i++)
		{
			struct ambientsound_s *a = &sv.ambientsounds[i];
			fprintf (
				spawn_trace, "ambient sound=%u volume=%u attenuation=%u origin=%u,%u,%u\n", a->soundindex, *(unsigned *)&a->volume,
				*(unsigned *)&a->attenuation, *(unsigned *)&a->origin[0], *(unsigned *)&a->origin[1], *(unsigned *)&a->origin[2]);
		}
		for (i = 0; i < MAX_LIGHTSTYLES; i++)
			if (sv.lightstyles[i])
				fprintf (spawn_trace, "style %d=%s\n", i, sv.lightstyles[i]);
	}
	fclose (spawn_trace);
	exit (0);
}

// --- encounter and campaign: local play at 60 host frames a second (capture.c, encounter and campaign) ---
void Ref_EncounterTouch (int function)
{
	(void)function;
}

static void encounter (void)
{
	FILE *out = output ("encounter.tsv");
	int	  frame, played = 0;
	fprintf (out, "tick\tx\ty\tz\thealth\tshells\titems\tmap\n");
	for (frame = 0; frame < 600 && played < 120; frame++)
	{
		if (cls.signon == SIGNONS && sv.active)
		{
			edict_t *player;
			if (!played)
				Cbuf_AddText ("+forward\n");
			if (played == 61)
				Cbuf_AddText ("+attack\n");
			PR_SwitchQCVM (&sv.qcvm);
			player = EDICT_NUM (1);
			fprintf (
				out, "%d\t%.9g\t%.9g\t%.9g\t%d\t%d\t%d\t%s\n", played, player->v.origin[0], player->v.origin[1], player->v.origin[2], (int)player->v.health,
				(int)player->v.ammo_shells, (int)player->v.items, sv.name);
			PR_SwitchQCVM (NULL);
			played++;
		}
		frames (1);
	}
	fclose (out);
	if (played != 120)
		Sys_Error ("Local encounter signon failed");
}

static void campaign_row (FILE *out, const char *step, int entity)
{
	const char *name = "";
	edict_t	   *player = EDICT_NUM (1);
	if (entity > 0 && entity < qcvm->num_edicts && !EDICT_NUM (entity)->free)
		name = PR_GetString (EDICT_NUM (entity)->v.classname);
	fprintf (
		out, "%s\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n", step, entity, name, (int)pr_global_struct->found_secrets, (int)pr_global_struct->total_secrets,
		(int)pr_global_struct->serverflags, cl.intermission, sv.name, (int)player->v.health, (int)player->v.items);
}

static void campaign (void)
{
	FILE			  *out = output ("campaign.tsv");
	int				   frame, targets[64], count = 0, i, e;
	static const char *kinds[] = {"trigger_secret", "item_sigil", "trigger_changelevel"};
	fprintf (out, "step\tentity\tclassname\tsecrets\ttotal\tserverflags\tintermission\tmap\thealth\titems\n");
	for (frame = 0; frame < 600 && !(cls.signon == SIGNONS && sv.active); frame++)
		frames (1);
	if (!(cls.signon == SIGNONS && sv.active))
		Sys_Error ("Campaign signon failed");
	Cbuf_AddText ("god\n");
	frames (10);
	PR_SwitchQCVM (&sv.qcvm);
	campaign_row (out, "start", 0);
	for (i = 0; i < 3; i++)
		for (e = 1; e < qcvm->num_edicts && count < 64; e++)
		{
			edict_t *ed = EDICT_NUM (e);
			if (ed->free || strcmp (PR_GetString (ed->v.classname), kinds[i]))
				continue;
			targets[count++] = e;
			if (i == 2)
				break;
		}
	for (i = 0; i < count && !cl.intermission; i++)
	{
		edict_t *player = EDICT_NUM (1), *target = EDICT_NUM (targets[i]);
		if (target->free)
		{
			campaign_row (out, "gone", targets[i]);
			continue;
		}
		VectorAdd (target->v.absmin, target->v.absmax, player->v.origin);
		VectorScale (player->v.origin, 0.5, player->v.origin);
		SV_LinkEdict (player, true);
		PR_SwitchQCVM (NULL);
		frames (20);
		PR_SwitchQCVM (&sv.qcvm);
		if (!sv.active || cls.signon != SIGNONS)
			Sys_Error ("Campaign stopped at entity %d", targets[i]);
		campaign_row (out, "touch", targets[i]);
	}
	for (i = 0; i < 2 && cl.intermission; i++)
	{
		PR_SwitchQCVM (NULL);
		frames (330);
		Cbuf_AddText ("+attack\n");
		frames (10);
		Cbuf_AddText ("-attack\n");
		frames (60);
		PR_SwitchQCVM (&sv.qcvm);
		campaign_row (out, "exit", 0);
	}
	PR_SwitchQCVM (NULL);
	fclose (out);
}

// --- paths: where each probe file is found on the search path (2.0 chunk 12.1, T12.1) ---
static char found_in[MAX_OSPATH];

void Ref_FoundIn (const char *source)
{
	q_strlcpy (found_in, source, sizeof (found_in));
}

// One line per probe in QUAKE_PROBES: the path, then the pack or folder COM_FindFile took it from ("-" when absent).
static void paths (void)
{
	FILE *probes = fopen (getenv ("QUAKE_PROBES"), "rb");
	FILE *out = output ("paths.tsv");
	char  line[MAX_OSPATH];
	if (!probes)
		Sys_Error ("QUAKE_PROBES names no readable file");
	while (fgets (line, sizeof (line), probes))
	{
		line[strcspn (line, "\r\n")] = 0;
		if (!*line)
			continue;
		found_in[0] = 0;
		fprintf (out, "%s\t%s\n", line, COM_FileExists (line, NULL) ? found_in : "-");
	}
	fclose (probes);
	fclose (out);
}

// --- bsp: each map as vkQuake loads it, hashed lump by lump (2.0 chunk 12.2, T12.2) ---
// Engine/Sources/quaketool/BSPCapture.swift writes the same lines from the Swift loader: per lump, its record count
// and an FNV-1a hash of its records, with indices as 32-bit integers, floats as their bits, a node child as the node
// number or -1 - leaf, a clip child as the node number or the contents, and a missing offset as -1.
static FILE		  *bsp_out;
static qboolean	   bsp_capturing;
static uint64_t	   bsp_hash;
static const char *bsp_path;

int Ref_WantsSurfaceExtents (void)
{
	return bsp_capturing;
}

static void hash_byte (byte value)
{
	bsp_hash = (bsp_hash ^ value) * 1099511628211ull;
}
static void hash_int (int value)
{
	for (int shift = 0; shift < 32; shift += 8)
		hash_byte ((byte)((uint32_t)value >> shift));
}
static void hash_float (float value)
{
	int bits;
	memcpy (&bits, &value, sizeof (bits));
	hash_int (bits);
}
static void hash_floats (const float *values, int count)
{
	for (int i = 0; i < count; i++)
		hash_float (values[i]);
}
static void lump_begin (void)
{
	bsp_hash = 0xcbf29ce484222325ull;
}
static void lump_end (const char *name, int count)
{
	fprintf (bsp_out, "%s\t%d\t%llx\n", name, count, (unsigned long long)bsp_hash);
}
static void hash_node_child (qmodel_t *mod, mnode_t *child)
{
	if (child->contents < 0)
		hash_int (-1 - (int)((mleaf_t *)child - mod->leafs));
	else
		hash_int ((int)(child - mod->nodes));
}

static void bsp_textures (qmodel_t *mod)
{
	int count = mod->numtextures - 2; // the last two are vkQuake's stand-ins for missing textures
	lump_begin ();
	for (int i = 0; i < count; i++)
	{
		texture_t *texture = mod->textures[i];
		if (!texture)
		{
			hash_int (-1);
			continue;
		}
		size_t length = strnlen (texture->name, 15);
		for (size_t c = 0; c < length; c++)
			hash_byte ((byte)texture->name[c]);
		hash_byte (0);
		hash_int (texture->width);
		hash_int (texture->height);
	}
	lump_end ("textures", count);
	// Mip 0 as vkQuake draws it, from the bytes after the texture's header, then a WAD3 texture's own palette.
	lump_begin ();
	for (int i = 0; i < count; i++)
	{
		texture_t *texture = mod->textures[i];
		if (!texture)
		{
			hash_int (-1);
			continue;
		}
		byte *pixels = (byte *)(texture + 1);
		for (int p = 0; p < texture->width * texture->height; p++)
			hash_byte (pixels[p]);
		if (texture->palette)
		{
			byte *in = pixels + texture->width * texture->height / 64 * 85;
			int	  colors = in[0] | in[1] << 8;
			hash_int (colors);
			for (int c = 0; c < colors * 3; c++)
				hash_byte (in[2 + c]);
		}
	}
	lump_end ("texels", count);
	lump_begin ();
	for (int i = 0; i < mod->numtexinfo; i++)
	{
		mtexinfo_t *info = &mod->texinfo[i];
		hash_floats (info->vecs[0], 4);
		hash_floats (info->vecs[1], 4);
		hash_int (info->tex_idx);
		hash_int (info->flags & TEX_SPECIAL);
	}
	lump_end ("texinfo", mod->numtexinfo);
}

static void bsp_faces (qmodel_t *mod)
{
	lump_begin ();
	for (int i = 0; i < mod->numsurfaces; i++)
	{
		msurface_t *face = &mod->surfaces[i];
		hash_int ((int)(face->plane - mod->planes));
		hash_int ((face->flags & SURF_PLANEBACK) ? 1 : 0);
		hash_int (face->firstedge);
		hash_int (face->numedges);
		hash_int ((int)(face->texinfo - mod->texinfo));
		for (int slot = 0; slot < 4; slot++)
			hash_byte (face->styles[slot]);
		hash_int (face->samples ? (int)((face->samples - mod->lightdata) / 3) : -1);
	}
	lump_end ("faces", mod->numsurfaces);
	lump_begin ();
	for (int i = 0; i < mod->numsurfaces; i++)
	{
		msurface_t *face = &mod->surfaces[i];
		hash_int (face->texturemins[0]);
		hash_int (face->texturemins[1]);
		hash_int (face->extents[0]);
		hash_int (face->extents[1]);
	}
	lump_end ("extents", mod->numsurfaces);
}

static void bsp_trees (qmodel_t *mod)
{
	lump_begin ();
	for (int i = 0; i < mod->numnodes; i++)
	{
		mnode_t *node = &mod->nodes[i];
		hash_int ((int)(node->plane - mod->planes));
		hash_node_child (mod, node->children[0]);
		hash_node_child (mod, node->children[1]);
		hash_floats (node->minmaxs, 6);
		hash_int ((int)node->firstsurface);
		hash_int ((int)node->numsurfaces);
	}
	lump_end ("nodes", mod->numnodes);
	lump_begin ();
	for (int i = 0; i < mod->numleafs; i++)
	{
		mleaf_t *leaf = &mod->leafs[i];
		hash_int (leaf->contents);
		hash_int (leaf->compressed_vis ? (int)(leaf->compressed_vis - mod->visdata) : -1);
		hash_floats (leaf->minmaxs, 6);
		hash_int ((int)(leaf->firstmarksurface - mod->marksurfaces));
		hash_int (leaf->nummarksurfaces);
		for (int channel = 0; channel < 4; channel++)
			hash_byte (leaf->ambient_sound_level[channel]);
	}
	lump_end ("leaves", mod->numleafs);
	lump_begin ();
	for (int i = 0; i < mod->numclipnodes; i++)
	{
		hash_int (mod->clipnodes[i].planenum);
		hash_int (mod->clipnodes[i].children[0]);
		hash_int (mod->clipnodes[i].children[1]);
	}
	lump_end ("clipnodes", mod->numclipnodes);
	lump_begin ();
	for (int i = 0; i < mod->numsubmodels; i++)
	{
		dmodel_t *model = &mod->submodels[i];
		hash_floats (model->mins, 3);
		hash_floats (model->maxs, 3);
		hash_floats (model->origin, 3);
		for (int hull = 0; hull < 4; hull++)
			hash_int (model->headnode[hull]);
		hash_int (model->visleafs);
		hash_int (model->firstface);
		hash_int (model->numfaces);
	}
	lump_end ("models", mod->numsubmodels);
}

// The visibility lump is copied verbatim and its length is not kept, so it is hashed from the file. The RGB lighting
// vkQuake uses (a `.lit` sidecar's or the mono lump expanded) is three bytes for each byte of the lighting lump.
static void bsp_visibility (qmodel_t *mod)
{
	byte *file = COM_LoadFile (mod->name, NULL);
	int	  offset, length, mono;
	if (!file)
		Sys_Error ("Cannot reread %s", mod->name);
	memcpy (&offset, file + 4 + LUMP_VISIBILITY * 8, 4);
	memcpy (&length, file + 8 + LUMP_VISIBILITY * 8, 4);
	lump_begin ();
	for (int i = 0; i < length; i++)
		hash_byte (file[offset + i]);
	lump_end ("visibility", length);
	memcpy (&mono, file + 8 + LUMP_LIGHTING * 8, 4);
	lump_begin ();
	if (mod->lightdata)
		for (int i = 0; i < mono * 3; i++)
			hash_byte (mod->lightdata[i]);
	lump_end ("lighting", mod->lightdata ? mono * 3 : 0);
	Mem_Free (file);
}

// Called by Mod_LoadBrushModel once every lump is loaded, before the submodels split the world model.
void Ref_BrushLoaded (qmodel_t *mod)
{
	if (!bsp_capturing || strcmp (mod->name, bsp_path))
		return;
	const char *format = mod->bspversion == BSP2VERSION_2PSB   ? "2PSB"
						 : mod->bspversion == BSP2VERSION_BSP2 ? "BSP2"
						 : mod->bspversion == BSPVERSION	   ? "bsp29"
															   : "other";
	fprintf (bsp_out, "map\t%s\t%s\n", mod->name, format);
	lump_begin ();
	for (int i = 0; i < mod->numplanes; i++)
	{
		hash_floats (mod->planes[i].normal, 3);
		hash_float (mod->planes[i].dist);
		hash_int (mod->planes[i].type);
	}
	lump_end ("planes", mod->numplanes);
	lump_begin ();
	for (int i = 0; i < mod->numvertexes; i++)
		hash_floats (mod->vertexes[i].position, 3);
	lump_end ("vertices", mod->numvertexes);
	lump_begin ();
	for (int i = 0; i < mod->numedges; i++)
	{
		hash_int ((int)mod->edges[i].v[0]);
		hash_int ((int)mod->edges[i].v[1]);
	}
	lump_end ("edges", mod->numedges);
	lump_begin ();
	for (int i = 0; i < mod->numsurfedges; i++)
		hash_int (mod->surfedges[i]);
	lump_end ("surfedges", mod->numsurfedges);
	lump_begin ();
	for (int i = 0; i < mod->nummarksurfaces; i++)
		hash_int (mod->marksurfaces[i]);
	lump_end ("marksurfaces", mod->nummarksurfaces);
	bsp_textures (mod);
	bsp_faces (mod);
	bsp_trees (mod);
	bsp_visibility (mod);
	fflush (bsp_out);
}

// One block per map named in QUAKE_MAPS. A map that fails to load ends the run with vkQuake's own error.
static void bsp (void)
{
	FILE *maps = fopen (getenv ("QUAKE_MAPS"), "rb");
	char  line[MAX_OSPATH];
	if (!maps)
		Sys_Error ("QUAKE_MAPS names no readable file");
	bsp_out = output ("bsp.tsv");
	bsp_capturing = true;
	while (fgets (line, sizeof (line), maps))
	{
		line[strcspn (line, "\r\n")] = 0;
		if (!*line)
			continue;
		bsp_path = line;
		q_strlcpy (sv.modelname, line, sizeof (sv.modelname)); // so Mod_LoadWadFiles reads the worldspawn's WADs
		if (!Mod_ForName (line, false))
			fprintf (bsp_out, "map\t%s\tfailed\n", line);
	}
	bsp_capturing = false;
	fclose (maps);
	fclose (bsp_out);
}

// --- images: each image as Image_LoadImage decodes it (2.0 chunk 12.5, T12.5) ---
// One line per name in QUAKE_IMAGES (a path without extension): the name, the width, the height, `rgba` or
// `indexed`, and an FNV-1a hash of the decoded pixels; `-` when no file is found, `vkquake.pak` when one is in
// vkQuake's embedded pack. quaketool assets --kind images writes the same from QuakeImages.
static void images (void)
{
	FILE *names = fopen (getenv ("QUAKE_IMAGES"), "rb");
	FILE *out = output ("images.tsv");
	char  line[MAX_OSPATH];
	if (!names)
		Sys_Error ("QUAKE_IMAGES names no readable file");
	while (fgets (line, sizeof (line), names))
	{
		line[strcspn (line, "\r\n")] = 0;
		if (!*line)
			continue;
		qboolean embedded = false;
		for (const char **ext = (const char *[]){"png", "tga", "jpg", "pcx", "lmp", NULL}; *ext; ext++)
		{
			found_in[0] = 0;
			if (COM_FileExists (va ("%s.%s", line, *ext), NULL) && strstr (found_in, "vkquake.pak"))
				embedded = true;
		}
		if (embedded)
		{
			fprintf (out, "%s\tvkquake.pak\n", line); // vkQuake's own engine data, which SwiftQuake does not have
			continue;
		}
		int			   width = 0, height = 0;
		enum srcformat format = SRC_RGBA;
		byte		  *data = Image_LoadImage (line, &width, &height, &format, 0);
		if (!data)
		{
			fprintf (out, "%s\t-\n", line);
			continue;
		}
		size_t count = (size_t)width * height * (format == SRC_INDEXED ? 1 : 4);
		lump_begin ();
		for (size_t i = 0; i < count; i++)
			hash_byte (data[i]);
		fprintf (out, "%s\t%d\t%d\t%s\t%llx\n", line, width, height, format == SRC_INDEXED ? "indexed" : "rgba",
				 (unsigned long long)bsp_hash);
		Mem_Free (data);
	}
	fclose (names);
	fclose (out);
}

// --- main: main_sdl.c's start-up without its loop ---
extern int			sv_protocol;		// sv_main.c
extern unsigned int sv_protocol_pext2; // sv_main.c
static quakeparms_t parms;

int main (int argc, char *argv[])
{
	const char *mode = getenv ("QUAKE_REFERENCE_MODE");
	host_parms = &parms;
	parms.basedir = ".";
	parms.argc = argc;
	parms.argv = argv;
	COM_InitArgv (parms.argc, parms.argv);
	isDedicated = (COM_CheckParm ("-dedicated") != 0);
#ifdef USE_SDL3
	if (!SDL_Init (0))
#else
	if (SDL_Init (0) < 0)
#endif
		Sys_Error ("Couldn't init SDL: %s", SDL_GetError ());
	Sys_Init ();
	Host_Init ();
	// The calibration runs vkQuake in protocol 15 without FTE extensions, as WinQuake speaks it (2.0 design,
	// section 5). With extensions on, the server asks the client for them and resends the server info, which
	// delays the sign-on by one frame.
	if (!COM_CheckParm ("-protocol"))
	{
		sv_protocol = PROTOCOL_NETQUAKE;
		sv_protocol_pext2 = 0;
	}
	// Autosave is a vkQuake feature with no WinQuake counterpart; it would add file writes to a run.
	Cvar_Set ("sv_autosave", "0");

	if (mode && !strcmp (mode, "spawn"))
	{
		spawn_trace = output ("spawn.txt");
		if (getenv ("QUAKE_SPAWN_FIELDS"))
			spawn_calls = tmpfile ();
		PR_SwitchQCVM (&sv.qcvm);
		SV_SpawnServer (getenv ("QUAKE_REFERENCE_MAP"));
		return 1; // Ref_SpawnComplete exits; reaching here means the map did not load.
	}
	if (mode && !strcmp (mode, "encounter"))
		encounter ();
	else if (mode && !strcmp (mode, "campaign"))
		campaign ();
	else if (mode && !strcmp (mode, "paths"))
		paths ();
	else if (mode && !strcmp (mode, "bsp"))
		bsp ();
	else if (mode && !strcmp (mode, "images"))
		images ();
	else
		Sys_Error ("Unknown QUAKE_REFERENCE_MODE %s", mode ? mode : "(unset)");
	Host_Shutdown ();
	return 0;
}
