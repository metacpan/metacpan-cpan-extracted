#include "cxsa_main.h"

#include "cxsa_locking.h"

/*************************
 * initialization section 
 ************************/

autoxs_hashkey * CXSAccessor_last_hashkey = NULL;
autoxs_hashkey * CXSAccessor_hashkeys = NULL;
HashTable* CXSAccessor_reverse_hashkeys = NULL;

/*************************
 * implementation section
 *************************/

/* implement hash containers */

STATIC
autoxs_hashkey *
_new_hashkey(pTHX_ const char* key, const I32 signed_len) {
  const STRLEN bytelen = (STRLEN)(signed_len < 0 ? -signed_len : signed_len);
  autoxs_hashkey * retval;
  cxa_malloc(retval, 1, autoxs_hashkey);
  retval->next = NULL;
  cxa_malloc(retval->key, bytelen + 1, char);
  cxa_memcpy(retval->key, key, bytelen, char);
  retval->key[bytelen] = '\0';
  retval->len = signed_len;
  PERL_HASH(retval->hash, key, bytelen);

  if (CXSAccessor_last_hashkey != NULL) { /* append to list */
    CXSAccessor_last_hashkey->next = retval;
  }
  else { /* init */
    CXSAccessor_hashkeys = retval;
  }
  CXSAccessor_last_hashkey = retval;

  return retval;
}

#ifdef USE_ITHREADS
STATIC void
_cxsa_unlock_global(pTHX_ void *arg) {
  cxsa_global_lock *lock = (cxsa_global_lock *)arg;
  PERL_UNUSED_CONTEXT;
  CXSA_RELEASE_GLOBAL_LOCK(*lock);
}
#endif

STATIC void
_cxsa_free_shared(pTHX_ void *ptr) {
  PERL_UNUSED_CONTEXT;
  cxa_free(ptr);
}

autoxs_hashkey *
get_hashkey(pTHX_ const char* key, const STRLEN keylen, bool is_utf8) {
  autoxs_hashkey * hashkey;
  const char *use_key = key;
  STRLEN use_len = keylen;
  char *downgraded = NULL;
  I32 signed_len;

  if (keylen > 10000000)
    croak("Hash key length exceeds maximum supported length (10000000)");

  if (is_utf8) {
    const U8 *p = (const U8 *)key;
    bool has_high = FALSE;
    bool can_downgrade = TRUE;
    STRLEN i;

    for (i = 0; i < keylen; ) {
      const U8 b = p[i];
      if (b < 0x80) {
        i++;
      }
      else if ((b == 0xC2 || b == 0xC3) && (i + 1 < keylen) && ((p[i + 1] & 0xC0) == 0x80)) {
        has_high = TRUE;
        i += 2;
      }
      else {
        can_downgrade = FALSE;
        break;
      }
    }

    if (can_downgrade) {
      if (!has_high) {
        is_utf8 = FALSE;
      }
      else {
        STRLEN new_len = 0;
        cxa_malloc(downgraded, keylen, char);
        for (i = 0; i < keylen; ) {
          const U8 b = p[i];
          if (b < 0x80) {
            downgraded[new_len++] = (char)b;
            i++;
          }
          else {
            downgraded[new_len++] = (char)(((b & 0x03) << 6) | (p[i + 1] & 0x3F));
            i += 2;
          }
        }
        use_key = downgraded;
        use_len = new_len;
        is_utf8 = FALSE;
      }
    }
  }

  signed_len = is_utf8 ? -((I32)use_len) : (I32)use_len;

  ENTER;
  if (downgraded != NULL)
    SAVEDESTRUCTOR_X(_cxsa_free_shared, downgraded);

  CXSA_ACQUIRE_GLOBAL_LOCK(CXSAccessor_lock);
#ifdef USE_ITHREADS
  SAVEDESTRUCTOR_X(_cxsa_unlock_global, &CXSAccessor_lock);
#endif

  /* init */
  if (CXSAccessor_reverse_hashkeys == NULL)
    CXSAccessor_reverse_hashkeys = CXSA_HashTable_new(aTHX_ 16, 0.9);

  hashkey = (autoxs_hashkey *) CXSA_HashTable_fetch(CXSAccessor_reverse_hashkeys, use_key, signed_len);
  if (hashkey == NULL) { /* does not exist */
    hashkey = _new_hashkey(aTHX_ use_key, signed_len);
    /* store the new hash key in the reverse lookup table */
    CXSA_HashTable_store(aTHX_ CXSAccessor_reverse_hashkeys, use_key, signed_len, hashkey);
  }

  LEAVE;

  return hashkey;
}

#if (defined(__GNUC__) || defined(__clang__)) && !defined(PERL_IMPLICIT_SYS) && !defined(_WIN32)
static void __attribute__((destructor))
_cxsa_cleanup_shared(void) {
  if (CXSAccessor_reverse_hashkeys != NULL) {
    HashTable * const table = CXSAccessor_reverse_hashkeys;
    CXSAccessor_reverse_hashkeys = NULL;
    if (table->array != NULL) {
      UV i;
      for (i = 0; i < table->size; ++i) {
        HashTableEntry *entry = table->array[i];
        while (entry != NULL) {
          HashTableEntry * const next = entry->next;
          if (entry->key != NULL)
            cxa_free((void *)entry->key);
          cxa_free(entry);
          entry = next;
        }
      }
      cxa_free(table->array);
    }
    cxa_free(table);
  }

  {
    autoxs_hashkey *hk = CXSAccessor_hashkeys;
    CXSAccessor_hashkeys = NULL;
    CXSAccessor_last_hashkey = NULL;
    while (hk != NULL) {
      autoxs_hashkey * const next = hk->next;
      if (hk->key != NULL)
        cxa_free(hk->key);
      cxa_free(hk);
      hk = next;
    }
  }
}
#endif

