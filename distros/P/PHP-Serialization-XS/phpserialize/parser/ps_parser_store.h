/*
 *
 */

#ifndef PS_PARSER_STORE_H_
#define PS_PARSER_STORE_H_

#include <stddef.h>

/**
 * A callback function that returns a pointer to data starting at @p offset and
 * continuing for @p count bytes.
 */
typedef const char* (*chunker_t)(void *userdata, unsigned long offset, size_t count);

/*
 * Initialize a store. The third argument bounds what the store exposes: for
 * buffer-backed stores it is the input length, and for file-backed stores it
 * is a maximum readable length, with SIZE_MAX meaning unlimited.
 */
typedef int (*ps_store_init)(struct ps_parser_state *state, void *data, size_t len);
typedef int (*ps_store_fini)(struct ps_parser_state *state);

extern chunker_t ps_get_chunker(struct ps_parser_state *state);
extern int ps_set_chunker(struct ps_parser_state *state, chunker_t chunker);

#endif

/* vim:set et ts=4 sw=4 syntax=c.doxygen: */

