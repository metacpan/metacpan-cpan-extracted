#ifndef cxsa_hash_table_h_
#define cxsa_hash_table_h_

#ifndef PERL_NO_GET_CONTEXT
#define PERL_NO_GET_CONTEXT
#endif

#include "cxsa_memory.h"

#include "EXTERN.h"
#include "ppport.h"
#include "perl.h"

typedef struct HashTableEntry {
    struct HashTableEntry* next;
    const char* key;
    I32 len;
    void * value;
} HashTableEntry;

typedef struct {
    struct HashTableEntry** array;
    UV size;
    UV items;
    NV threshold;
} HashTable;

/* void * CXSA_HashTable_delete(pTHX_ HashTable* table, const char* key, I32 len); */
void * CXSA_HashTable_fetch(HashTable* table, const char* key, I32 len);
void * CXSA_HashTable_store(pTHX_ HashTable* table, const char* key, I32 len, void * value);
HashTableEntry* CXSA_HashTable_find(HashTable* table, const char* key, I32 len);
HashTable* CXSA_HashTable_new(pTHX_ UV size, NV threshold);
void CXSA_HashTable_clear(pTHX_ HashTable *table, bool do_release_values);
void CXSA_HashTable_free(pTHX_ HashTable* table, bool do_release_values);
void CXSA_HashTable_grow(pTHX_ HashTable* table);

#endif
