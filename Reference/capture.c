// SPDX-License-Identifier: GPL-2.0-or-later
// Reference adapters for the GPL WinQuake engine. Run inside an isolated data root.
#include "quakedef.h"
#include "r_local.h"
#include "d_local.h"
#include <fcntl.h>
#include <sys/time.h>
#include <unistd.h>

qboolean isDedicated = false;
extern qboolean Host_FilterTime(float delta);
extern cvar_t host_framerate;
extern int r_framecount;
static double wall_clock;
static uint32_t random_state = 1, random_calls;
static byte active_palette[768];
static FILE *command_trace;

int Ref_Rand(void) {
    random_state = random_state * 214013u + 2531011u;
    ++random_calls;
    return (random_state >> 16) & 32767;
}
static double real_clock_start;
static double seconds_now(void);
// The injected clock; a network peer runs on real time, since net_main.c waits on it in loops.
double Ref_Time(void) { return real_clock_start ? seconds_now() - real_clock_start : wall_clock; }
void Ref_SetPalette(const byte *palette) { memcpy(active_palette, palette, sizeof(active_palette)); }

static FILE *output(const char *name) {
    char path[128];
    FILE *file;
    snprintf(path, sizeof(path), "captures/%s", name);
    file = fopen(path, "wb");
    if (!file) Sys_Error("Cannot open %s", path);
    return file;
}

