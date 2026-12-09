#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#  include <windows.h>
typedef HMODULE dd_library_handle;
static dd_library_handle dd_crypto_handle = NULL;
static DWORD dd_windows_error = ERROR_SUCCESS;
#else
#  include <dlfcn.h>
typedef void *dd_library_handle;
static dd_library_handle dd_crypto_handle = NULL;
#endif

#ifdef __APPLE__
#  include <mach-o/dyld.h>
#endif

#if defined(__linux__)
#  include <fcntl.h>
#  include <sys/inotify.h>
#  include <unistd.h>
#endif

typedef const void *(*dd_evp_sha256_fn)(void);
typedef int (*dd_pkcs5_pbkdf2_hmac_fn)(const char *, int,
    const unsigned char *, int, int, const void *, int, unsigned char *);

static dd_evp_sha256_fn dd_evp_sha256 = NULL;
static dd_pkcs5_pbkdf2_hmac_fn dd_pkcs5_pbkdf2_hmac = NULL;

/*
 * Load the platform OpenSSL library lazily and resolve only the two stable
 * OpenSSL APIs required by PBKDF2. The handle is intentionally kept open for
 * the interpreter lifetime so cached function pointers remain valid.
 */
static int
dd_load_crypto(void)
{
    if (dd_evp_sha256 && dd_pkcs5_pbkdf2_hmac) {
        return 1;
    }

#ifdef _WIN32
    {
        static const char *names[] = {
            "libcrypto-3-x64.dll", "libcrypto-3.dll",
            "libcrypto-1_1-x64.dll", "libcrypto-1_1.dll", NULL
        };
        int index;
        for (index = 0; names[index]; index++) {
            dd_crypto_handle = LoadLibraryExA(
                names[index], NULL, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
            if (dd_crypto_handle) {
                break;
            }
        }
        if (!dd_crypto_handle) {
            return 0;
        }
        dd_evp_sha256 = (dd_evp_sha256_fn)GetProcAddress(dd_crypto_handle, "EVP_sha256");
        dd_pkcs5_pbkdf2_hmac = (dd_pkcs5_pbkdf2_hmac_fn)GetProcAddress(dd_crypto_handle, "PKCS5_PBKDF2_HMAC");
    }
#else
    {
        static const char *names[] = {
#  ifdef __APPLE__
            "libcrypto.3.dylib", "libcrypto.dylib",
#  else
            "libcrypto.so.3", "libcrypto.so.1.1", "libcrypto.so",
#  endif
            NULL
        };
        const char *prefix = getenv("OPENSSL_PREFIX");
        int index;

#  ifdef __APPLE__
        /*
         * Item 75: decide against the image actually loaded. The
         * system libcrypto on the Mac node loads under its own
         * versioned name (libcrypto.46.dylib, arriving with
         * libssl.48 in the ordinary load graph), which neither an
         * RTLD_DEFAULT resolution nor a bare-name RTLD_NOLOAD probe
         * can see; the fall-through then loaded a second system
         * copy (libcrypto.35.dylib) and the pair aborted the
         * process. So enumerate the loaded images first. A libcrypto
         * found there is the only copy this process may use: serve
         * from its own handle, or report the native path
         * unavailable. A loaded copy vetoes every fresh load - a
         * second copy is never the remedy for an unusable first one.
         */
        {
            const char *loaded_name = NULL;
            uint32_t image_index;
            uint32_t image_count = _dyld_image_count();
            for (image_index = 0; image_index < image_count; image_index++) {
                const char *image_name = _dyld_get_image_name(image_index);
                const char *base;
                if (!image_name) {
                    continue;
                }
                base = strrchr(image_name, '/');
                base = base ? base + 1 : image_name;
                if (strncmp(base, "libcrypto", 9) == 0 && strstr(base, ".dylib")) {
                    loaded_name = image_name;
                    break;
                }
            }
            if (loaded_name) {
                dd_library_handle loaded = dlopen(loaded_name, RTLD_NOW | RTLD_LOCAL | RTLD_NOLOAD);
                if (loaded) {
                    dd_evp_sha256 = (dd_evp_sha256_fn)dlsym(loaded, "EVP_sha256");
                    dd_pkcs5_pbkdf2_hmac = (dd_pkcs5_pbkdf2_hmac_fn)dlsym(loaded, "PKCS5_PBKDF2_HMAC");
                    if (dd_evp_sha256 && dd_pkcs5_pbkdf2_hmac) {
                        dd_crypto_handle = loaded;
                        return 1;
                    }
                    dd_evp_sha256 = NULL;
                    dd_pkcs5_pbkdf2_hmac = NULL;
                    dlclose(loaded);
                }
                return 0;
            }
            /*
             * The miss is also a veto on this platform: no image in
             * the loaded list does not mean no copy is coming - the
             * first copy can sit in dyld's delayed set (libcurl's
             * TLS dependency in the perl binary's startup closure),
             * invisible to the image list and to every probe, and a
             * fresh load here would land the second version beside
             * it when it materialises. So on Apple the native path
             * reports unavailable and the pure-Perl fallback serves;
             * no fresh load runs on any path.
             */
            return 0;
        }
#  endif

#  ifndef __APPLE__
        /*
         * Reuse before loading: if a libcrypto is already loaded in
         * this process (Net::SSLeay's linked copy is the standing
         * case), resolve the two symbols from that image and load
         * nothing. A bare-name dlopen here could land a second,
         * different libcrypto beside the loaded one, and two copies
         * in one process is the dual-load clash macOS aborts on
         * (item 71). The RTLD_DEFAULT resolution covers a copy
         * loaded under any path; the RTLD_NOLOAD probe by name
         * covers one whose symbols stayed local.
         */
        dd_evp_sha256 = (dd_evp_sha256_fn)dlsym(RTLD_DEFAULT, "EVP_sha256");
        dd_pkcs5_pbkdf2_hmac = (dd_pkcs5_pbkdf2_hmac_fn)dlsym(RTLD_DEFAULT, "PKCS5_PBKDF2_HMAC");
        if (dd_evp_sha256 && dd_pkcs5_pbkdf2_hmac) {
            return 1;
        }
        dd_evp_sha256 = NULL;
        dd_pkcs5_pbkdf2_hmac = NULL;
        for (index = 0; names[index]; index++) {
            dd_library_handle loaded = dlopen(names[index], RTLD_NOW | RTLD_LOCAL | RTLD_NOLOAD);
            if (!loaded) {
                continue;
            }
            dd_evp_sha256 = (dd_evp_sha256_fn)dlsym(loaded, "EVP_sha256");
            dd_pkcs5_pbkdf2_hmac = (dd_pkcs5_pbkdf2_hmac_fn)dlsym(loaded, "PKCS5_PBKDF2_HMAC");
            if (dd_evp_sha256 && dd_pkcs5_pbkdf2_hmac) {
                dd_crypto_handle = loaded;
                return 1;
            }
            dd_evp_sha256 = NULL;
            dd_pkcs5_pbkdf2_hmac = NULL;
            dlclose(loaded);
        }

        if (prefix && *prefix) {
            char path[PATH_MAX];
            snprintf(path, sizeof(path), "%s/lib/libcrypto.so", prefix);
            dd_crypto_handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
        }
        for (index = 0; !dd_crypto_handle && names[index]; index++) {
            dd_crypto_handle = dlopen(names[index], RTLD_NOW | RTLD_LOCAL);
        }
        if (!dd_crypto_handle) {
            return 0;
        }
        dd_evp_sha256 = (dd_evp_sha256_fn)dlsym(dd_crypto_handle, "EVP_sha256");
        dd_pkcs5_pbkdf2_hmac = (dd_pkcs5_pbkdf2_hmac_fn)dlsym(dd_crypto_handle, "PKCS5_PBKDF2_HMAC");
#  endif
    }
#endif

    if (!dd_evp_sha256 || !dd_pkcs5_pbkdf2_hmac) {
#ifdef _WIN32
        FreeLibrary(dd_crypto_handle);
        dd_crypto_handle = NULL;
#else
        dlclose(dd_crypto_handle);
        dd_crypto_handle = NULL;
#endif
        dd_evp_sha256 = NULL;
        dd_pkcs5_pbkdf2_hmac = NULL;
        return 0;
    }
    return 1;
}
