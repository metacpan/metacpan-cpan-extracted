MODULE = Data::HashMap::Shared    PACKAGE = Data::HashMap::Shared::I16
PROTOTYPES: DISABLE

SV*
new(SV* class_sv, SV* path_sv, SV* max_entries_sv, SV* lru_max_sv = NULL, SV* ttl_default_sv = NULL, SV* lru_skip_sv = NULL, SV* arena_cap_sv = NULL, SV* file_mode_sv = NULL)
    CODE:
        const char *class = shm_invocant_class(aTHX_ class_sv, "Data::HashMap::Shared::I16");
        uint32_t max_entries = shm_u32_arg(aTHX_ max_entries_sv, "max_entries", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_max = shm_u32_arg(aTHX_ lru_max_sv, "lru_max", "Data::HashMap::Shared::I16", 0);
        uint32_t ttl_default = shm_u32_arg(aTHX_ ttl_default_sv, "ttl_default", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_skip = shm_u32_arg(aTHX_ lru_skip_sv, "lru_skip", "Data::HashMap::Shared::I16", 0);
        uint64_t arena_cap = arena_cap_sv ? shm_count_arg(aTHX_ arena_cap_sv, "arena_cap", "Data::HashMap::Shared::I16") : 0;
        UV file_mode = file_mode_sv ? shm_count_arg(aTHX_ file_mode_sv, "file_mode", "Data::HashMap::Shared::I16") : 0600;
        char errbuf[SHM_ERR_BUFLEN]; const char* path = SHM_WRITE_PATH_ARG(path_sv, "path", "Data::HashMap::Shared::I16", "new"); ShmHandle* map = shm_i16_create(path, (uint32_t)max_entries, (uint32_t)lru_max, (uint32_t)ttl_default, (uint32_t)lru_skip, (uint64_t)arena_cap, shm_file_mode(aTHX_ file_mode, "Data::HashMap::Shared::I16"), errbuf);
        if (!map) croak("Data::HashMap::Shared::I16: %s", errbuf[0] ? errbuf : "unknown error");
        SHM_RETURN_MAP(map, "Data::HashMap::Shared::I16", class);
    OUTPUT:
        RETVAL

SV*
new_sharded(SV* class_sv, SV* path_prefix_sv, SV* num_shards_sv, SV* max_entries_sv, SV* lru_max_sv = NULL, SV* ttl_default_sv = NULL, SV* lru_skip_sv = NULL, SV* arena_cap_sv = NULL, SV* file_mode_sv = NULL)
    CODE:
        const char *class = shm_invocant_class(aTHX_ class_sv, "Data::HashMap::Shared::I16");
        uint32_t max_entries = shm_u32_arg(aTHX_ max_entries_sv, "max_entries", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_max = shm_u32_arg(aTHX_ lru_max_sv, "lru_max", "Data::HashMap::Shared::I16", 0);
        uint32_t ttl_default = shm_u32_arg(aTHX_ ttl_default_sv, "ttl_default", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_skip = shm_u32_arg(aTHX_ lru_skip_sv, "lru_skip", "Data::HashMap::Shared::I16", 0);
        uint64_t arena_cap = arena_cap_sv ? shm_count_arg(aTHX_ arena_cap_sv, "arena_cap", "Data::HashMap::Shared::I16") : 0;
        UV file_mode = file_mode_sv ? shm_count_arg(aTHX_ file_mode_sv, "file_mode", "Data::HashMap::Shared::I16") : 0600;
        uint32_t num_shards = shm_u32_arg(aTHX_ num_shards_sv, "num_shards", "Data::HashMap::Shared::I16", 0);
        const char* path_prefix = SHM_WRITE_PATH_ARG(path_prefix_sv, "path prefix", "Data::HashMap::Shared::I16", "new_sharded");
        char errbuf[SHM_ERR_BUFLEN]; ShmHandle* map = shm_i16_create_sharded(path_prefix, (uint32_t)num_shards, (uint32_t)max_entries, (uint32_t)lru_max, (uint32_t)ttl_default, (uint32_t)lru_skip, (uint64_t)arena_cap, shm_file_mode(aTHX_ file_mode, "Data::HashMap::Shared::I16"), errbuf);
        if (!map) croak("Data::HashMap::Shared::I16: %s", errbuf[0] ? errbuf : "unknown error");
        SHM_RETURN_MAP(map, "Data::HashMap::Shared::I16", class);
    OUTPUT:
        RETVAL


SV*
new_memfd(SV* class_sv, SV* name_sv, SV* max_entries_sv, SV* lru_max_sv = NULL, SV* ttl_default_sv = NULL, SV* lru_skip_sv = NULL, SV* arena_cap_sv = NULL)
    CODE:
        const char *class = shm_invocant_class(aTHX_ class_sv, "Data::HashMap::Shared::I16");
        char errbuf[SHM_ERR_BUFLEN];
        const char* name = SHM_PATH_ARG(name_sv, "name", "Data::HashMap::Shared::I16");
        uint32_t max_entries = shm_u32_arg(aTHX_ max_entries_sv, "max_entries", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_max = shm_u32_arg(aTHX_ lru_max_sv, "lru_max", "Data::HashMap::Shared::I16", 0);
        uint32_t ttl_default = shm_u32_arg(aTHX_ ttl_default_sv, "ttl_default", "Data::HashMap::Shared::I16", 0);
        uint32_t lru_skip = shm_u32_arg(aTHX_ lru_skip_sv, "lru_skip", "Data::HashMap::Shared::I16", 0);
        uint64_t arena_cap = arena_cap_sv ? shm_count_arg(aTHX_ arena_cap_sv, "arena_cap", "Data::HashMap::Shared::I16") : 0;
        ShmHandle* map = shm_i16_create_memfd(name, (uint32_t)max_entries, (uint32_t)lru_max, (uint32_t)ttl_default, (uint32_t)lru_skip, (uint64_t)arena_cap, errbuf);
        if (!map) croak("Data::HashMap::Shared::I16: %s", errbuf[0] ? errbuf : "unknown error");
        SHM_RETURN_MAP(map, "Data::HashMap::Shared::I16", class);
    OUTPUT:
        RETVAL

SV*
new_from_fd(SV* class_sv, int fd)
    CODE:
        const char *class = shm_invocant_class(aTHX_ class_sv, "Data::HashMap::Shared::I16");
        char errbuf[SHM_ERR_BUFLEN];
        SHM_TAINT_CHECK("Data::HashMap::Shared::I16->new_from_fd");
        ShmHandle* map = shm_i16_open_fd(fd, errbuf);
        if (!map) croak("Data::HashMap::Shared::I16: %s", errbuf[0] ? errbuf : "unknown error");
        SHM_RETURN_MAP(map, "Data::HashMap::Shared::I16", class);
    OUTPUT:
        RETVAL

SV*
new_readonly(SV* class_sv, SV* path_sv)
    CODE:
        const char *class = shm_invocant_class(aTHX_ class_sv, "Data::HashMap::Shared::I16");
        char errbuf[SHM_ERR_BUFLEN];
        const char* path = SHM_PATH_ARG(path_sv, "path", "Data::HashMap::Shared::I16");
        if (!path) croak("Data::HashMap::Shared::I16->new_readonly: path is required");
        ShmHandle* map = shm_i16_open_readonly(path, errbuf);
        if (!map) croak("Data::HashMap::Shared::I16: %s", errbuf[0] ? errbuf : "unknown error");
        RETVAL = sv_setref_pv(newSV(0), class, (void*)map);
    OUTPUT:
        RETVAL

void
freeze(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_fully_sealed(h)) croak("Data::HashMap::Shared::I16->freeze: map is frozen (read-only)");
        if (shm_freeze(h) != 0) croak("Data::HashMap::Shared::I16->freeze: msync: %s", strerror(errno));
        shm_mark_readonly(h);

UV
frozen(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_is_sealed(h);
    OUTPUT:
        RETVAL

UV
readonly(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)(h->ctx.readonly ? 1 : 0);
    OUTPUT:
        RETVAL

IV
memfd(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = shm_backing_fd(h);
    OUTPUT:
        RETVAL


void
sync(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (shm_msync(h) != 0) croak("Data::HashMap::Shared::I16->sync: %s", strerror(errno));

void
DESTROY(SV* self_sv)
    CODE:
        if (!sv_isobject(self_sv) || !sv_derived_from(self_sv, "Data::HashMap::Shared::I16")) return;
        ShmHandle* h = INT2PTR(ShmHandle*, SvIV(SvRV(self_sv)));
        if (!h) return;
        sv_setiv(SvRV(self_sv), 0);
        shm_close_map(h);

bool
put(SV* self_sv, int16_t key, int16_t value)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_put(h, key, value);
    OUTPUT:
        RETVAL

SV*
get(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        int16_t value;
        if (!shm_i16_get(h, key, &value)) XSRETURN_UNDEF;
        RETVAL = newSViv(value);
    OUTPUT:
        RETVAL

bool
remove(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_remove(h, key);
    OUTPUT:
        RETVAL

bool
exists(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = shm_i16_exists(h, key);
    OUTPUT:
        RETVAL

SV*
incr(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int ok;
        int16_t val = shm_i16_incr_by(h, key, 1, &ok);
        if (!ok) croak("Data::HashMap::Shared::I16: increment failed: no room for a new key");
        RETVAL = newSViv(val);
    OUTPUT:
        RETVAL

SV*
decr(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int ok;
        int16_t val = shm_i16_incr_by(h, key, -1, &ok);
        if (!ok) croak("Data::HashMap::Shared::I16: decrement failed: no room for a new key");
        RETVAL = newSViv(val);
    OUTPUT:
        RETVAL

SV*
incr_by(SV* self_sv, int16_t key, int16_t delta)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int ok;
        int16_t val = shm_i16_incr_by(h, key, delta, &ok);
        if (!ok) croak("Data::HashMap::Shared::I16: incr_by failed: no room for a new key");
        RETVAL = newSViv(val);
    OUTPUT:
        RETVAL

SV*
max(SV* self_sv, int16_t key, int16_t desired)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int ok;
        int16_t val = shm_i16_set_minmax(h, key, desired, 1, &ok);
        if (!ok) croak("Data::HashMap::Shared::I16: max failed: no room for a new key");
        RETVAL = newSViv(val);
    OUTPUT:
        RETVAL

SV*
min(SV* self_sv, int16_t key, int16_t desired)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int ok;
        int16_t val = shm_i16_set_minmax(h, key, desired, 0, &ok);
        if (!ok) croak("Data::HashMap::Shared::I16: min failed: no room for a new key");
        RETVAL = newSViv(val);
    OUTPUT:
        RETVAL

UV
size(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_size(h);
    OUTPUT:
        RETVAL

UV
max_entries(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_max_entries(h);
    OUTPUT:
        RETVAL

void
keys(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        SHM_LIST_COPIES(ShmNodeI16, 1, 0, SHM_COPY_INT(nodes[i].key));

void
values(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        SHM_LIST_COPIES(ShmNodeI16, 1, 0,
            SHM_COPY_INT(__atomic_load_n(&nodes[i].value, __ATOMIC_RELAXED)));

void
items(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        SHM_LIST_COPIES(ShmNodeI16, 2, 0,
            SHM_COPY_INT(nodes[i].key);
            SHM_COPY_INT(__atomic_load_n(&nodes[i].value, __ATOMIC_RELAXED)));


void
each(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        int16_t out_key, out_value;
        if (shm_i16_each(h, &out_key, &out_value)) {
            EXTEND(SP, 2);
            mXPUSHi(out_key);
            mXPUSHi(out_value);
            XSRETURN(2);
        }
        shm_i16_flush_deferred(h);
        XSRETURN_EMPTY;

void
iter_reset(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        shm_i16_iter_reset(h);
        shm_i16_flush_deferred(h);

void
clear(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        shm_i16_clear(h);

SV*
to_hash(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        SV* raw = sv_2mortal(newSV(1));
        SSize_t n = 0, nraw = 0;
        uint32_t ns = h->shard_handles ? h->num_shards : 1;
        ENTER;
        for (uint32_t si = 0; si < ns; si++) {
            ShmHandle *sh = h->shard_handles ? h->shard_handles[si] : h;
            ShmHeader *hdr = sh->mapping->hdr;
            ShmNodeI16 *nodes = (ShmNodeI16 *)sh->mapping->nodes;
            RDLOCK_GUARD(sh);
            uint32_t now = sh->mapping->expires_at ? shm_now() : 0, left = hdr->size;
            IV *r = (IV *)SvGROW(raw, (nraw + 2 * (STRLEN)left) * sizeof(IV) + 1);
            for (uint32_t i = 0; i < hdr->table_cap && left; i++) {
                if (SHM_IS_LIVE(sh->mapping->states[i]) && !SHM_IS_EXPIRED(sh, i, now)) {
                    r[nraw++] = (IV)nodes[i].key;
                    r[nraw++] = (IV)__atomic_load_n(&nodes[i].value, __ATOMIC_RELAXED);
                    n++; left--;
                }
            }
        }
        LEAVE;

        RETVAL = shm_copies_to_hashref(aTHX_ raw, NULL, NULL, n);
    OUTPUT:
        RETVAL

SV*
get_or_set(SV* self_sv, int16_t key, int16_t default_value)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out;
        int rc = shm_i16_get_or_set(h, key, default_value, &out);
        if (!rc) XSRETURN_UNDEF;
        RETVAL = newSViv(out);
    OUTPUT:
        RETVAL

bool
put_ttl(SV* self_sv, int16_t key, int16_t value, SV* ttl_sec_sv)
    CODE:
        uint32_t ttl_sec = shm_u32_arg(aTHX_ ttl_sec_sv, "ttl", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        REQUIRE_TTL(h);
        RETVAL = shm_i16_put_ttl(h, key, value, (uint32_t)ttl_sec);
    OUTPUT:
        RETVAL

UV
max_size(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_max_size(h);
    OUTPUT:
        RETVAL

UV
ttl(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_ttl(h);
    OUTPUT:
        RETVAL

SV*
take(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out_value;
        if (!shm_i16_take(h, key, &out_value)) XSRETURN_UNDEF;
        RETVAL = newSViv(out_value);
    OUTPUT:
        RETVAL

void
pop(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out_key;
        int16_t out_val;
        if (!shm_i16_pop(h, &out_key, &out_val)) XSRETURN_EMPTY;
        EXTEND(SP, 2);
        mPUSHi(out_key);
        mPUSHi(out_val);

void
shift(SV* self_sv)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out_key;
        int16_t out_val;
        if (!shm_i16_shift(h, &out_key, &out_val)) XSRETURN_EMPTY;
        EXTEND(SP, 2);
        mPUSHi(out_key);
        mPUSHi(out_val);

void
drain(SV* self_sv, SV* limit_sv)
    PPCODE:
        UV limit = shm_count_arg(aTHX_ limit_sv, "drain limit", "Data::HashMap::Shared::I16");
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        /* Only as many as the map can yield: limit sizes the allocation. */
        {
            UV avail = (UV)shm_i16_size(h);
            if (limit > avail) limit = avail;
            if (limit > UINT32_MAX) limit = UINT32_MAX;
        }
        if (limit == 0) XSRETURN_EMPTY;
        shm_i16_drain_entry *entries;
        Newxz(entries, limit, shm_i16_drain_entry);

        SAVEFREEPV(entries);
        char *buf = NULL; uint32_t buf_cap = 0;
        uint32_t n = shm_i16_drain(h, (uint32_t)limit, entries, &buf, &buf_cap);
        if (buf) SAVEDESTRUCTOR_X(shm_free_cleanup, buf);

        EXTEND(SP, (SSize_t)n * 2);
        for (uint32_t i = 0; i < n; i++) {
            mPUSHi(entries[i].key);
            mPUSHi(entries[i].value);
        }


UV
flush_expired(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = (UV)shm_i16_flush_expired(h);
    OUTPUT:
        RETVAL

void
flush_expired_partial(SV* self_sv, SV* limit_sv)
    PPCODE:
        uint32_t limit = shm_u32_arg(aTHX_ limit_sv, "limit", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int done = 0;
        uint32_t flushed = shm_i16_flush_expired_partial(h, (uint32_t)limit, &done);
        EXTEND(SP, 2);
        mPUSHu(flushed);
        mPUSHi(done);

UV
mmap_size(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_mmap_size(h);
    OUTPUT:
        RETVAL

bool
touch(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_touch(h, key);
    OUTPUT:
        RETVAL

bool
reserve(SV* self_sv, SV* target_sv)
    CODE:
        uint32_t target = shm_u32_arg(aTHX_ target_sv, "target", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_reserve(h, (uint32_t)target);
    OUTPUT:
        RETVAL

UV
stat_evictions(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_stat_evictions(h);
    OUTPUT:
        RETVAL

UV
stat_expired(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_stat_expired(h);
    OUTPUT:
        RETVAL

UV
stat_recoveries(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_stat_recoveries(h);
    OUTPUT:
        RETVAL

UV
compact(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = (UV)shm_i16_compact(h);
    OUTPUT:
        RETVAL

UV
arena_used(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_arena_used(h);
    OUTPUT:
        RETVAL

UV
arena_cap(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_arena_cap(h);
    OUTPUT:
        RETVAL

bool
add(SV* self_sv, int16_t key, int16_t value)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_add(h, key, value);
    OUTPUT:
        RETVAL

bool
add_ttl(SV* self_sv, int16_t key, int16_t value, SV* ttl_sec_sv)
    CODE:
        uint32_t ttl_sec = shm_u32_arg(aTHX_ ttl_sec_sv, "ttl", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        REQUIRE_TTL(h);
        RETVAL = shm_i16_add_ttl(h, key, value, (uint32_t)ttl_sec);
    OUTPUT:
        RETVAL

bool
update(SV* self_sv, int16_t key, int16_t value)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_update(h, key, value);
    OUTPUT:
        RETVAL

bool
update_ttl(SV* self_sv, int16_t key, int16_t value, SV* ttl_sec_sv)
    CODE:
        uint32_t ttl_sec = shm_u32_arg(aTHX_ ttl_sec_sv, "ttl", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        REQUIRE_TTL(h);
        RETVAL = shm_i16_update_ttl(h, key, value, (uint32_t)ttl_sec);
    OUTPUT:
        RETVAL

SV*
swap(SV* self_sv, int16_t key, int16_t value)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out_value;
        int rc = shm_i16_swap(h, key, value, &out_value);
        if (rc != 1) XSRETURN_UNDEF;
        RETVAL = newSViv(out_value);
    OUTPUT:
        RETVAL

bool
cas(SV* self_sv, int16_t key, int16_t expected, int16_t desired)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_cas(h, key, expected, desired);
    OUTPUT:
        RETVAL

SV*
cas_take(SV* self_sv, int16_t key, int16_t expected)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        int16_t out_value;
        if (!shm_i16_cas_take(h, key, expected, &out_value)) XSRETURN_UNDEF;
        RETVAL = newSViv(out_value);
    OUTPUT:
        RETVAL

bool
persist(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_persist(h, key);
    OUTPUT:
        RETVAL

bool
set_ttl(SV* self_sv, int16_t key, SV* ttl_sec_sv)
    CODE:
        uint32_t ttl_sec = shm_u32_arg(aTHX_ ttl_sec_sv, "ttl", "Data::HashMap::Shared::I16", 0);
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        RETVAL = shm_i16_set_ttl(h, key, (uint32_t)ttl_sec);
    OUTPUT:
        RETVAL

void
get_multi(SV* self_sv, ...)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        int nkeys = items - 1;
        if (nkeys == 0) XSRETURN_EMPTY;
        EXTEND(SP, nkeys);
        if (h->shard_handles) {
            for (int i = 0; i < nkeys; i++) {
                int16_t key = (int16_t)SvIV(ST(i + 1));
                int16_t val;
                REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
                if (shm_i16_get(h, key, &val))
                    mPUSHi(val);
                else
                    PUSHs(&PL_sv_undef);
            }
        } else {
            ShmHeader *hdr = h->mapping->hdr;
            ShmNodeI16 *nodes = (ShmNodeI16 *)h->mapping->nodes;
            uint8_t *states = h->mapping->states;
            uint32_t *hashes = NULL;
            Newx(hashes, nkeys, uint32_t);
            SAVEFREEPV(hashes);
            int64_t *keys = NULL;   /* read once: a tied key's second FETCH may differ */
            Newx(keys, nkeys, int64_t);
            SAVEFREEPV(keys);
            for (int i = 0; i < nkeys; i++)
                keys[i] = (int16_t)SvIV(ST(i + 1));   /* FETCH the keys before the lock */
            REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
            RDLOCK_GUARD(h);
            uint32_t now = h->mapping->expires_at ? shm_now() : 0;
            uint32_t mask = hdr->table_cap - 1;
            for (int i = 0; i < nkeys; i++) {
                hashes[i] = shm_hash_int64(keys[i]);
                __builtin_prefetch(&states[hashes[i] & mask], 0, 0);
                __builtin_prefetch(&nodes[hashes[i] & mask], 0, 0);
            }
            REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
            for (int i = 0; i < nkeys; i++) {
                int16_t key = (int16_t)keys[i];
                uint32_t hash = hashes[i];
                uint32_t pos = hash & mask;
                uint8_t tag = SHM_MAKE_TAG(hash);
                int found = 0;
                uint32_t fidx = 0;
                int16_t val = 0;
                for (uint32_t j = 0; j <= mask; j++) {
                    uint32_t idx = (pos + j) & mask;
                    uint8_t st = states[idx];
                    if (st == SHM_EMPTY) break;
                    if (st != tag) continue;
                    if (nodes[idx].key == key) {
                        if (h->mapping->expires_at && h->mapping->expires_at[idx] && now >= h->mapping->expires_at[idx]) break;
                        val = __atomic_load_n(&nodes[idx].value, __ATOMIC_RELAXED);
                        fidx = idx;
                        found = 1;
                        break;
                    }
                }
                if (found) {
                    shm_lru_mark(h, fidx);
                    mPUSHi(val);
                } else PUSHs(&PL_sv_undef);
                if (i + 1 < nkeys) {
                    uint32_t npos = hashes[i + 1] & mask;
                    __builtin_prefetch(&states[npos], 0, 0);
                    __builtin_prefetch(&nodes[npos], 0, 0);
                }
            }
        }

void
get_with_ttl(SV* self_sv, int16_t key)
    PPCODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        int16_t out_value;
        int64_t out_ttl;
        if (!shm_i16_get_with_ttl(h, key, &out_value, &out_ttl)) XSRETURN_EMPTY;
        EXTEND(SP, 2);
        mPUSHi(out_value);
        if (out_ttl < 0) PUSHs(&PL_sv_undef);
        else mPUSHi(out_ttl);

SV*
stats(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        HV *hv = newHV();
        hv_store(hv, "size", 4, newSVuv(shm_i16_size(h)), 0);
        hv_store(hv, "capacity", 8, newSVuv(shm_i16_capacity(h)), 0);
        hv_store(hv, "max_entries", 11, newSVuv(shm_i16_max_entries(h)), 0);
        hv_store(hv, "tombstones", 10, newSVuv(shm_i16_tombstones(h)), 0);
        hv_store(hv, "mmap_size", 9, newSVuv(shm_i16_mmap_size(h)), 0);
        hv_store(hv, "arena_used", 10, newSVuv(shm_i16_arena_used(h)), 0);
        hv_store(hv, "arena_cap", 9, newSVuv(shm_i16_arena_cap(h)), 0);
        hv_store(hv, "evictions", 9, newSVuv(shm_i16_stat_evictions(h)), 0);
        hv_store(hv, "expired", 7, newSVuv(shm_i16_stat_expired(h)), 0);
        hv_store(hv, "recoveries", 10, newSVuv(shm_i16_stat_recoveries(h)), 0);
        hv_store(hv, "max_size", 8, newSVuv(shm_i16_max_size(h)), 0);
        hv_store(hv, "ttl", 3, newSVuv(shm_i16_ttl(h)), 0);
        hv_store(hv, "frozen", 6, newSVuv((UV)shm_is_sealed(h)), 0);
        hv_store(hv, "readonly", 8, newSVuv((UV)(h->ctx.readonly ? 1 : 0)), 0);
        RETVAL = newRV_noinc((SV*)hv);
    OUTPUT:
        RETVAL

UV
set_multi(SV* self_sv, ...)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        if ((items - 1) % 2 != 0) croak("%s: set_multi requires an even number of arguments (key, value pairs)", shm_class);
        uint32_t count = 0;
        if (h->shard_handles) {
            for (int i = 1; i < items; i += 2) {
                int16_t _k = (int16_t)SvIV(ST(i));
                int16_t _v = (int16_t)SvIV(ST(i + 1));
                REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
                count += shm_i16_put(h, _k, _v);
            }
        } else {
            /* Materialize arguments before the lock: a re-entrant FETCH would self-deadlock. */
            int _n = (items - 1) / 2;
            int16_t *_ks, *_vs;
            Newx(_ks, _n ? _n : 1, int16_t); SAVEFREEPV(_ks);
            Newx(_vs, _n ? _n : 1, int16_t); SAVEFREEPV(_vs);
            for (int i = 1, j = 0; i < items; i += 2, j++) {
                _ks[j] = (int16_t)SvIV(ST(i));
                _vs[j] = (int16_t)SvIV(ST(i + 1));
            }
            REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
            WRSEQ_BEGIN(h);
            for (int j = 0; j < _n; j++, shm_sig_check_every(h, (uint32_t)j, SHM_SIG_CHECK_ENTRIES))
                count += shm_i16_put_inner(h, _ks[j], _vs[j], SHM_TTL_USE_DEFAULT);
            WRSEQ_END(h);
        }
        RETVAL = count;
    OUTPUT:
        RETVAL

UV
remove_multi(SV* self_sv, ...)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        if (h->ctx.readonly || shm_is_sealed(h)) croak("Data::HashMap::Shared::I16: map is frozen (read-only)");
        uint32_t count = 0;
        if (h->shard_handles) {
            for (int i = 1; i < items; i++) {
                int16_t _k = (int16_t)SvIV(ST(i));
                REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
                count += shm_i16_remove(h, _k);
            }
        } else {
            int _n = items - 1;
            int16_t *_ks;
            Newx(_ks, _n ? _n : 1, int16_t); SAVEFREEPV(_ks);
            for (int i = 1, j = 0; i < items; i++, j++)
                _ks[j] = (int16_t)SvIV(ST(i));   /* FETCH before the lock */
            REEXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
            WRSEQ_BEGIN(h);
            for (int j = 0; j < _n; j++, shm_sig_check_every(h, (uint32_t)j, SHM_SIG_CHECK_ENTRIES))
                count += shm_i16_remove_inner(h, _ks[j]);
            if (count) shm_i16_maybe_shrink(h);
            WRSEQ_END(h);
        }
        RETVAL = count;
    OUTPUT:
        RETVAL

SV*
path(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = h->path ? newSVpv(h->path, 0) : &PL_sv_undef;
    OUTPUT:
        RETVAL

bool
unlink(SV* self_or_class, ...)
    CODE:
        if (sv_isobject(self_or_class) && sv_derived_from(self_or_class, "Data::HashMap::Shared::I16")) {
            EXTRACT_MAP("Data::HashMap::Shared::I16", self_or_class);
            if (h->path) {
                SHM_TAINT_CHECK("Data::HashMap::Shared::I16->unlink");
                REEXTRACT_MAP("Data::HashMap::Shared::I16", self_or_class);
            }
            RETVAL = shm_unlink_sharded(h);
        } else {
            if (items < 2) croak("Usage: Data::HashMap::Shared::I16->unlink($path)");
            SvGETMAGIC(ST(1));
            RETVAL = shm_unlink_path(shm_write_path_arg(aTHX_ ST(1), "path", "Data::HashMap::Shared::I16", "Data::HashMap::Shared::I16->unlink"));
        }
    OUTPUT:
        RETVAL

SV*
ttl_remaining(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        int64_t remaining = shm_i16_ttl_remaining(h, key);
        if (remaining < 0) XSRETURN_UNDEF;
        RETVAL = newSViv(remaining);
    OUTPUT:
        RETVAL

UV
capacity(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_capacity(h);
    OUTPUT:
        RETVAL

UV
tombstones(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        RETVAL = (UV)shm_i16_tombstones(h);
    OUTPUT:
        RETVAL

SV*
cursor(SV* self_sv)
    CODE:
        EXTRACT_MAP("Data::HashMap::Shared::I16", self_sv);
        ShmCursor* c = shm_cursor_create(h);
        if (!c) croak("%s: failed to allocate a cursor", shm_class);
        c->owner = SvREFCNT_inc(SvRV(self_sv));
        RETVAL = sv_setref_pv(newSV(0), "Data::HashMap::Shared::I16::Cursor", (void*)c);
    OUTPUT:
        RETVAL

MODULE = Data::HashMap::Shared    PACKAGE = Data::HashMap::Shared::I16::Cursor
PROTOTYPES: DISABLE

void
DESTROY(SV* self_sv)
    CODE:
        if (!sv_isobject(self_sv) || !sv_derived_from(self_sv, "Data::HashMap::Shared::I16::Cursor")) return;
        ShmCursor* c = INT2PTR(ShmCursor*, SvIV(SvRV(self_sv)));
        if (!c) return;
        CURSOR_DETACH_IF_MAP_GONE(c, owner, h);
        shm_cursor_destroy(c);
        if (h) shm_i16_flush_deferred(h);
        if (owner) SvREFCNT_dec(owner);
        sv_setiv(SvRV(self_sv), 0);

void
next(SV* self_sv)
    PPCODE:
        EXTRACT_CURSOR("Data::HashMap::Shared::I16::Cursor", self_sv);
        int16_t out_key, out_value;
        if (shm_i16_cursor_next(c, &out_key, &out_value)) {
            EXTEND(SP, 2);
            mXPUSHi(out_key);
            mXPUSHi(out_value);
            XSRETURN(2);
        }
        XSRETURN_EMPTY;

void
reset(SV* self_sv)
    CODE:
        EXTRACT_CURSOR("Data::HashMap::Shared::I16::Cursor", self_sv);
        shm_i16_cursor_reset(c);

bool
seek(SV* self_sv, int16_t key)
    CODE:
        EXTRACT_CURSOR("Data::HashMap::Shared::I16::Cursor", self_sv);
        RETVAL = shm_i16_cursor_seek(c, key);
    OUTPUT:
        RETVAL