static void blob(const char *name, const void *data, size_t size) {
    FILE *file = output(name);
    if (fwrite(data, 1, size, file) != size || fclose(file)) Sys_Error("Cannot write %s", name);
}
// Developer-only observability. Captures never feed the shipping renderer.
static int raster_frame;
static int32_t raster_owner[320*200];
void Ref_RasterSurface(surf_t *s) {
    espan_t *span;
    int id = -1;
    if (!raster_frame) return;
    if (s->data && !(s->flags & SURF_DRAWBACKGROUND)) {
        id = (msurface_t*)s->data - s->entity->model->surfaces;
        if (s->insubmodel) {
            int entity;
            for (entity = 0; entity < cl.num_entities; ++entity)
                if (s->entity == &cl_entities[entity]) break;
            if (entity == cl.num_entities) {
                int i;
                for (i = 0; i < cl.num_statics; ++i)
                    if (s->entity == &cl_static_entities[i]) break;
                if (i == cl.num_statics) Sys_Error("Unrecognized brush entity");
                entity = MAX_EDICTS + i;
            }
            id += 1000000 + 65536 * entity;
        }
    }
    for (span = s->spans; span; span = span->pnext) {
        int i;
        for (i=0; i<span->count; ++i) raster_owner[span->v * 320 + span->u + i] = id;
    }
}
void Ref_RasterStage(const char *stage) {
    char name[80];
    FILE *file;
    int y;
    if (!raster_frame) return;
    snprintf(name,sizeof(name),"frame-%06d.%s.idx",raster_frame,stage);
    file = output(name);
    for (y=0; y<r_refdef.vrect.height; ++y) {
        const byte *row = !strcmp(stage,"screen") ? vid.buffer+y*vid.rowbytes : (byte*)d_viewbuffer+y*screenwidth;
        fwrite(row,1,320,file);
    }
    fclose(file);
    if (!strcmp(stage,"world")) {
        snprintf(name,sizeof(name),"frame-%06d.owners",raster_frame);
        blob(name,raster_owner,320*200*sizeof(int32_t));
    }
    if (!strcmp(stage,"particles")) {
        snprintf(name,sizeof(name),"frame-%06d.z16",raster_frame);
        blob(name,d_pzbuffer,320*200*sizeof(short));
    }
}
static void image(const char *stem) {
    char name[96];
    snprintf(name, sizeof(name), "%s.idx", stem);
    blob(name, vid.buffer, vid.width * vid.height);
    snprintf(name, sizeof(name), "%s.pal", stem);
    blob(name, active_palette, sizeof(active_palette));
}
static void cvars(const char *name) {
    cvar_t *var;
    FILE *file = output(name);
    for (var = cvar_vars; var; var = var->next)
        fprintf(file, "%s\t%s\n", var->name, var->string);
    fclose(file);
}
static void entity_rows(int frame) {
    int i;
    char path[96];
    FILE *file;
    snprintf(path, sizeof(path), "demo-%03d.entities.tsv", frame);
    file = output(path);
    fprintf(file, "id\tmodel\tframe\tskin\torigin_x\torigin_y\torigin_z\tpitch\tyaw\troll\n");
    for (i = 0; i < cl.num_entities; ++i) {
        entity_t *e = &cl_entities[i];
        if (!e->model) continue;
        fprintf(file, "%d\t%s\t%d\t%d\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\n", i,
                e->model->name, e->frame, e->skinnum, e->origin[0], e->origin[1], e->origin[2],
                e->angles[0], e->angles[1], e->angles[2]);
    }
    fclose(file);
}
static FILE *opcodes;
static int packet_number;
static float replay_fraction;
void Ref_DemoFraction(float fraction) {
    replay_fraction = fraction;
}
static FILE *particles;
void Ref_DemoParticle(float *origin, int color) {
    if (particles) fprintf(particles,"%d\t%.9g\t%.9g\t%.9g\n",color,origin[0],origin[1],origin[2]);
}
void Ref_DemoPacket(int size) {
    if (opcodes) fprintf(opcodes, "P %d %d %d\n", ++packet_number, host_framecount+1, size);
}
void Ref_DemoOpcode(int opcode, int offset) {
    if (opcodes) fprintf(opcodes, "%d %d\n", offset, opcode);
}
static void replay_state(int call) {
    char name[64];
    int i, j;
    FILE *f;
    snprintf(name, sizeof(name), "client-%03d.tsv", call);
    f = output(name);
    fprintf(f, "fraction\t%.9g\n", replay_fraction);
    fprintf(f,"state\t%d\t%.17g\t%.17g\t%.17g\t%d\t%d\n", cls.signon,cl.time,cl.mtime[1],cl.mtime[0],cl.viewentity,cl.items);
    for (i=0;i<MAX_LIGHTSTYLES;++i) fprintf(f,"style\t%d\t%s\n",i,cl_lightstyle[i].map);
    for (i=0;i<MAX_CL_STATS;++i) fprintf(f,"stat\t%d\t%d\n",i,cl.stats[i]);
    for (i=0;i<cl.num_entities;++i) {
        entity_t *e = cl_entities+i;
        if (!e->model) continue;
        for (j=1;j<MAX_MODELS && cl.model_precache[j]!=e->model;++j) {}
        fprintf(f,"model\t%d\t%d\n",i,j);
    }
    fprintf(f,"weapon\t%s\t%d", cl.viewent.model?cl.viewent.model->name:"",cl.viewent.frame);
    for (i=0;i<3;++i) fprintf(f,"\t%.9g",cl.viewent.origin[i]);
    for (i=0;i<3;++i) fprintf(f,"\t%.9g",cl.viewent.angles[i]);
    fputc('\n',f); fclose(f);
}
static void demo(void) {
    int call, seen = 0, before;
    const char *mode = getenv("QUAKE_REFERENCE_MODE");
    int compare = mode && !strcmp(mode, "replay");
    FILE *trace = output("demo.clock.tsv");
    if (compare) opcodes = output("opcodes.txt");
    FILE *views = output("demo.views.tsv");
    fprintf(trace, "call\taccepted_host_frame\tdelta_float\thost_time\trng_calls\trng_state\n");
    fprintf(views, "frame\tmap\tsignon\tclient_time\tfov_x\tx\ty\tz\tpitch\tyaw\troll\n");
    for (call = 1; call <= 36000; ++call) {
        const float dt = 1.0f / 60.0f;
        wall_clock += dt;
        before = r_framecount;
        if (compare && (call == 32 || call == 128 || call == 256)) {
            char path[64];
            snprintf(path,sizeof(path),"particles-%03d.tsv",call);
            particles = output(path);
        }
        raster_frame = mode && !strcmp(mode, "software") && (call==32 || call==128 || call==256) ? call : 0;
        if (raster_frame) memset(raster_owner,-1,sizeof(raster_owner));
        Host_Frame(dt);
        if (particles) { fclose(particles); particles = NULL; }
        cls.demonum = -1; // Finish after the explicitly selected recording.
        fprintf(trace, "%d\t%d\t%.9g\t%.17g\t%u\t%u\n", call, host_framecount, dt, host_time, random_calls, random_state);
        if (call == 32 || call == 128 || call == 256) {
            char name[64];
            if (call != host_framecount || before == r_framecount || !cls.demoplayback ||
                cls.signon != SIGNONS || !cl.worldmodel) Sys_Error("Missing rendered demo frame %d", call);
            snprintf(name, sizeof(name), "demo-%03d", call);
            image(name);
            entity_rows(call);
            if (compare) replay_state(call);
            fprintf(views, "%d\t%s\t%d\t%.17g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\n",
                    call, cl.worldmodel->name, cls.signon, cl.time, r_refdef.fov_x,
                    r_refdef.vieworg[0], r_refdef.vieworg[1], r_refdef.vieworg[2],
                    r_refdef.viewangles[0], r_refdef.viewangles[1], r_refdef.viewangles[2]);
            ++seen;
            if (call == 32) cvars("demo.cvars.tsv");
        }
        if (!cls.demoplayback && seen == 3) break;
    }
    fclose(trace);
    fclose(views);
    if (opcodes) { fclose(opcodes); opcodes = NULL; }
    if (seen != 3 || call > 36000) Sys_Error("Incomplete demo replay");
}
static void hull_trace(FILE *file, const char *name, vec3_t start, vec3_t end) {
    hull_t *hull = &cl.worldmodel->hulls[0];
    trace_t tr = {0};
    tr.allsolid = true;
    tr.fraction = 1;
    VectorCopy(end, tr.endpos);
    SV_RecursiveHullCheck(hull, hull->firstclipnode, 0, 1, start, end, &tr);
    fprintf(file, "%s\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%.9g\t%d\t%d\n",
            name, tr.fraction, tr.endpos[0], tr.endpos[1], tr.endpos[2], tr.plane.normal[0],
            tr.plane.normal[1], tr.plane.normal[2], tr.startsolid, tr.allsolid);
}
static void room(void) {
    static byte identity_colormap[64*256];
    byte palette[768];
    struct {int width, height; byte data[256];} ramp;
    vrect_t rect = {0};
    vec3_t start[] = {{0,0,64}, {0,0,8}, {0,0,24}, {64,0,32}};
    vec3_t end[] = {{0,0,-32}, {64,0,8}, {64,0,24}, {64,0,0}};
    const char *names[] = {"floor", "step-front", "above-step", "step-top"};
    FILE *traces;
    int i;
    ramp.width = 256;
    ramp.height = 1;
    for (i = 0; i < 256; ++i) {
        ramp.data[i] = (byte)i;
        palette[3*i] = (byte)i;
        palette[3*i+1] = (byte)(255-i);
        palette[3*i+2] = (byte)(i^85);
    }
    for (i = 0; i < sizeof(identity_colormap); ++i) identity_colormap[i] = (byte)i;
    VID_SetPalette(palette);
    vid.colormap = identity_colormap;
    memset(vid.buffer, 0, vid.width * vid.height);
    Draw_Pic(0, 0, (qpic_t *)&ramp);
    blob("ramp.idx", vid.buffer, 256);
    blob("ramp.pal", active_palette, 768);

    cl_entities[0].model = cl.worldmodel = Mod_ForName("maps/qrefroom.bsp", true);
    R_NewMap();
    Cvar_Set("viewsize", "120");
    Cvar_Set("r_drawviewmodel", "0");
    Cvar_Set("r_drawentities", "0");
    r_refdef.fov_x = 90;
    rect.width = vid.width;
    rect.height = vid.height;
    R_ViewChanged(&rect, 0, vid.aspect);
    r_refdef.vieworg[0] = -72;
    r_refdef.vieworg[1] = -48;
    r_refdef.vieworg[2] = 48;
    r_refdef.viewangles[0] = 10;
    r_refdef.viewangles[1] = 18;
    memset(vid.buffer, 0, vid.width * vid.height);
    R_RenderView();
    image("room");
    traces = output("room.traces.tsv");
    fprintf(traces, "name\tfraction\tx\ty\tz\tnx\tny\tnz\tstartsolid\tallsolid\n");
    for (i = 0; i < 4; ++i) hull_trace(traces, names[i], start[i], end[i]);
    fclose(traces);
}
static void mark(void) {
    int i;
    for (i=1; i<Cmd_Argc(); ++i) fprintf(command_trace,"%s%s",i==1 ? "" : "|",Cmd_Argv(i));
    fputc('\n', command_trace);
}
void Ref_RegisterCommands(void) {
    const char *mode = getenv("QUAKE_REFERENCE_MODE");
    if (mode && !strcmp(mode, "host")) Cmd_AddCommand("refmark", mark);
}
static void console_fixture(void);
static void host_fixtures(void) {
    const float dt[] = {0.004f,0.004f,0.008f,0.001f,0.25f,0.0001f,0.02f};
    int i, accepted;
    FILE *file = output("host-time.tsv");
    fprintf(file, "step\tdelta\ttimedemo\toverride\taccepted\trealtime\tlast_frametime\n");
    for (i=0; i<7; ++i) {
        cls.timedemo = i==5;
        host_framerate.value = i==6 ? 0.125f : 0;
        accepted = Host_FilterTime(dt[i]);
        fprintf(file,"%d\t%.9g\t%d\t%.9g\t%d\t%.17g\t%.17g\n",i,dt[i],cls.timedemo, host_framerate.value,accepted,realtime,host_frametime);
    }
    fclose(file);
    command_trace = output("commands.txt");
    Cbuf_InsertText("refmark first;alias qref \"refmark middle;wait;refmark resumed\"\nqref\nrefmark \"last;quoted\"\nwait\n");
    Cbuf_Execute();
    fputs("-- next host frame --\n",command_trace);
    Cbuf_Execute();
    fclose(command_trace);
    console_fixture();
}

