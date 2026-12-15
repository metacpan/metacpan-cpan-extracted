#ifndef TEXT_MULTIMARKDOWN6_XS_SHIM_H
#define TEXT_MULTIMARKDOWN6_XS_SHIM_H

/*
	The XS code talks to libMultiMarkdown (MultiMarkdown 6) only
	through these functions.

	This interface uses only standard C types, so XS.xs never includes
	the library's headers. Everything the library allocates is freed
	in mmd6_shim.c, which does not include perl.h: on Windows, perl.h
	redefines malloc and free, so freeing library memory from XS.xs
	could use the wrong allocator.
*/

#include <stddef.h>

typedef struct {
	const char *  name;
	unsigned long value;
} tmx_constant;

/* name/value pairs from the library's enums, ending with a NULL name */
extern const tmx_constant tmx6_constants[];

char * tmx6_version(void);

/* critic is 1 to accept all changes, -1 to reject them, 0 for neither */
char * tmx6_convert(const char * text, size_t len, unsigned long extensions,
	short format, short quotes, short language, int critic, size_t * out_len);

void   tmx6_free(char * p);

#endif
