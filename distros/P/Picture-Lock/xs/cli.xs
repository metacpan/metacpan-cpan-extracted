MODULE = Picture::Lock  PACKAGE = Picture::Lock::CLI

int
run(class, ...)
    SV *class
  PREINIT:
    piclock_cli world;
    const char **words;
    SV **held;
    STRLEN len;
    I32 i;
  CODE:
    /* The command line as a shell hands it over: its words are bytes, and a
     * word with a zero byte in it is one no shell could have given. What is
     * said goes to the standard streams of the process itself, so what perl
     * has waiting for them is sent first and nothing comes out of order. */
    (void)settled(aTHX_ class);
    Newx(words, items, const char *);
    SAVEFREEPV(words);
    Newx(held, items, SV *);
    SAVEFREEPV(held);
    for (i = 1; i < items; i++)
        held[i] = bytes_of(aTHX_ ST(i));
    for (i = 1; i < items; i++) {
        words[i - 1] = (const char *)bytes_at(aTHX_ held[i], &len);
        if (strlen(words[i - 1]) != len)
            croak("run: a word of a command line may not hold a zero byte");
    }
    (void)PerlIO_flush(NULL);
    piclock_cli_world(&world);
    world.version = XS_VERSION;
    RETVAL = piclock_cli_run(&world, items - 1, words);
  OUTPUT:
    RETVAL

const char *
usage(class)
    SV *class
  CODE:
    (void)settled(aTHX_ class);
    RETVAL = piclock_cli_usage();
  OUTPUT:
    RETVAL

MODULE = Picture::Lock  PACKAGE = Picture::Lock