// The console trace: Engine/Tests/QuakeHostTests/Fixtures/console-steps.txt replayed through the real
// console, key and button code. Every Con_Printf goes to console.txt, followed after each frame by the
// buttons that are held or have impulses and the values of the four variables the Swift host registers.
static FILE *console_trace;
void Ref_ConsolePrint(const char *text) {
    if (console_trace) fputs(text, console_trace);
}
extern kbutton_t in_mlook, in_klook, in_left, in_right, in_forward, in_back, in_lookup, in_lookdown;
extern kbutton_t in_moveleft, in_moveright, in_strafe, in_speed, in_use, in_jump, in_attack, in_up, in_down;
extern cvar_t sensitivity, volume, bgmvolume;
extern sizebuf_t cmd_text;
extern void *cmd_alias;
static void console_frame_state(int frame) {
    struct { const char *name; kbutton_t *button; } buttons[] = {
        {"moveup", &in_up}, {"movedown", &in_down}, {"left", &in_left}, {"right", &in_right},
        {"forward", &in_forward}, {"back", &in_back}, {"lookup", &in_lookup}, {"lookdown", &in_lookdown},
        {"strafe", &in_strafe}, {"moveleft", &in_moveleft}, {"moveright", &in_moveright}, {"speed", &in_speed},
        {"attack", &in_attack}, {"use", &in_use}, {"jump", &in_jump}, {"klook", &in_klook}, {"mlook", &in_mlook},
    };
    cvar_t *variables[] = {&host_framerate, &sensitivity, &volume, &bgmvolume};
    int i;
    fprintf(console_trace, "-- frame %d\n", frame);
    for (i = 0; i < (int)(sizeof(buttons) / sizeof(buttons[0])); ++i) {
        kbutton_t *b = buttons[i].button;
        if (b->state || b->down[0] || b->down[1])
            fprintf(console_trace, "button %s %d %d %d\n", buttons[i].name, b->state, b->down[0], b->down[1]);
    }
    for (i = 0; i < 4; ++i)
        fprintf(console_trace, "value %s %.9g\n", variables[i]->name, variables[i]->value);
}
static void console_fixture(void) {
    static char *arguments[64];
    static char argument_text[1024];
    char line[4096];
    int frame = 0;
    FILE *steps = fopen("console-steps.txt", "rb");
    if (!steps) Sys_Error("Cannot open console-steps.txt");
    SZ_Clear(&cmd_text);  // Drop the pending "exec quake.rc" so only the steps run.
    cmd_alias = NULL;
    // snd_null.c defines these without registering them; the real sound code registers both.
    if (!Cvar_FindVar("volume")) Cvar_RegisterVariable(&volume);
    if (!Cvar_FindVar("bgmvolume")) Cvar_RegisterVariable(&bgmvolume);
    Cvar_Set("host_framerate", "0");  // host_fixtures assigned its value directly.
    console_trace = output("console.txt");
    while (fgets(line, sizeof(line), steps)) {
        line[strcspn(line, "\n")] = 0;
        if (!line[0] || line[0] == '#') continue;
        if (!strncmp(line, "text ", 5)) {
            Cbuf_AddText(line + 5);
            Cbuf_AddText("\n");
        } else if (!strncmp(line, "args", 4)) {
            char *word;
            com_argc = 0;
            arguments[com_argc++] = "quake";
            strcpy(argument_text, line + 4);
            for (word = strtok(argument_text, " "); word && com_argc < 63; word = strtok(NULL, " "))
                arguments[com_argc++] = word;
            com_argv = arguments;
        } else if (!strncmp(line, "key ", 4)) {
            int key;
            char state[8];
            if (sscanf(line + 4, "%d %7s", &key, state) != 2) Sys_Error("Bad key step: %s", line);
            key_dest = key_game;
            con_forcedup = false;
            Key_Event(key, !strcmp(state, "down"));
        } else if (!strcmp(line, "frame")) {
            Cbuf_Execute();
            console_frame_state(++frame);
        } else Sys_Error("Unknown console step: %s", line);
    }
    fclose(steps);
    fclose(console_trace);
    console_trace = NULL;
}
static FILE *spawn_trace, *spawn_calls;
void Ref_QCCall(int slot) {
    if (spawn_calls) fprintf(spawn_calls,"call %d\n",slot);
}
void Ref_QCWrite(int op, int address, const int *value) {
    int entity,field;
    if (!spawn_calls) return;
    entity=address/pr_edict_size;
    field=(address%pr_edict_size-(int)offsetof(edict_t,v))/4;
    fprintf(spawn_calls,"write %d %d %d ",op,entity,field);
    if (op==OP_STOREP_S) fputs(pr_strings+*value,spawn_calls);
    else if (op==OP_STOREP_ENT) fprintf(spawn_calls,"%d",*value/pr_edict_size);
    else if (op==OP_STOREP_V) fprintf(spawn_calls,"%u,%u,%u",(unsigned)value[0],(unsigned)value[1],(unsigned)value[2]);
    else fprintf(spawn_calls,"%u",(unsigned)*value);
    fputc('\n',spawn_calls);
}
static void spawn_value(const char *prefix, ddef_t *def, int *base) {
    int type=def->type & ~DEF_SAVEGLOBAL;
    int *v=base+def->ofs;
    fprintf(spawn_trace,"%s %s=",prefix,pr_strings+def->s_name);
    if (type==ev_string) fprintf(spawn_trace,"%s",pr_strings+*v);
    else if (type==ev_entity) fprintf(spawn_trace,"%d",*v/pr_edict_size);
    else if (type==ev_vector) fprintf(spawn_trace,"%u,%u,%u",(unsigned)v[0],(unsigned)v[1],(unsigned)v[2]);
    else fprintf(spawn_trace,"%u",(unsigned)*v);
    fputc('\n',spawn_trace);
}
void Ref_SpawnEntity(int id, const char *name) {
    if (spawn_trace) fprintf(spawn_trace,"entity %d %s\n",id,name);
}
void Ref_SpawnComplete(void) {
    int i;
    if (!spawn_trace) return;
    for (i=1;i<MAX_MODELS && sv.model_precache[i];i++) fprintf(spawn_trace,"model %s\n",sv.model_precache[i]);
    for (i=1;i<MAX_SOUNDS && sv.sound_precache[i];i++) fprintf(spawn_trace,"sound %s\n",sv.sound_precache[i]);
    if (spawn_calls) {
        int ch,j;
        rewind(spawn_calls);
        while ((ch=fgetc(spawn_calls))!=EOF) fputc(ch,spawn_trace);
        fclose(spawn_calls);
        for (i=0;i<progs->numglobaldefs;i++) {
            ddef_t *d=&pr_globaldefs[i];
            char *name=pr_strings+d->s_name;
            if ((d->type&DEF_SAVEGLOBAL)||!strcmp(name,"self")||!strcmp(name,"time")||!strcmp(name,"mapname"))
                spawn_value("global",d,(int*)pr_globals);
        }
        for (i=0;i<sv.num_edicts;i++) {
            char prefix[32];
            sprintf(prefix,"field %d",i);
            for (j=0;j<progs->numfielddefs;j++)
                if (pr_strings[pr_fielddefs[j].s_name]) spawn_value(prefix,&pr_fielddefs[j],(int*)&EDICT_NUM(i)->v);
        }
        fputs("signon ",spawn_trace);
        for (i=0;i<sv.signon.cursize;i++) fprintf(spawn_trace,"%02x",sv.signon.data[i]);
        fputc('\n',spawn_trace);
        for (i=0;i<MAX_LIGHTSTYLES;i++)
            if (sv.lightstyles[i]) fprintf(spawn_trace,"style %d=%s\n",i,sv.lightstyles[i]);
    }
    fclose(spawn_trace);
    exit(0);
}
static FILE *route_contacts;
static byte contacted[MAX_EDICTS];
void Ref_EncounterTouch(int function) {
    edict_t *ent;
    const char *name;
    int id;
    if (!route_contacts || strcmp(sv.name,"e1m1") || PROG_TO_EDICT(pr_global_struct->other)!=EDICT_NUM(1)) return;
    ent=PROG_TO_EDICT(pr_global_struct->self);
    id=NUM_FOR_EDICT(ent);
    name=pr_strings+ent->v.classname;
    if (function != ent->v.touch || contacted[id] ||
        (strcmp(name,"button") && strcmp(name,"func_button") && strcmp(name,"trigger_changelevel"))) return;
    contacted[id]=1;
    fprintf(route_contacts,"%d\t%s\n",id,name);
}
static void route(const char *path) {
    FILE *input = fopen(path,"r"), *out = output("route.tsv");
    char header[128];
    float x,y,radius,max_z;
    int tick, leg=0, age=0, finished=0, moving=0;
    route_contacts=output("contacts.tsv");
    if (!input || !fgets(header,sizeof(header),input) || fscanf(input,"%f%f%f%f",&x,&y,&radius,&max_z)!=4)
        Sys_Error("Invalid route");
    fprintf(out,"tick\twaypoint\tx\ty\tz\thealth\tshells\titems\tmap\n");
    for (tick=0;tick<12000;tick++) {
        if (cls.signon==SIGNONS && sv.active) {
            edict_t *player=EDICT_NUM(1);
            float *p=player->v.origin;
            float dx=x-p[0],dy=y-p[1],dist=hypotf(dx,dy);
            fprintf(out,"%d\t%d\t%.9g\t%.9g\t%.9g\t%d\t%d\t%d\t%s\n",tick,leg,p[0],p[1],p[2],
                    (int)player->v.health,(int)player->v.ammo_shells,(int)player->v.items,sv.name);
            if (!strcmp(sv.name,"e1m2")) { fclose(input); fclose(out); fclose(route_contacts); route_contacts=NULL; return; }
            if (!moving) { Cbuf_AddText("+attack\n+forward\n"); moving=1; }
            if (!finished && dist<radius && p[2]<max_z) {
                leg++; age=0;
                finished=fscanf(input,"%f%f%f%f",&x,&y,&radius,&max_z)!=4;
                dx=x-p[0]; dy=y-p[1]; dist=hypotf(dx,dy);
            }
            if (++age > 600) {
                fclose(out);
                Sys_Error("Stalled waypoint %d at %.1f %.1f %.1f",leg,p[0],p[1],p[2]);
            }
            cl.viewangles[YAW]=atan2f(dy,dx)*180/M_PI;
            Cvar_SetValue("cl_forwardspeed",dist<(radius<10?3:12)?0:fminf(320,dist*8));
            Cbuf_AddText(max_z==4096 && age>65 && age%35==0 ? "+jump\n":"-jump\n");
        }
        wall_clock+=1.0f/60;
        Host_Frame(1.0f/60);
    }
    Sys_Error("Route exceeded frame budget");
}
static void encounter(void) {
    FILE *out=output("encounter.tsv");
    int frame,played=0;
    fprintf(out,"tick\tx\ty\tz\thealth\tshells\titems\tmap\n");
    for(frame=0;frame<600 && played<120;frame++) {
        if(cls.signon==SIGNONS && sv.active) {
            edict_t *player=EDICT_NUM(1);
            if (!played) Cbuf_AddText("+forward\n");
            if (played==61) Cbuf_AddText("+attack\n");
            fprintf(out,"%d\t%.9g\t%.9g\t%.9g\t%d\t%d\t%d\t%s\n",played,
                player->v.origin[0],player->v.origin[1],player->v.origin[2],
                (int)player->v.health,(int)player->v.ammo_shells,(int)player->v.items,sv.name);
            played++;
        }
        wall_clock+=1.0f/60;
        Host_Frame(1.0f/60);
    }
    fclose(out);
    if (getenv("QUAKE_SAVE_CHECK")) {
        Cmd_ExecuteString("save original", src_command);
        if (getenv("QUAKE_LOAD_CHECK")) {
            Cmd_ExecuteString("load swift", src_command);
            if (!sv.loadgame || !sv.active) Sys_Error("Swift save did not load");
            Cmd_ExecuteString("save imported", src_command);
        }
    }
    if (played!=120) Sys_Error("Local encounter signon failed");
}
/* Campaign checkpoints (Phase 10): sign on to the map named by `+map`, turn on god mode and let the level settle,
   then move the player into each trigger_secret, each item_sigil and the first trigger_changelevel in edict order,
   20 frames apiece, and press fire twice through the intermission that follows. A row after each step records the
   secrets found, the server flags, the intermission and the level. */
