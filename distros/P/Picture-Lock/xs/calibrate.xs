SV *
calibrate(class, ...)
    SV *class
  PREINIT:
    static const named known[] = { { "seconds", 0 }, { "milliseconds", 0 }, { "passes", 0 }, { "lanes", 0 },
                                   { "most", 0 }, { "password", 0 } };
    static const char *const stopped[] = { "", "reached", "most", "memory", "least" };
    SV *slot[6];
    const char *door = "calibrate";
    const piclock_limits *limits;
    piclock_calibrated found;
    piclock_cost usual;
    uint64_t free_kib, usual_took = 0;
    uint32_t milliseconds, passes, lanes, most, least;
    int for_password, code, usual_timed = 0;
    HV *said;
  CODE:
    /* Every argument is a number or a yes, so the whole door is its first
     * half: nothing is pointed at. The class is read as every argument is,
     * and is not looked at. */
    (void)settled(aTHX_ class);
    named_arguments(aTHX_ door, &ST(1), items - 1, known, 6, slot);
    for_password = slot[5] && SvTRUE(slot[5]);
    limits = for_password ? piclock_password_limits() : piclock_container_limits();
    if (slot[0] && slot[1])
        croak("%s: the time is given as seconds or as milliseconds, and not as both", door);
    milliseconds = slot[0] ? number_between(aTHX_ door, "seconds", slot[0], 1, 60) * 1000
                 : slot[1] ? number_between(aTHX_ door, "milliseconds", slot[1], PICLOCK_CALIBRATE_MS_MIN, PICLOCK_CALIBRATE_MS_MAX)
                 : for_password ? 100 : 1000;
    /* What a file or a stored password gets where nothing says otherwise:
     * the package variables, which a test suite makes small. */
    usual.memory_kib = number_named(aTHX_ door, for_password ? "$Picture::Lock::PASSWORD_MEMORY" : "$Picture::Lock::MEMORY",
                                    get_sv(for_password ? "Picture::Lock::PASSWORD_MEMORY" : "Picture::Lock::MEMORY", 0));
    usual.passes     = number_named(aTHX_ door, for_password ? "$Picture::Lock::PASSWORD_PASSES" : "$Picture::Lock::PASSES",
                                    get_sv(for_password ? "Picture::Lock::PASSWORD_PASSES" : "Picture::Lock::PASSES", 0));
    usual.lanes      = number_named(aTHX_ door, for_password ? "$Picture::Lock::PASSWORD_LANES" : "$Picture::Lock::LANES",
                                    get_sv(for_password ? "Picture::Lock::PASSWORD_LANES" : "Picture::Lock::LANES", 0));
    passes = slot[2] ? number_named(aTHX_ door, "passes", slot[2]) : usual.passes;
    lanes  = slot[3] ? number_named(aTHX_ door, "lanes", slot[3]) : usual.lanes;
    if (passes < limits->passes_min || passes > limits->passes_max || lanes < limits->lanes_min || lanes > limits->lanes_max)
        croak("%s: %s may ask for %lu to %lu passes and %lu to %lu lanes", door, for_password ? "a password" : "a locked file",
              (unsigned long)limits->passes_min, (unsigned long)limits->passes_max,
              (unsigned long)limits->lanes_min, (unsigned long)limits->lanes_max);
    /* The least that is tried is a whole number of MiB, and so is the most. */
    least = (limits->memory_min + 1023) / 1024 * 1024;
    most  = slot[4] ? number_between(aTHX_ door, "most", slot[4], least, limits->memory_max) : limits->memory_max;
    if (!piclock_calibrate_supported())
        croak("%s: there is no clock here that is fine enough to time a derivation", door);
    /* Never above half of what the system says could be had at once, and
     * where it does not say, never above a GiB. */
    free_kib = piclock_memory_free_kib();
    if (free_kib && free_kib / 2 < most)
        most = (uint32_t)(free_kib / 2);
    if (!free_kib && most > PICLOCK_CALIBRATE_BLIND_KIB)
        most = PICLOCK_CALIBRATE_BLIND_KIB;
    if (most < least)
        most = least;
    code = piclock_calibrate_here(milliseconds, passes, lanes, most, limits, &found);
    if (code != PICLOCK_OK)
        keys_refused(aTHX_ code, least);
    if (usual.memory_kib <= most && piclock_cost_fits(&usual, limits))
        usual_timed = piclock_cost_takes(&usual, &usual_took) == PICLOCK_OK;
    said = newHV();
    RETVAL = newRV_noinc((SV *)said);
    (void)hv_stores(said, "memory", newSVuv(found.cost.memory_kib));
    (void)hv_stores(said, "passes", newSVuv(found.cost.passes));
    (void)hv_stores(said, "lanes", newSVuv(found.cost.lanes));
    (void)hv_stores(said, "seconds", newSVnv((NV)found.nanoseconds / 1e9));
    (void)hv_stores(said, "tries", newSVuv(found.tries));
    (void)hv_stores(said, "stopped", newSVpv(stopped[found.why >= 1 && found.why <= 4 ? found.why : 0], 0));
    (void)hv_stores(said, "most", newSVuv(most));
    (void)hv_stores(said, "free", free_kib ? newSVnv((NV)free_kib) : newSV(0));
    (void)hv_stores(said, "usual_seconds", usual_timed ? newSVnv((NV)usual_took / 1e9) : newSV(0));
  OUTPUT:
    RETVAL
