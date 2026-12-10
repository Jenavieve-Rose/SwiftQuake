// SPDX-License-Identifier: GPL-2.0-or-later
// Records whether vkQuake creates a Vulkan instance (2.0 test T11.2). verify_spawn.py builds this into a dylib and
// loads it with DYLD_INSERT_LIBRARIES; the dynamic linker then sends vkQuake's call to vkCreateInstance
// (gl_vidsdl.c GL_InitInstance) here first. Each call appends a line to the file named by QUAKE_VULKAN_PROBE.
#include <stdio.h>
#include <stdlib.h>

typedef int (*create_instance_fn) (const void *info, const void *allocator, void *instance);
int vkCreateInstance (const void *info, const void *allocator, void *instance);

static int probe_vkCreateInstance (const void *info, const void *allocator, void *instance)
{
	const char *path = getenv ("QUAKE_VULKAN_PROBE");
	if (path)
	{
		FILE *file = fopen (path, "a");
		if (file)
		{
			fputs ("vkCreateInstance\n", file);
			fclose (file);
		}
	}
	return vkCreateInstance (info, allocator, instance);
}

__attribute__ ((used)) static struct
{
	const void *replacement;
	const void *replacee;
} interposers[] __attribute__ ((section ("__DATA,__interpose"))) = {
	{(const void *)probe_vkCreateInstance, (const void *)vkCreateInstance},
};