static int campaign_frames(int count) {
    int i;
    for (i=0;i<count;i++) { wall_clock+=1.0f/60; Host_Frame(1.0f/60); }
    return count;
}
static void campaign_row(FILE *out, const char *step, int entity) {
    const char *name = "";
    edict_t *player = EDICT_NUM(1);
    if (entity > 0 && entity < sv.num_edicts && !EDICT_NUM(entity)->free) name = pr_strings + EDICT_NUM(entity)->v.classname;
    fprintf(out,"%s\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n", step, entity, name,
            (int)pr_global_struct->found_secrets, (int)pr_global_struct->total_secrets,
            (int)pr_global_struct->serverflags, cl.intermission, sv.name, (int)player->v.health, (int)player->v.items);
}
static void campaign(void) {
    FILE *out=output("campaign.tsv");
    int frame, targets[64], count=0, i, e;
    static const char *kinds[] = {"trigger_secret", "item_sigil", "trigger_changelevel"};
    fprintf(out,"step\tentity\tclassname\tsecrets\ttotal\tserverflags\tintermission\tmap\thealth\titems\n");
    for (frame=0; frame<600 && !(cls.signon==SIGNONS && sv.active); frame++) campaign_frames(1);
    if (!(cls.signon==SIGNONS && sv.active)) Sys_Error("Campaign signon failed");
    Cbuf_AddText("god\n");
    campaign_frames(10);
    campaign_row(out, "start", 0);
    for (i=0;i<3;i++)
        for (e=1;e<sv.num_edicts && count<64;e++) {
            edict_t *ed = EDICT_NUM(e);
            if (ed->free || strcmp(pr_strings + ed->v.classname, kinds[i])) continue;
            targets[count++] = e;
            if (i==2) break;
        }
    for (i=0;i<count && !cl.intermission;i++) {
        edict_t *player = EDICT_NUM(1), *target = EDICT_NUM(targets[i]);
        if (target->free) { campaign_row(out, "gone", targets[i]); continue; }
        VectorAdd(target->v.absmin, target->v.absmax, player->v.origin);
        VectorScale(player->v.origin, 0.5, player->v.origin);
        SV_LinkEdict(player, true);
        campaign_frames(20);
        if (!sv.active || cls.signon!=SIGNONS) Sys_Error("Campaign stopped at entity %d", targets[i]);
        campaign_row(out, "touch", targets[i]);
    }
    for (i=0;i<2 && cl.intermission;i++) {
        campaign_frames(330);
        Cbuf_AddText("+attack\n");
        campaign_frames(10);
        Cbuf_AddText("-attack\n");
        campaign_frames(60);
        campaign_row(out, "exit", 0);
    }
    fclose(out);
}
static void wire_fixture(FILE *file, const char *name, int flags, int sequence, sizebuf_t *body) {
    unsigned int header = BigLong(flags | (body->cursize + (flags == NETFLAG_CTL ? 4 : 8)));
    unsigned int seq = BigLong(sequence);
    int i;
    fprintf(file, "%s\t", name);
    for (i=0; i<4; ++i) fprintf(file, "%02x", ((byte *)&header)[i]);
    if (flags != NETFLAG_CTL)
        for (i=0; i<4; ++i) fprintf(file, "%02x", ((byte *)&seq)[i]);
    for (i=0; i<body->cursize; ++i) fprintf(file, "%02x", body->data[i]);
    fputc('\n', file);
    SZ_Clear(body);
}

