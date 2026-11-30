/* fuzz.h - what every fuzz driver shares.
 *
 * A driver is one function, LLVMFuzzerTestOneInput, which is handed bytes
 * nobody thought of and calls one part of the engine with them. It answers 0
 * whatever the engine said. What it must not do is read or write outside
 * its memory, which the sanitizers it is built under watch for, or break a
 * rule the driver holds it to, and then the driver ends the program with
 * abort so that the input is kept.
 *
 * Built with a fuzzer (clang's, -fsanitize=fuzzer, and FUZZ_ENGINE defined)
 * the fuzzer has the main. Built without one the main is here: it is given
 * files and directories of files and puts each to the driver once, which is
 * how a corpus is replayed and how an input that was found is tried again.
 * Given --seeds DIR first, it writes the driver's own seeds into DIR, each a
 * valid input made with the engine, and puts nothing to the driver.
 *
 * There is no perl here, so the hash, the derivation and the seal are taken
 * from the sources of Crypt::Symmetric::Primitives, which a driver is built
 * beside, as the harness is. */
#ifndef PICLOCK_FUZZ_H
#define PICLOCK_FUZZ_H

/* Before any header of the system's: it asks for a file's place to be
 * counted in 64 bits where that has to be asked for. */
#include "piclock/config.h"

#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "piclock/piclock.h"
#include "piclock/primitives.h"

#include "symprim/symprim.h"
#include "symprim/abi.h"

/* The most bytes of a file that are put to a driver. */
#define FUZZ_MOST ((size_t)1 << 20)

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size);

/* A driver's own seeds, which it has only where the main is here. emit is
 * called once for each. */
#ifndef FUZZ_ENGINE
static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len));
#endif

/* The table of primitives, once. */
static inline void fuzz_ready(void)
{
    static int ready = 0;

    if (!ready) {
        if (piclock_set_primitives(symprim_abi_table()) != PICLOCK_OK)
            abort();
        ready = 1;
    }
}

/* A rule of the driver's own was broken: said, and the program ends where
 * a fuzzer and a sanitizer both keep the input. */
static inline void fuzz_broken(const char *rule)
{
    fprintf(stderr, "fuzz: %s\n", rule);
    abort();
}

/* The bytes of an input, by number: a driver that takes a few bytes of its
 * input for choices reads them through this, and past the end they are 0. */
static inline uint8_t fuzz_byte(const uint8_t *data, size_t size, size_t at)
{
    return at < size ? data[at] : 0;
}

#ifndef FUZZ_ENGINE

static const char *seeds_dir;
static unsigned seeds_written;

static void seed_written(const uint8_t *bytes, size_t len)
{
    char path[1024];
    FILE *file;

    snprintf(path, sizeof path, "%s/seed-%03u", seeds_dir, seeds_written++);
    file = fopen(path, "wb");
    if (!file || fwrite(bytes, 1, len, file) != len || fclose(file) != 0) {
        fprintf(stderr, "cannot write %s\n", path);
        exit(2);
    }
}

static unsigned long file_put(const char *path)
{
    uint8_t *bytes = (uint8_t *)malloc(FUZZ_MOST);
    FILE *file = fopen(path, "rb");
    size_t len;

    if (!bytes || !file) {
        fprintf(stderr, "cannot read %s\n", path);
        exit(2);
    }
    len = fread(bytes, 1, FUZZ_MOST, file);
    fclose(file);
    /* Handed over in memory of exactly its length, so that a read one byte
     * past it is seen. */
    {
        uint8_t *exact = (uint8_t *)malloc(len ? len : 1);

        if (!exact)
            exit(2);
        memcpy(exact, bytes, len);
        (void)LLVMFuzzerTestOneInput(exact, len);
        free(exact);
    }
    free(bytes);
    return 1;
}

int main(int argc, char **argv)
{
    struct stat st;
    struct dirent *entry;
    char path[2048];
    unsigned long put = 0;
    DIR *dir;
    int i;

    if (argc == 3 && strcmp(argv[1], "--seeds") == 0) {
        fuzz_ready();
        seeds_dir = argv[2];
        fuzz_seeds(seed_written);
        printf("%u seeds written to %s\n", seeds_written, seeds_dir);
        return 0;
    }
    for (i = 1; i < argc; i++) {
        if (stat(argv[i], &st) != 0) {
            fprintf(stderr, "cannot read %s\n", argv[i]);
            return 2;
        }
        if (!S_ISDIR(st.st_mode)) {
            put += file_put(argv[i]);
            continue;
        }
        dir = opendir(argv[i]);
        if (!dir) {
            fprintf(stderr, "cannot read %s\n", argv[i]);
            return 2;
        }
        while ((entry = readdir(dir)) != NULL) {
            snprintf(path, sizeof path, "%s/%s", argv[i], entry->d_name);
            if (stat(path, &st) == 0 && S_ISREG(st.st_mode))
                put += file_put(path);
        }
        closedir(dir);
    }
    printf("%lu inputs, and nothing broke\n", put);
    return 0;
}

#endif

#endif
