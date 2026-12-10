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
	else
		Sys_Error ("Unknown QUAKE_REFERENCE_MODE %s", mode ? mode : "(unset)");
	Host_Shutdown ();
	return 0;
}