static void wire_fixtures(void) {
    byte storage[MAX_DATAGRAM];
    sizebuf_t body = {0};
    FILE *file = output("wire.tsv");
    body.data = storage;
    body.maxsize = sizeof(storage);
    MSG_WriteByte(&body, CCREQ_CONNECT);
    MSG_WriteString(&body, "QUAKE");
    MSG_WriteByte(&body, NET_PROTOCOL_VERSION);
    wire_fixture(file,"connect",NETFLAG_CTL,0,&body);
    MSG_WriteByte(&body, CCREP_ACCEPT);
    MSG_WriteLong(&body,26001);
    wire_fixture(file,"accept",NETFLAG_CTL,0,&body);
    MSG_WriteByte(&body, CCREP_REJECT);
    MSG_WriteString(&body,"Server is full.");
    wire_fixture(file,"reject",NETFLAG_CTL,0,&body);
    MSG_WriteByte(&body, svc_version);
    MSG_WriteLong(&body, PROTOCOL_VERSION);
    wire_fixture(file,"reliable",NETFLAG_DATA,0x01020304,&body);
    MSG_WriteByte(&body, svc_nop);
    wire_fixture(file,"final",NETFLAG_DATA|NETFLAG_EOM,0x01020305,&body);
    wire_fixture(file,"ack",NETFLAG_ACK,0x01020305,&body);
    MSG_WriteCoord(&body,-12.375f);
    MSG_WriteAngle(&body,270.5f);
    wire_fixture(file,"unreliable",NETFLAG_UNRELIABLE,-1,&body);
    fclose(file);
}

