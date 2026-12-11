# Ps1.xs - the item 98 prompt engine entry point.
# One XSUB: run the whole d2 ps1 flow in the C engine (Ps1Engine.h)
# and return its exit code.  The engine writes the rendered prompt to
# stdout itself, byte for byte, so no Perl encoding layer can alter
# the bytes.  There is no Perl fallback: a build without this piece
# is a broken install, the same stance as the GoRoutine engine.

MODULE = Developer::Dashboard PACKAGE = Developer::Dashboard::Ps1

PROTOTYPES: DISABLE

int
run_ps1(argv_ref)
    SV *argv_ref
  PREINIT:
    AV *argv_av;
    I32 argc;
    I32 i;
    char **argv;
    int rc;
  CODE:
    if (!SvROK(argv_ref) || SvTYPE(SvRV(argv_ref)) != SVt_PVAV)
        croak("run_ps1 expects an array reference of arguments");
    argv_av = (AV *)SvRV(argv_ref);
    argc = av_len(argv_av) + 1;
    argv = (char **)malloc((argc > 0 ? argc : 1) * sizeof(char *));
    for (i = 0; i < argc; i++) {
        SV **svp = av_fetch(argv_av, i, 0);
        STRLEN len = 0;
        const char *text = svp && *svp ? SvPVutf8(*svp, len) : "";
        argv[i] = (char *)malloc(len + 1);
        memcpy(argv[i], text, len);
        argv[i][len] = '\0';
    }
    rc = ps1_run(argv, (int)argc);
    for (i = 0; i < argc; i++) free(argv[i]);
    free(argv);
    RETVAL = rc;
  OUTPUT:
    RETVAL
