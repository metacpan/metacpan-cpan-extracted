#include "piclock/pixels.h"

#include "piclock/piclock.h"

#include <errno.h>

/* A picture as pixels. The decoders are Image::Pixels', and these are the
 * engine's own three names for the three members of that module's table it
 * calls, so that nothing that draws a picture had to change. Each turns the
 * table's answer into the engine's number, and each answers for itself
 * where there is no table. */

static const imgpix_abi *pixels = NULL;

int piclock_set_pixels(const imgpix_abi *table)
{
    if (table && (table->abi_version < IMGPIX_ABI_VERSION || table->size < sizeof(imgpix_abi)))
        return PICLOCK_E_ARGUMENT;
    pixels = table;
    return PICLOCK_OK;
}

int piclock_pixels_here(void)
{
    return pixels != NULL;
}

const char *piclock_pixels_missing(void)
{
    return "no picture can be shown: Image::Pixels is not installed, or is older than this was built for";
}

/* The table's answers are numbered otherwise than the engine's. An answer
 * the engine has no number for, which a later table might give, is a
 * picture that is not drawn here. */
static int turned(int answer)
{
    switch (answer) {
    case IMGPIX_ABI_OK:
        return PICLOCK_OK;
    case IMGPIX_ABI_E_ARGUMENT:
        return PICLOCK_E_ARGUMENT;
    case IMGPIX_ABI_E_MEMORY:
        return PICLOCK_E_MEMORY;
    case IMGPIX_ABI_E_FILE:
        return PICLOCK_E_FILE;
    default:
        return PICLOCK_E_IMAGE;
    }
}

static void emptied(piclock_pixels *out)
{
    out->width  = 0;
    out->height = 0;
    out->rgba   = NULL;
    out->format = IMGPIX_ABI_UNKNOWN;
}

/* What a refusal leaves: nothing. The table promises as much. Should one
 * ever refuse and leave pixels all the same, they are its own to take back,
 * and are not left for a caller that was told there are none. */
static int refused(int code, piclock_pixels *out)
{
    if (code != PICLOCK_OK) {
        if (out->rgba)
            (pixels->free_pixels)(out);
        emptied(out);
    }
    return code;
}

int piclock_pixels_decode(const uint8_t *bytes, size_t len, uint64_t most, piclock_pixels *out)
{
    if (!out)
        return PICLOCK_E_ARGUMENT;
    emptied(out);
    if (!bytes)
        return PICLOCK_E_ARGUMENT;
    if (!pixels)
        return PICLOCK_E_IMAGE;
    return refused(turned((pixels->decode)(bytes, len, most, out)), out);
}

int piclock_pixels_file(const char *path, uint64_t most, piclock_pixels *out)
{
    int code, why = 0;

    if (!out)
        return PICLOCK_E_ARGUMENT;
    emptied(out);
    if (!path)
        return PICLOCK_E_ARGUMENT;
    if (!pixels)
        return PICLOCK_E_IMAGE;
    code = refused(turned((pixels->decode_file)(path, most, out, &why)), out);
    /* The table does not promise errno across it. It says what the system
     * said, and here that is put where this engine's callers look. */
    if (code == PICLOCK_E_FILE)
        errno = why ? why : EIO;
    return code;
}

void piclock_pixels_free(piclock_pixels *p)
{
    if (!p)
        return;
    if (pixels && p->rgba)
        (pixels->free_pixels)(p);
    emptied(p);
}