// T8.1: the scripted scene in e1m1-mix.tsv mixed by snd_dma.c and snd_mix.c into the capture DMA buffer.
static sfx_t *mix_sound(const char *name) {
    sfx_t *sound = S_PrecacheSound((char *)name);
    if (!sound) Sys_Error("Cannot load %s", name);
    return sound;
}
static void mix(void) {
    FILE *script = fopen("e1m1-mix.tsv", "r");
    char line[512], kind[16], name[64];
    int frame, entity, channel, volume, attenuation;
    vec3_t origin, angles, forward, right, up;
    if (!script) Sys_Error("Missing e1m1-mix.tsv");
    cl.worldmodel = Mod_ForName("maps/e1m1.bsp", true);
    cl.viewentity = 1;
    host_frametime = 1.0 / 60;
    random_state = 1;
    while (fgets(line, sizeof(line), script)) {
        if (line[0] == '#' || sscanf(line, "%15s", kind) != 1) continue;
        if (!strcmp(kind, "static")) {
            sscanf(line, "%*s %d %63s %f %f %f %d %d", &frame, name, &origin[0], &origin[1], &origin[2],
                   &volume, &attenuation);
            S_StaticSound(mix_sound(name), origin, volume, attenuation);
        } else if (!strcmp(kind, "start")) {
            sscanf(line, "%*s %d %d %d %63s %f %f %f %d %d", &frame, &entity, &channel, name, &origin[0],
                   &origin[1], &origin[2], &volume, &attenuation);
            S_StartSound(entity, channel, mix_sound(name), origin, volume / 255.0, attenuation / 64.0);
        } else if (!strcmp(kind, "stop")) {
            sscanf(line, "%*s %d %d %d", &frame, &entity, &channel);
            S_StopSound(entity, channel);
        } else if (!strcmp(kind, "local")) {
            sscanf(line, "%*s %d %63s", &frame, name);
            S_LocalSound(name);
        } else if (!strcmp(kind, "listener")) {
            sscanf(line, "%*s %d %f %f %f %f %f %f", &frame, &origin[0], &origin[1], &origin[2], &angles[0],
                   &angles[1], &angles[2]);
            AngleVectors(angles, forward, right, up);
            Ref_SetSoundTime(frame * 11025 / 60);
            S_Update(origin, forward, right, up);
        }
    }
    fclose(script);
    blob("mix.raw", Ref_SoundBuffer(), (size_t)paintedtime * 4);
}

