/*
 * chocolateboy 2009-02-25
 *
 * This is a customised version of the pointer table implementation in sv.c
 *
 * tsee 2009-11-03
 *
 * - Taken from chocolateboy's B-Hooks-OP-Annotation.
 * - Added string-to-PTRV conversion using MurmurHash2.
 * - Converted to storing I32s (Class::XSAccessor indexes of the key name storage)
 *   instead of OP structures (pointers).
 * - Plenty of renaming and prefixing with CXSA_.
 */

#include "cxsa_hash_table.h"

#include "MurmurHashNeutral2.h"

#define CXSA_string_hash(str, len) CXSA_MurmurHashNeutral2(str, len, 12345678)

HashTable*
CXSA_HashTable_new(pTHX_ UV size, NV threshold) {
    HashTable* table;

    if ((size < 2) || (size & (size - 1))) {
        croak("invalid hash table size: expected a power of 2 (>= 2), got %u", (unsigned)size);
    }

    if (!((threshold > 0) && (threshold < 1))) {
        croak("invalid threshold: expected 0.0 < threshold < 1.0, got %f", threshold);
    }

    cxa_zmalloc(table, 1, HashTable);

    table->size = size;
    table->threshold = threshold;
    table->items = 0;

    cxa_zmalloc(table->array, size, HashTableEntry*);

    return table;
}

HashTableEntry*
CXSA_HashTable_find(HashTable* table, const char* key, I32 len) {
    HashTableEntry* entry;
    const STRLEN bytelen = (STRLEN)(len < 0 ? -len : len);
    UV index = CXSA_string_hash(key, (int)bytelen) & (table->size - 1);

    for (entry = table->array[index]; entry; entry = entry->next) {
        if (entry->len == len && memcmp(entry->key, key, bytelen) == 0)
            break;
    }

    return entry;
}

/* currently unused */
/*
void *
CXSA_HashTable_delete(HashTable* table, const char* key, STRLEN len) {
    HashTableEntry *entry, *prev = NULL;
    UV index = CXSA_string_hash(key, len) & (table->size - 1);

    void * retval = NULL;
    for (entry = table->array[index]; entry; prev = entry, entry = entry->next) {
        if (entry->len == len && memcmp(entry->key, key, len) == 0) {

            if (prev) {
                prev->next = entry->next;
            } else {
                table->array[index] = entry->next;
            }

            --(table->items);
            retval = entry->value;
            Safefree(entry->key);
            Safefree(entry);
            break;
        }
    }

    return retval;
}
*/

void *
CXSA_HashTable_fetch(HashTable* table, const char* key, I32 len) {
    HashTableEntry const * const entry = CXSA_HashTable_find(table, key, len);
    return entry ? entry->value : NULL;
}

void *
CXSA_HashTable_store(pTHX_ HashTable* table, const char* key, I32 len, void * value) {
    void * retval = NULL;
    HashTableEntry* entry = CXSA_HashTable_find(table, key, len);

    if (entry) {
        retval = entry->value;
        entry->value = value;
    } else {
        const STRLEN bytelen = (STRLEN)(len < 0 ? -len : len);
        const UV index = CXSA_string_hash(key, (int)bytelen) & (table->size - 1);
        cxa_malloc(entry, 1, HashTableEntry);
        cxa_malloc(entry->key, (bytelen + 1), char);

        cxa_memcpy((char*) entry->key, (char*) key, bytelen, char);
        ((char*) entry->key)[bytelen] = '\0';
        entry->len   = len;
        entry->value = value;
        entry->next  = table->array[index];

        table->array[index] = entry;
        ++(table->items);

        if (((NV)table->items / (NV)table->size) > table->threshold)
            CXSA_HashTable_grow(aTHX_ table);
    }

    return retval;
}

/* double the size of the array */
void
CXSA_HashTable_grow(pTHX_ HashTable* table) {
    HashTableEntry** array = table->array;
    const UV oldsize = table->size;
    UV newsize = oldsize * 2;
    UV i;

    cxa_realloc(array, newsize, HashTableEntry*);
    cxa_memzero(&array[oldsize], newsize - oldsize, HashTableEntry*);

    /*Renew(array, newsize, HashTableEntry*);
    Zero(&array[oldsize], newsize - oldsize, HashTableEntry*);
    */
    table->size = newsize;
    table->array = array;

    for (i = 0; i < oldsize; ++i, ++array) {
        HashTableEntry **current_entry_ptr, **entry_ptr, *entry;

        if (!*array)
            continue;

        current_entry_ptr = array + oldsize;

        for (entry_ptr = array, entry = *array; entry; entry = *entry_ptr) {
            const STRLEN e_bytelen = (STRLEN)(entry->len < 0 ? -entry->len : entry->len);
            UV index = CXSA_string_hash(entry->key, (int)e_bytelen) & (newsize - 1);

            if (index != i) {
                *entry_ptr = entry->next;
                entry->next = *current_entry_ptr;
                *current_entry_ptr = entry;
                continue;
            } else {
                entry_ptr = &entry->next;
            }
        }
    }
}

void
CXSA_HashTable_clear(pTHX_ HashTable *table, bool do_release_values) {
    PERL_UNUSED_CONTEXT;
    if (table && table->items) {
        HashTableEntry** const array = table->array;
        UV riter = table->size - 1;

        do {
            HashTableEntry* entry = array[riter];

            while (entry) {
                HashTableEntry* const temp = entry;
                entry = entry->next;
                if (temp->key)
                    cxa_free((void*)temp->key);
                if (do_release_values) {
                    cxa_free((void*)temp->value);
                }
                cxa_free(temp);
            }

            /* chocolateboy 2008-01-08
             *
             * make sure we clear the array entry, so that subsequent probes fail
             */

            array[riter] = NULL;
        } while (riter--);

        table->items = 0;
    }
}

void
CXSA_HashTable_free(pTHX_ HashTable* table, bool do_release_values) {
    if (table) {
        CXSA_HashTable_clear(aTHX_ table, do_release_values);
        cxa_free(table->array);
        cxa_free(table);
    }
}

