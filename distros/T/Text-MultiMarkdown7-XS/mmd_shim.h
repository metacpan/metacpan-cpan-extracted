#ifndef TEXT_MULTIMARKDOWN_XS_SHIM_H
#define TEXT_MULTIMARKDOWN_XS_SHIM_H

/*
	The XS code talks to libMultiMarkdown7 only through these functions.

	This interface uses only standard C types, so XS.xs never includes
	the library's headers. Everything the library allocates is freed
	in mmd_shim.c, which does not include perl.h: on Windows, perl.h
	redefines malloc and free, so freeing library memory from XS.xs
	could use the wrong allocator.
*/

#include <stddef.h>

typedef struct {
	const char *  name;
	unsigned long value;
} tmx_constant;

/* name/value pairs from the library's enums, ending with a NULL name */
extern const tmx_constant tmx_constants[];

void   tmx_initialize(void);
char * tmx_version(void);
char * tmx_convert(const char * text, size_t len, unsigned long options, size_t * out_len);
void   tmx_free(char * p);

#endif