// T9.5: a network peer in real time. Console commands arrive on stdin, one a line; the console and
// a `@state <signon> <level>` line at every sign-on or level change go to stdout. EOF shuts down.
static double seconds_now(void) {
    struct timeval now;
    gettimeofday(&now, NULL);
    return now.tv_sec + now.tv_usec / 1e6;
}
static void netpeer(void) {
    char line[1024], level[64] = "", shown[64] = "?";
    int length = 0, signon = -1;
    double last = 0;
    real_clock_start = seconds_now();
    setvbuf(stdout, NULL, _IOLBF, 0);
    fcntl(0, F_SETFL, fcntl(0, F_GETFL) | O_NONBLOCK);
    for (;;) {
        char c;
        ssize_t got;
        while ((got = read(0, &c, 1)) == 1) {
            if (c != '\n') { if (length < (int)sizeof(line) - 2) line[length++] = c; continue; }
            line[length++] = '\n';
            line[length] = 0;
            Cbuf_AddText(line);
            length = 0;
        }
        // End of input is `Host_Shutdown`: the server and the connection close, then the process ends.
        if (got == 0) { Host_Shutdown(); exit(0); }
        wall_clock = Ref_Time();
        Host_Frame(wall_clock - last);
        last = wall_clock;
        snprintf(level, sizeof(level), "%s", cls.state == ca_connected && cls.signon > 0 && cl.worldmodel ? cl.worldmodel->name : "-");
        if (cls.signon != signon || strcmp(level, shown)) {
            signon = cls.signon;
            strcpy(shown, level);
            printf("@state %d %s\n", signon, shown);
        }
        fflush(stdout);
        usleep(2000);
    }
}

