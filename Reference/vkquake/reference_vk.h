// SPDX-License-Identifier: GPL-2.0-or-later
// Developer-only hooks the vkQuake reference patches call (Reference/vkquake/patches). Defined in capture_vk.c.
#ifndef REFERENCE_VK_H
#define REFERENCE_VK_H
int	   Ref_Rand (void);
double Ref_Time (void);
void   Ref_SpawnEntity (int id, const char *name);
void   Ref_SpawnComplete (void);
void   Ref_QCCall (int slot);
void   Ref_QCWrite (int op, int address, const int *value);
void   Ref_EncounterTouch (int function);
void   Ref_FoundIn (const char *source);
struct qmodel_s;
void   Ref_BrushLoaded (struct qmodel_s *mod);
int	   Ref_WantsSurfaceExtents (void);
#endif
