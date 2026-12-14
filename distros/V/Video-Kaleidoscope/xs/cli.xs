MODULE = Video::Kaleidoscope  PACKAGE = Video::Kaleidoscope::CLI

int
run(...)
  PREINIT:
    cli_asked asked;
    cli_progress progress;
    kaleid *k = NULL;
    kaleid_written written;
    kaleid_decoded read;
    kaleid_held held;
    SV *object = NULL;
    const char *out_path;
    SSize_t seeds, lengths = 0;
    void (*before)(int);
    SV *seed = NULL, *size_high = NULL, *tag = NULL;
    const vidfrm_abi_item *listed = NULL;
    size_t listed_count = 0;
    I32 i;
    int options = 1, code, why = 0, key = 0, said, count, failed = 0, wrote;
    uint32_t frames, n, checked = 0;
    uint64_t compared = 0, differ = 0;
    char made_seed[17];
  CODE:
    memset(&asked, 0, sizeof asked);
    asked.colours = (AV *)sv_2mortal((SV *)newAV());
    asked.seeds   = (AV *)sv_2mortal((SV *)newAV());
    asked.tags    = (AV *)sv_2mortal((SV *)newAV());
    RETVAL = 0;
    /* The arguments. An option takes its value from the next argument,
     * or from after an equals sign. Two dashes alone end the options. */
    for (i = 0; i < items && !RETVAL; i++) {
        SV *arg = sv_mortalcopy(ST(i));
        const char *text, *value = NULL;
        STRLEN len;
        SV **slot = NULL, **second = NULL;
        int *flag = NULL;

        if (!SvOK(arg) || SvROK(arg) || !sv_utf8_downgrade(arg, TRUE)) {
            RETVAL = cli_wrong(aTHX_ "an argument is %s", "bytes, and one that is not was given");
            break;
        }
        text = SvPV(arg, len);
        if (strlen(text) != len) {
            RETVAL = cli_wrong(aTHX_ "an argument has %s in it", "a zero byte");
            break;
        }
        if (!options || text[0] != '-' || !text[1]) {
            av_push(asked.colours, newSVpvn(text, len));
            continue;
        }
        if (strEQ(text, "--")) {
            options = 0;
            continue;
        }
        if (strnEQ(text, "--", 2) && (value = strchr(text, '=')) != NULL) {
            arg  = sv_2mortal(newSVpvn(text, (STRLEN)(value - text)));
            text = SvPV_nolen(arg);
            value++;
        }
        if (strEQ(text, "--seed"))
            slot = &seed;
        else if (strEQ(text, "--blend"))
            slot = &asked.blend;
        else if (strEQ(text, "--out"))
            slot = &asked.out;
        else if (strEQ(text, "--size"))
            slot = &asked.size, second = &size_high;
        else if (strEQ(text, "--width"))
            slot = &asked.width;
        else if (strEQ(text, "--height"))
            slot = &asked.height;
        else if (strEQ(text, "--rate"))
            slot = &asked.rate_upper, second = &asked.rate_lower;
        else if (strEQ(text, "--seconds"))
            slot = &asked.seconds;
        else if (strEQ(text, "--quality"))
            slot = &asked.quality;
        else if (strEQ(text, "--mirrors"))
            slot = &asked.mirrors;
        else if (strEQ(text, "--depth"))
            slot = &asked.depth;
        else if (strEQ(text, "--threads"))
            slot = &asked.threads;
        else if (strEQ(text, "--still"))
            slot = &asked.still;
        else if (strEQ(text, "--tile"))
            slot = &asked.tile;
        else if (strEQ(text, "--frame"))
            slot = &asked.frame;
        else if (strEQ(text, "--solid") || strEQ(text, "--3d"))
            flag = &asked.solid;
        else if (strEQ(text, "--tube"))
            flag = &asked.tube;
        else if (strEQ(text, "--zoom"))
            flag = &asked.zoom;
        else if (strEQ(text, "--ratio"))
            slot = &asked.ratio;
        else if (strEQ(text, "--realms"))
            slot = &asked.realms;
        else if (strEQ(text, "--length"))
            slot = &asked.length;
        else if (strEQ(text, "--shapes"))
            slot = &asked.shapes;
        else if (strEQ(text, "--solids"))
            slot = &asked.solids;
        else if (strEQ(text, "--motion"))
            slot = &asked.motion;
        else if (strEQ(text, "--eye"))
            slot = &asked.eye;
        else if (strEQ(text, "--lens"))
            slot = &asked.lens;
        else if (strEQ(text, "--tag"))
            slot = &tag;
        else if (strEQ(text, "--cover"))
            slot = &asked.cover;
        else if (strEQ(text, "--recipe"))
            flag = &asked.recipe;
        else if (strEQ(text, "--chapters"))
            flag = &asked.chapters;
        else if (strEQ(text, "--no-play"))
            flag = &asked.no_play;
        else if (strEQ(text, "--check"))
            flag = &asked.check;
        else if (strEQ(text, "--about"))
            flag = &asked.about;
        else if (strEQ(text, "--help"))
            flag = &asked.help;
        else if (strEQ(text, "--version"))
            flag = &asked.version;
        else {
            RETVAL = cli_wrong(aTHX_ "there is no option %s", text);
            break;
        }
        if (flag) {
            if (value) {
                RETVAL = cli_wrong(aTHX_ "%s takes no value", text);
                break;
            }
            *flag = 1;
            continue;
        }
        if (!value) {
            SV *next;

            if (i + 1 >= items) {
                RETVAL = cli_wrong(aTHX_ "%s needs a value", text);
                break;
            }
            next = sv_mortalcopy(ST(++i));
            if (!SvOK(next) || SvROK(next) || !sv_utf8_downgrade(next, TRUE)) {
                RETVAL = cli_wrong(aTHX_ "the value of %s is bytes, and one that is not was given", text);
                break;
            }
            value = SvPV_nolen(next);
        }
        if (slot == &seed) {
            /* One seed after another makes a chain of them. */
            av_push(asked.seeds, newSVpv(value, 0));
        } else if (slot == &tag) {
            /* A tag is its name, an equals sign and its value. The value
             * is text where it is UTF-8, as a terminal gives it. track
             * and disc are two numbers with a stroke between. */
            const char *equals = strchr(value, '='), *stroke;
            SV *name, *said_value;
            SSize_t n;
            int twice = 0;

            if (!equals || equals == value) {
                RETVAL = cli_wrong(aTHX_ "--tag takes %s", "NAME=VALUE");
                break;
            }
            name = newSVpvn(value, (STRLEN)(equals - value));
            for (n = 0; n <= av_len(asked.tags); n += 2)
                twice |= sv_eq(name, *av_fetch(asked.tags, n, 0));
            av_push(asked.tags, name);
            if (twice) {
                RETVAL = cli_wrong(aTHX_ "--tag %s was given twice", SvPV_nolen(name));
                break;
            }
            equals++;
            stroke = strchr(equals, '/');
            if (stroke && (strEQ(SvPV_nolen(name), "track") || strEQ(SvPV_nolen(name), "disc"))) {
                AV *pair = newAV();

                av_push(pair, newSVpvn(equals, (STRLEN)(stroke - equals)));
                av_push(pair, newSVpv(stroke + 1, 0));
                said_value = newRV_noinc((SV *)pair);
            } else {
                said_value = newSVpv(equals, 0);
                if (text_held((const uint8_t *)equals, strlen(equals)))
                    SvUTF8_on(said_value);
            }
            av_push(asked.tags, said_value);
        } else if (slot == &asked.seconds) {
            /* A number, or one for each seed with commas between. */
            const char *at = value;
            int numbers = 1;

            for (;;) {
                const char *comma = strchr(at, ',');
                SV *piece = comma ? sv_2mortal(newSVpvn(at, (STRLEN)(comma - at))) : sv_2mortal(newSVpv(at, 0));

                numbers = cli_number(SvPV_nolen(piece));
                if (!numbers || !comma)
                    break;
                at = comma + 1;
            }
            if (!numbers) {
                RETVAL = cli_wrong(aTHX_ "%s takes a whole number, or one for each seed with commas between", text);
                break;
            }
            asked.seconds = sv_2mortal(newSVpv(value, 0));
        } else if (slot != &asked.out && slot != &asked.mirrors && slot != &asked.still && slot != &asked.tile && slot != &asked.eye && slot != &asked.cover) {
            /* A number, or two: for the rate with a stroke between, and
             * for the size, which is then a width and a height, with an x. */
            const char *stroke = second ? strchr(value, slot == &asked.size ? 'x' : '/') : NULL;
            SV *first = stroke ? sv_2mortal(newSVpvn(value, (STRLEN)(stroke - value))) : sv_2mortal(newSVpv(value, 0));

            if (!cli_number(SvPV_nolen(first)) || (stroke && !cli_number(stroke + 1))) {
                RETVAL = cli_wrong(aTHX_ slot == &asked.size ? "%s takes a whole number, or a width and a height with an x between"
                                       : second ? "%s takes a whole number, or two with a stroke between" : "%s takes a whole number", text);
                break;
            }
            *slot = first;
            if (second)
                *second = stroke ? sv_2mortal(newSVpv(stroke + 1, 0)) : NULL;
        } else {
            *slot = sv_2mortal(newSVpv(value, 0));
        }
    }
    if (RETVAL)
        XSRETURN_IV(RETVAL);
    /* A size of two numbers is a width and a height. */
    if (size_high) {
        asked.width  = asked.size;
        asked.height = size_high;
        asked.size   = NULL;
    }
    if (asked.help) {
        PerlIO_printf(PerlIO_stdout(), "%s", cli_usage);
        XSRETURN_IV(0);
    }
    if (asked.version) {
        PerlIO_printf(PerlIO_stdout(), "kaleidoscope %s\n", XS_VERSION);
        XSRETURN_IV(0);
    }
    count = (int)(av_len(asked.colours) + 1);
    if (count < KALEID_COLOURS_LEAST || count > KALEID_COLOURS_MOST)
        XSRETURN_IV(cli_wrong(aTHX_ "give from 2 to 16 colours%s", ""));
    if (asked.out && !SvCUR(asked.out))
        XSRETURN_IV(cli_wrong(aTHX_ "%s needs a value", "--out"));
    if (asked.frame && !asked.still && !asked.tile)
        XSRETURN_IV(cli_wrong(aTHX_ "--frame says which frame %s", "--still or --tile writes"));
    /* What a video says of itself is said of a video. */
    if ((asked.still || asked.tile) && !asked.out && (av_len(asked.tags) >= 0 || asked.cover || asked.recipe || asked.chapters))
        XSRETURN_IV(cli_wrong(aTHX_ "%s is of the video, and --still or --tile with no --out writes none",
                              av_len(asked.tags) >= 0 ? "--tag" : asked.cover ? "--cover" : asked.recipe ? "--recipe" : "--chapters"));
    /* With no seed, one from the clock, printed so that it can be given
     * back. */
    if (av_len(asked.seeds) < 0) {
        uint64_t state = (uint64_t)time(NULL) * UINT64_C(1000003) ^ (uint64_t)PerlProc_getpid() ^ ((uint64_t)clock() << 20);
        uint64_t drawn = kaleid_splitmix(&state);

        my_snprintf(made_seed, sizeof made_seed, "%08lx", (unsigned long)(drawn & 0xFFFFFFFFu));
        av_push(asked.seeds, newSVpv(made_seed, 0));
    }
    seeds = av_len(asked.seeds) + 1;
    /* One length is every seed's. More than one is one for each seed. */
    if (asked.seconds) {
        const char *at = SvPV_nolen(asked.seconds);

        for (lengths = 1; (at = strchr(at, ',')) != NULL; at++)
            lengths++;
    }
    if (lengths > 1 && lengths != seeds)
        XSRETURN_IV(cli_wrong(aTHX_ "--seconds takes one number, or one for each seed%s", ""));
    out_path = asked.out ? SvPV_nolen(asked.out) : "kaleidoscope.mp4";
    /* The kaleidoscope, made as a caller of the module makes one, so that
     * what is refused is refused in the same words. */
    {
        dSP;

        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 50);
        mPUSHp("colours", 7);
        mPUSHs(newRV_inc((SV *)asked.colours));
        if (seeds == 1) {
            mPUSHp("seed", 4);
            PUSHs(*av_fetch(asked.seeds, 0, 0));
        } else {
            /* Each seed, with its own length where each was given one. */
            AV *chain = newAV();
            const char *at = lengths > 1 ? SvPV_nolen(asked.seconds) : NULL;
            SSize_t n;

            for (n = 0; n < seeds; n++) {
                SV *one = newSVsv(*av_fetch(asked.seeds, n, 0));

                if (at) {
                    const char *comma = strchr(at, ',');
                    AV *pair = newAV();

                    av_push(pair, one);
                    av_push(pair, comma ? newSVpvn(at, (STRLEN)(comma - at)) : newSVpv(at, 0));
                    one = newRV_noinc((SV *)pair);
                    at  = comma ? comma + 1 : at;
                }
                av_push(chain, one);
            }
            mPUSHp("seeds", 5);
            mPUSHs(newRV_noinc((SV *)chain));
        }
        if (asked.blend) {
            mPUSHp("blend", 5);
            PUSHs(asked.blend);
        }
        if (asked.size) {
            mPUSHp("size", 4);
            PUSHs(asked.size);
        }
        if (asked.width) {
            mPUSHp("width", 5);
            PUSHs(asked.width);
        }
        if (asked.height) {
            mPUSHp("height", 6);
            PUSHs(asked.height);
        }
        if (asked.rate_upper) {
            mPUSHp("rate", 4);
            if (asked.rate_lower) {
                AV *rate = newAV();

                av_push(rate, newSVsv(asked.rate_upper));
                av_push(rate, newSVsv(asked.rate_lower));
                mPUSHs(newRV_noinc((SV *)rate));
            } else {
                PUSHs(asked.rate_upper);
            }
        }
        if (lengths == 1) {
            mPUSHp("seconds", 7);
            PUSHs(asked.seconds);
        }
        if (asked.quality) {
            mPUSHp("quality", 7);
            PUSHs(asked.quality);
        }
        if (asked.solid) {
            mPUSHp("solid", 5);
            mPUSHi(1);
        }
        if (asked.mirrors) {
            mPUSHp("mirrors", 7);
            PUSHs(asked.mirrors);
        }
        if (asked.tube) {
            mPUSHp("tube", 4);
            mPUSHi(1);
        }
        if (asked.zoom) {
            mPUSHp("zoom", 4);
            mPUSHi(1);
        }
        if (asked.ratio) {
            mPUSHp("ratio", 5);
            PUSHs(asked.ratio);
        }
        if (asked.realms) {
            mPUSHp("realms", 6);
            PUSHs(asked.realms);
        }
        if (asked.length) {
            mPUSHp("length", 6);
            PUSHs(asked.length);
        }
        if (asked.shapes) {
            mPUSHp("shapes", 6);
            PUSHs(asked.shapes);
        }
        if (asked.solids) {
            mPUSHp("solids", 6);
            PUSHs(asked.solids);
        }
        if (asked.motion) {
            mPUSHp("motion", 6);
            PUSHs(asked.motion);
        }
        if (asked.eye) {
            mPUSHp("eye", 3);
            PUSHs(asked.eye);
        }
        if (asked.lens) {
            mPUSHp("lens", 4);
            PUSHs(asked.lens);
        }
        if (asked.depth) {
            mPUSHp("depth", 5);
            PUSHs(asked.depth);
        }
        if (asked.threads) {
            mPUSHp("threads", 7);
            PUSHs(asked.threads);
        }
        PUTBACK;
        /* One thing comes back, which is undef where it died. */
        (void)call_pv("Video::Kaleidoscope::kaleidoscope", G_SCALAR | G_EVAL);
        SPAGAIN;
        object = newSVsv(POPs);
        PUTBACK;
        if (SvTRUE(ERRSV)) {
            cli_said(aTHX_ ERRSV);
            SvREFCNT_dec(object);
            object = NULL;
        }
        FREETMPS;
        LEAVE;
    }
    if (!object)
        XSRETURN_IV(1);
    sv_2mortal(object);
    k = handle_of(aTHX_ "kaleidoscope", object);
    frames = kaleid_frames_of(k);
    /* What the video is to say of itself, made a list of items now: a
     * mistake in it is said before anything is played or written. */
    if (av_len(asked.tags) >= 0 || asked.cover || asked.recipe || asked.chapters) {
        HV *meta = newHV();
        SV *whole = sv_2mortal(newRV_noinc((SV *)meta)), *said_of_it;
        SSize_t n;

        for (n = 0; n < av_len(asked.tags); n += 2)
            (void)hv_store_ent(meta, *av_fetch(asked.tags, n, 0), newSVsv(*av_fetch(asked.tags, n + 1, 0)), 0);
        if (asked.cover) {
            SV *picture = cli_file(aTHX_ SvPV_nolen(asked.cover));

            if (!picture) {
                PerlIO_printf(PerlIO_stderr(), "kaleidoscope: %s could not be read: %s\n", SvPV_nolen(asked.cover), Strerror(errno));
                XSRETURN_IV(1);
            }
            (void)hv_stores(meta, "cover", newSVsv(picture));
        }
        said_of_it = said_of(aTHX_ handle_whole(aTHX_ "kaleidoscope", object), whole, asked.recipe ? &PL_sv_yes : NULL, asked.chapters ? &PL_sv_yes : NULL);
        listed     = items_of(aTHX_ "kaleidoscope", said_of_it, k, &listed_count, 1);
        if (!listed) {
            cli_said(aTHX_ ERRSV);
            XSRETURN_IV(1);
        }
    }
    if (asked.about) {
        /* Each seed, then everything `about` holds, a name and a value a
         * line, and for a chain what each of its seeds chose. */
        HV *about = (HV *)sv_2mortal((SV *)about_made(aTHX_ k));
        SV **parts = hv_fetchs(about, "parts", 0);
        SSize_t at;

        for (at = 0; at < seeds; at++)
            PerlIO_printf(PerlIO_stdout(), "seed %" SVf "\n", SVfARG(*av_fetch(asked.seeds, at, 0)));
        cli_about(aTHX_ about, "");
        /* One seed that zooms in has a part for each realm made from it. */
        for (at = 0; parts && at <= av_len((AV *)SvRV(*parts)); at++) {
            SV *before = seeds > 1 ? sv_2mortal(Perl_newSVpvf(aTHX_ "seed %" SVf " ", SVfARG(*av_fetch(asked.seeds, at, 0))))
                                   : sv_2mortal(Perl_newSVpvf(aTHX_ "realm %ld ", (long)(at + 1)));

            cli_about(aTHX_ (HV *)SvRV(*av_fetch((AV *)SvRV(*parts), at, 0)), SvPV_nolen(before));
        }
        XSRETURN_IV(0);
    }
    cli_chosen(aTHX_ k, asked.seeds);
    (void)PerlIO_flush(PerlIO_stdout());
    /* A still picture, a tile, or both, written as a caller of the module
     * writes them. With either, the video is written only where --out
     * says where, and nothing is played. */
    for (said = 0; said < 2; said++) {
        SV *to = said ? asked.tile : asked.still;
        int bad;

        if (!to)
            continue;
        {
            dSP;
            SV *made;

            ENTER;
            SAVETMPS;
            PUSHMARK(SP);
            EXTEND(SP, 4);
            PUSHs(object);
            PUSHs(to);
            if (asked.frame) {
                mPUSHp("frame", 5);
                PUSHs(asked.frame);
            }
            PUTBACK;
            (void)call_method(said ? "tile" : "still", G_SCALAR | G_EVAL);
            SPAGAIN;
            made = POPs;
            PUTBACK;
            bad = SvTRUE(ERRSV) ? 1 : 0;
            if (bad) {
                /* The module's words begin with still or tile, and the
                 * program's own name goes before them. */
                PerlIO_printf(PerlIO_stderr(), "kaleidoscope: ");
                cli_said(aTHX_ ERRSV);
            } else {
                HV *about = (HV *)SvRV(made);

                PerlIO_printf(PerlIO_stdout(), "%" SVf ": %" UVuf " by %" UVuf ", frame %" UVuf "\n", SVfARG(*hv_fetchs(about, "path", 0)),
                              SvUV(*hv_fetchs(about, "width", 0)), SvUV(*hv_fetchs(about, "height", 0)), SvUV(*hv_fetchs(about, "frame", 0)));
            }
            FREETMPS;
            LEAVE;
        }
        if (bad)
            XSRETURN_IV(1);
    }
    if ((asked.still || asked.tile) && !asked.out)
        XSRETURN_IV(0);
    asked.no_play |= asked.still || asked.tile;
    cli_interrupted = 0;
    before = signal(SIGINT, cli_on_interrupt);
    /* The loop, once, where standard output is a terminal. A key ends
     * the playing. q and Control-C end the program with no file. */
    if (!asked.no_play) {
        said = played(k, 1, 0, 0, &key, &cli_interrupted);
        if (said < 0)
            PerlIO_printf(PerlIO_stderr(), "kaleidoscope: the loop could not be played here, and is written all the same\n");
        if (cli_interrupted || key == 3) {
            signal(SIGINT, before);
            PerlIO_printf(PerlIO_stderr(), "kaleidoscope: stopped, and no file was written\n");
            XSRETURN_IV(130);
        }
        if (key == 'q') {
            signal(SIGINT, before);
            PerlIO_printf(PerlIO_stdout(), "stopped, and no file was written\n");
            XSRETURN_IV(0);
        }
    }
    /* The file, and then the two checks where they were asked for. */
    progress.doing = "kaleidoscope: writing";
    progress.shown = PerlLIO_isatty(2);
    code  = kaleid_write_with(k, out_path, listed, listed_count, cli_each, &progress, &written, &why);
    wrote = code == KALEID_OK;
    cli_progress_ended(aTHX_ &progress);
    if (asked.check && wrote) {
        static const char *const answered[2] = { "failed", "held" };
        uint32_t last = 0;
        int bad = 0;

        /* Check one, at three frames of the loop: the first, and those a
         * third and two thirds of the way through it. */
        for (n = 0; n < 3; n++) {
            uint32_t frame = (uint32_t)((uint64_t)frames * n / 3);

            if (n && frame == last)
                continue;
            last = frame;
            bad |= kaleid_mirrors_hold(k, frame, 0, &held) != KALEID_OK;
            checked++;
            compared = held.compared;
            differ += held.differ;
        }
        bad |= differ != 0;
        failed |= bad;
        PerlIO_printf(PerlIO_stdout(), "check one, the mirrors: %s. %lu frames, %lu pixels each held to its image in every mirror, %lu differ\n",
                      answered[!bad], (unsigned long)checked, (unsigned long)compared, (unsigned long)differ);
        (void)PerlIO_flush(PerlIO_stdout());
        /* Check two, on the file just written. */
        progress.doing = "kaleidoscope: checking";
        code = kaleid_decodes(k, out_path, cli_each, &progress, &read, &why);
        cli_progress_ended(aTHX_ &progress);
    }
    signal(SIGINT, before);
    if (cli_interrupted) {
        static const char *const stopped[2] = { "stopped, and no file was written", "stopped. The file was written" };

        PerlIO_printf(PerlIO_stderr(), "kaleidoscope: %s\n", stopped[wrote]);
        XSRETURN_IV(130);
    }
    if (code != KALEID_OK) {
        cli_said(aTHX_ refusal_of(aTHX_ "kaleidoscope", k, code, out_path, why));
        XSRETURN_IV(1);
    }
    if (asked.check) {
        static const char *const answered[2] = { "failed", "held" };

        failed |= !read.ok;
        PerlIO_printf(PerlIO_stdout(), "check two, the decoder: %s. %lu frames read back, %lu of them exact, the furthest %lu.%02lu from the frame drawn where %lu.%02lu is allowed\n",
                      answered[read.ok], (unsigned long)read.frames, (unsigned long)read.exact, (unsigned long)(read.largest / 100), (unsigned long)(read.largest % 100),
                      (unsigned long)(read.bound / 100), (unsigned long)(read.bound % 100));
    }
    PerlIO_printf(PerlIO_stdout(), "%s: %lu frames, %lu bytes\n", out_path, (unsigned long)written.frames, (unsigned long)written.bytes);
    RETVAL = failed;
  OUTPUT:
    RETVAL