int main(int argc, char **argv) {
    quakeparms_t parms = {0};
    const char *mode = getenv("QUAKE_REFERENCE_MODE");
    parms.memsize = 32 * 1024 * 1024;
    // The original VM represents static and hunk strings as 32-bit relative offsets.
    static union { long double alignment; byte bytes[32*1024*1024]; } spawn_heap;
    parms.membase = mode && (!strcmp(mode,"spawn") || !strcmp(mode,"encounter") || !strcmp(mode,"campaign") || !strcmp(mode,"netpeer")) ? spawn_heap.bytes : calloc(1, parms.memsize);
    if (!parms.membase) Sys_Error("Reference heap unavailable");
    parms.basedir = ".";
    COM_InitArgv(argc, argv);
    parms.argc = com_argc;
    parms.argv = com_argv;
    Host_Init(&parms);
    if (mode && !strcmp(mode, "wire")) wire_fixtures();
    else if (mode && !strcmp(mode, "room")) room();
    else if (mode && !strcmp(mode, "host")) host_fixtures();
    else if (mode && !strcmp(mode, "assets")) Ref_InspectAssets();
    else if (mode && !strcmp(mode, "mix")) mix();
    else if (mode && !strcmp(mode, "netpeer")) netpeer();
    else if (mode && !strcmp(mode,"spawn")) {
        spawn_trace=output("spawn.txt");
        if (getenv("QUAKE_SPAWN_FIELDS")) spawn_calls=tmpfile();
        SV_SpawnServer(getenv("QUAKE_REFERENCE_MAP"));
        return 1;
    }
    else if (mode && !strcmp(mode,"campaign")) campaign();
    else if(mode && !strcmp(mode,"encounter")) {
        const char *path=getenv("QUAKE_ROUTE");
        if (path) route(path); else encounter();
    }
    else demo();
    return 0;
}
