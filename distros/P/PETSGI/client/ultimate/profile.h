#ifndef PETSGI_UCI_PROFILE_H
#define PETSGI_UCI_PROFILE_H

/* Validate a complete, tokenized C64 BASIC page including its load address.
 * Call before copying any bytes into the running BASIC program. */
unsigned char prg_valid(const unsigned char *data, unsigned len);

#endif
