// SPDX-License-Identifier: GPL-2.0-or-later
// Developer-only platform hooks. No engine state is shared with Swift.
#include <stdlib.h>
#include <stdint.h>
#include <stddef.h>
void Ref_RegisterCommands(void);
int Ref_Rand(void);
void Ref_SetPalette(const unsigned char *rgb);
double Ref_Time(void);
#define rand Ref_Rand
void Ref_InspectAssets(void);
void Ref_DemoPacket(int size);
void Ref_DemoOpcode(int opcode, int offset);
void Ref_DemoParticle(float *origin, int color);
void Ref_DemoFraction(float fraction);
struct surf_s;
void Ref_RasterSurface(struct surf_s *surface);
void Ref_RasterStage(const char *stage);
void Ref_SpawnEntity(int id, const char *name);
void Ref_SpawnComplete(void);
void Ref_QCCall(int slot);
void Ref_QCWrite(int op, int address, const int *value);
void Ref_EncounterTouch(int function);
void Ref_ConsolePrint(const char *text);
int Ref_SoundEnabled(void);
void Ref_SetSoundTime(int frames);
const unsigned char *Ref_SoundBuffer(void);
