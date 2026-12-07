void
kind(screen)
    SV *screen
  PREINIT:
    handle *h;
    const char *name;
  PPCODE:
    h = handle_of(aTHX_ "kind", screen, HANDLE_PLAYER);
    if (!h->engine)
        croak("kind: the player has been ended");
    name = vidfrm_kind_name(vidfrm_player_kind((vidfrm_player *)h->engine));
    mPUSHp(name, strlen(name));
    XSRETURN(1);

void
size(screen)
    SV *screen
  PREINIT:
    handle *h;
    uint32_t width, height;
  PPCODE:
    h = handle_of(aTHX_ "size", screen, HANDLE_PLAYER);
    if (!h->engine)
        croak("size: the player has been ended");
    vidfrm_player_size((vidfrm_player *)h->engine, &width, &height);
    EXTEND(SP, 2);
    mPUSHu(width);
    mPUSHu(height);
    XSRETURN(2);

void
frame(screen, rgba, width, height)
    SV *screen
    SV *rgba
    SV *width
    SV *height
  PREINIT:
    handle *h;
    vidfrm_how how;
    const uint8_t *at;
    int code, key = 0;
  PPCODE:
    h = handle_of(aTHX_ "frame", screen, HANDLE_PLAYER);
    rgba = bytes_for(aTHX_ "frame", "a frame", rgba);
    memset(&how, 0, sizeof how);
    how.width  = number_between(aTHX_ "frame", "width", settled(aTHX_ width), 1, 65535);
    how.height = number_between(aTHX_ "frame", "height", settled(aTHX_ height), 1, 65535);
    if (!h->engine)
        croak("frame: the player has been ended");
    at = frame_at(aTHX_ "frame", rgba, &how);
    code = vidfrm_player_frame((vidfrm_player *)h->engine, at, how.width, how.height, &key);
    if (code != VIDFRM_OK)
        croak("frame: %s", vidfrm_error_message(code));
    h->key = key;
    /* True while the playing is to go on: q, Escape and Control-C ask for
     * it to stop. */
    if (key == 'q' || key == 27 || key == 3)
        XSRETURN_NO;
    XSRETURN_YES;

void
next(screen)
    SV *screen
  PREINIT:
    handle *h;
  PPCODE:
    h = handle_of(aTHX_ "next", screen, HANDLE_PLAYER);
    if (!h->engine)
        croak("next: the player has been ended");
    mPUSHu(vidfrm_player_next((vidfrm_player *)h->engine));
    XSRETURN(1);

void
key(screen)
    SV *screen
  PREINIT:
    handle *h;
  PPCODE:
    h = handle_of(aTHX_ "key", screen, HANDLE_PLAYER);
    mPUSHi(h->key);
    XSRETURN(1);

void
end(screen)
    SV *screen
  PREINIT:
    handle *h;
  PPCODE:
    h = handle_of(aTHX_ "end", screen, HANDLE_PLAYER);
    handle_let_go(h);
    XSRETURN_EMPTY;

void
CLONE_SKIP(...)
  PPCODE:
    PERL_UNUSED_VAR(items);
    XSRETURN_YES;

