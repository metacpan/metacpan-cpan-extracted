#ifndef PETSGI_UCI_NET_H
#define PETSGI_UCI_NET_H

/* Text is ASCII, including errors and the NUL-terminated inputs. */
extern char net_error[40], net_model[40], net_ip[20];
extern unsigned char net_http;       /* HTTP target answered IDENTIFY */
extern unsigned char net_body[4097]; /* binary data plus trailing zero */
extern unsigned net_len;

#ifdef PETSGI_LOADER
extern char prg_host[64], prg_authority[70];
extern unsigned prg_port;
#endif

/* Returns 1 when a configured network interface is available. */
unsigned char net_init(void);

/* GET if post == NULL, otherwise POST 1-160 printable ASCII bytes.
 * Returns the HTTP status, or 0 with net_error and an empty body
 * on transport failure.
 * use_http selects an optional HTTP-target comparison for Hello only. */
int net_request(const char *path, const char *post, unsigned char use_http);

#endif
