/*  You may distribute under the terms of either the GNU General Public License
 *  or the Artistic License (the same terms as Perl itself)
 *
 *  (C) Paul Evans, 2026 -- leonerd@leonerd.org.uk
 */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#define HAVE_PERL_VERSION(R, V, S) \
    (PERL_REVISION > (R) || (PERL_REVISION == (R) && (PERL_VERSION > (V) || (PERL_VERSION == (V) && (PERL_SUBVERSION >= (S))))))

#include "XSParseInfix.h"

#include "lexer-additions.c.inc"
#include "newOP_CUSTOM.c.inc"

#if HAVE_PERL_VERSION(5,42,0)
#  define HAVE_XOP_DUMP
#endif

/* the versions of perl that do or don't have ck_warner() are a bit
 * inconsistent
 */
#ifndef ck_warner
#  define ck_warner(err, ...)  \
      STMT_START {                   \
        if(ckWARN(err))              \
          warner(err, __VA_ARGS__);  \
      } STMT_END
#endif

enum IntoType {
  INTO_HOLE,
  INTO_HOLE_LIST,
  INTO_PADSV,
  INTO_PADAV,
  INTO_PADHV,
  INTO_LIST,
  INTO_KVPAIR,  /* a parsing intermediate; should not appear in a final list */
  INTO_KVPAIRS,
  INTO_ANONAV,
  INTO_ANONHV,
};

struct IntoKVPair {
  const char *keypv;  /* all keys are stored in UTF-8 for simplicity */
  STRLEN      keylen;
  U32         keyhash;
  int         reqidx;
  struct IntoBinding *b;
};

struct IntoBinding {
  enum IntoType type;
  union {
    PADOFFSET padix;                /* for PADSV, PADAV, PADHV */
    struct {
      size_t nitems;
      struct IntoBinding *item;
      size_t want_min, want_max, trailing;
    } list;                         /* for LIST, ANONAV */
    struct IntoKVPair kvpair;
    struct {
      size_t npairs;
      struct IntoKVPair *pairs;
      struct IntoBinding *rest;
    } kvpairs;                      /* for KVPAIRS */
  };
};

static bool is_binding_slurpy(const struct IntoBinding *b)
{
  switch(b->type) {
    case INTO_HOLE_LIST:
    case INTO_PADAV:
    case INTO_PADHV:
    case INTO_KVPAIRS:
      return true;
  }
  return false;
}

#define parse_binding(b)  S_parse_binding(aTHX_ b)
static void S_parse_binding(pTHX_ struct IntoBinding *b)
{
  /* A custom written parser because we need to handle a lot of weird syntax.
   * The logic here is a little weird and twisty in places, with various
   * `goto` labels used to avoid duplicated code for similar cases. They share
   * several of the following variables.
   */
  lex_read_space(0);

  U32 expect_end;
  char *keypv;
  STRLEN keylen;

  U32 c;
  switch((c = lex_peek_unichar(0))) {
    case '$':
      b->type = INTO_PADSV;
      goto common_lexvar;
    case '@':
      b->type = INTO_PADAV;
      goto common_lexvar;
    case '%':
      b->type = INTO_PADHV;
      goto common_lexvar;
common_lexvar:
      b->padix = parse_lexvar();
      return;

    case '(':
      expect_end = ')';
      b->type = INTO_LIST;
      goto common_list;
    case '[':
      expect_end = ']';
      b->type = INTO_ANONAV;
      goto common_list;
    case '{':
      expect_end = '}';
      b->type = INTO_ANONHV;
      goto common_list;
common_list:
      {
        b->list.want_min = 0;
        b->list.want_max = 0;
        b->list.trailing = 0;
        size_t maxkids = 4, /* just some starting guess */
               nkids = 0;
        bool have_slurpy = false;

        struct IntoBinding *kidb;
        Newx(kidb, maxkids, struct IntoBinding);
        struct IntoBinding *kvpairsb = NULL;
        size_t max_kvpairs = 4;
list_again:
        {
          lex_read_unichar(0);
          if(nkids >= maxkids) {
            maxkids *= 2;
            /* This is a little slow but it's only at parse time so we don't care */
            Renew(kidb, maxkids, struct IntoBinding);
          }

          lex_read_space(0);
          struct IntoBinding *nextkid = kidb + nkids;
          parse_binding(nextkid);
          if(nextkid->type == INTO_KVPAIR) {
            struct IntoKVPair thispair = nextkid->kvpair;

            if(!kvpairsb) {
              if(have_slurpy)
                croak("At most one slurpy item is supported in an `into` list");
              nextkid->type = INTO_KVPAIRS;
              kvpairsb = nextkid;
              have_slurpy = true;

              Newx(kvpairsb->kvpairs.pairs, max_kvpairs, struct IntoKVPair);
              kvpairsb->kvpairs.npairs = 0;
              kvpairsb->kvpairs.rest = NULL;
            }
            else if(kvpairsb->kvpairs.npairs >= max_kvpairs) {
              max_kvpairs *= 2;
              Renew(kvpairsb->kvpairs.pairs, max_kvpairs, struct IntoKVPair);
            }
            thispair.reqidx = kvpairsb->kvpairs.npairs;
            kvpairsb->kvpairs.pairs[kvpairsb->kvpairs.npairs] = thispair;
            kvpairsb->kvpairs.npairs++;

            /* kid got used here, unless it was the very first upgrade */
            if(kvpairsb->kvpairs.npairs > 1)
              nkids--;
          }
          else if(is_binding_slurpy(nextkid)) {
            /* Currently we support any of the slurpy elements as the 'rest'
             * item in a kvlist, but in future we might not always
             */
            if(kvpairsb && !kvpairsb->kvpairs.rest) {
              Newx(kvpairsb->kvpairs.rest, 1, struct IntoBinding);
              *kvpairsb->kvpairs.rest = *nextkid;
              nkids--;
            }
            else if(have_slurpy)
              croak("At most one slurpy item is supported in an `into` list");
            have_slurpy = true;
          }
          else {
            b->list.want_min++;
            if(have_slurpy)
              b->list.trailing++;
          }
          nkids++;

          lex_read_space(0);
          if(lex_peek_unichar(0) == ',')
            goto list_again;
        }
        if(lex_read_unichar(0) != expect_end)
          croak("Expected ',' or '%c' in `into` binding list", expect_end);

        if(b->type == INTO_ANONHV) {
          if(nkids > 1 || !is_binding_slurpy(kidb + 0))
            warn("Matching an anonymous hash `into` something other than a kvlist or single slurpy is unlikely to be useful");
        }

        b->list.item   = kidb;
        b->list.nitems = nkids;
        b->list.want_max = have_slurpy ? (size_t)-1 : nkids;

        return;
      }

    case ':':
    {
      lex_read_unichar(0);
      SV *lexname = lex_scan_lexvar();
      if(SvPVX(lexname)[0] != '$')
        croak("Can only use a lexical scalar as a named variable");
      b->type = INTO_KVPAIR;
      b->kvpair.keylen = SvCUR(lexname)-1;
      b->kvpair.keypv  = savepvn(SvPVX(lexname)+1, b->kvpair.keylen);
      PERL_HASH(b->kvpair.keyhash, b->kvpair.keypv, b->kvpair.keylen);
      Newx(b->kvpair.b, 1, struct IntoBinding);
      b->kvpair.b->type = INTO_PADSV;
      b->kvpair.b->padix = pad_add_name_pvn(SvPVX(lexname), SvCUR(lexname), 0, NULL, NULL);

      return;
    }

    case '.':
      if(lex_consume("...")) {
        b->type = INTO_HOLE_LIST;
        return;
      }
      goto unknown_binding;

    case '\'':
    case '"': {
parse_quoted_string:
      OP *quoteop = parse_arithexpr(0); /* it should be a quoted string */
      if(!quoteop)
        croak("Expected a quoted string literal in `into` binding list");
      if(quoteop->op_type != OP_CONST)
        croak("Non-constant quoted strings are not permitted in `into` binding list");

      SV *keysv = newSVsv(cSVOPx(quoteop)->op_sv);
      op_free(quoteop);

      SAVEFREESV(keysv);
      lex_read_space(0);
      if((lex_peek_unichar(0) == '=') && lex_read_unichar(0) &&
          (lex_peek_unichar(0) == '>')) {
        keypv  = SvPVX(keysv);
        keylen = SvCUR(keysv);
        goto make_binding_kvpair;
      }
      croak("Unexpected quoted string in `into` binding list");
    }

    default:
      if(isIDFIRST_uni(c)) {
        keypv = PL_parser->bufptr;
        lex_read_unichar(0);
        while(isIDCONT_uni(lex_peek_unichar(0)))
          lex_read_unichar(0);
        keylen = PL_parser->bufptr - keypv;
        lex_read_space(0);
        if((lex_peek_unichar(0) == '=') && lex_read_unichar(0) &&
           (lex_peek_unichar(0) == '>')) {
          /* name => BINDING */
make_binding_kvpair:
          lex_read_unichar(0);
          lex_read_space(0);
          b->type = INTO_KVPAIR;
          b->kvpair.keylen = keylen;
          b->kvpair.keypv = savepvn(keypv, keylen);
          PERL_HASH(b->kvpair.keyhash, b->kvpair.keypv, b->kvpair.keylen);
          Newx(b->kvpair.b, 1, struct IntoBinding);
          parse_binding(b->kvpair.b);
          return;
        }
        /* The various special cases */
        if(keylen == 1 && strnEQ("q", keypv, keylen)) {
          PL_parser->bufptr = keypv;
          goto parse_quoted_string;
        }
        else if(keylen == 2 && strnEQ("qq", keypv, keylen)) {
          PL_parser->bufptr = keypv;
          goto parse_quoted_string;
        }
        else if(keylen == 5 && strnEQ("undef", keypv, keylen)) {
          b->type = INTO_HOLE;
          return;
        }
        croak("Unexpected bareword '%.*s' in `into` binding list",
          keylen, keypv);
      }
unknown_binding:
      croak("TODO: parse a binding here >%s", PL_parser->bufptr);
  }
}

#define check_binding_from_svs(b, svp, n)  S_check_binding_from_svs(aTHX_ b, svp, n)
static bool S_check_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n);

#define check_binding(b, from)  S_check_binding(aTHX_ b, from)
static bool S_check_binding(pTHX_ const struct IntoBinding *b, SV *from)
{
  switch(b->type) {
    case INTO_HOLE:
    case INTO_PADSV:
      /* any SV is fine */
      return true;

    case INTO_ANONAV: {
      /* TODO: Allow objects that have AV'ify overload */
      if(!SvROK(from) || SvTYPE(SvRV(from)) != SVt_PVAV)
        return false;
      AV *av = (AV *)SvRV(from);
      if(SvMAGICAL(av))
        croak("TODO: cannot currently handle magical AVs");
      if(!check_binding_from_svs(b, AvARRAY(av), av_count(av)))
        return false;
      return true;
    }

    case INTO_ANONHV: {
      /* TODO: Allow objects that have HV'ify overload */
      if(!SvROK(from) || SvTYPE(SvRV(from)) != SVt_PVHV)
        return false;
      HV *hv = (HV *)SvRV(from);
      /* TODO: check_binding_from_hv ? */
      return true;
    }
  }

  croak("TODO: unhandled check case type=%d", b->type);
}

static bool S_check_binding_from_svs(pTHX_ const struct IntoBinding *b, SV **svp, IV n)
{
  IV i;

  switch(b->type) {
    case INTO_PADAV:
    case INTO_PADHV:
      return true;

    case INTO_LIST:
    case INTO_ANONAV: {
      IV nitems   = b->list.nitems,
         want_min = b->list.want_min,
         want_max = b->list.want_max;
      IV leading = want_min - b->list.trailing;

      if(n < want_min)
        return false;
      if(want_max != (size_t)-1 && n > want_max)
        return false;

      /* For the leading items, the index in svp matches the index in items */
      for(i = 0; i < leading; i++) {
        if(!check_binding(b->list.item + i, svp[i]))
          return false;
      }
      /* For trailing items we have to calculate */
      IV slurpyskip = n - want_min - 1;
      for(i = nitems - b->list.trailing; i < nitems; i++) {
        if(!check_binding(b->list.item + i, svp[i + slurpyskip]))
          return false;
      }
      return true;
    }
  }

  croak("TODO: unhandled check from SVs case type=%d", b->type);
}

enum {
  BINDING_FROM_SVS,
  /* TODO: Consider a FROM_AV directly as well */
  BINDING_FROM_HV,
};
#define do_binding_from_svs(b, svp, n)  S_do_binding_from_ANY(aTHX_ b, BINDING_FROM_SVS, svp, n)
#define do_binding_from_hv(b, hv)       S_do_binding_from_ANY(aTHX_ b, BINDING_FROM_HV,  hv, 0)
static bool S_do_binding_from_ANY(pTHX_ const struct IntoBinding *b, int from, void *source, IV n);

#define do_binding(b, from)  S_do_binding(aTHX_ b, from)
static bool S_do_binding(pTHX_ const struct IntoBinding *b, SV *from)
{
  SV **svp;

  switch(b->type) {
    case INTO_HOLE:
      return true;

    case INTO_PADSV:
      svp = &PAD_SVl(b->padix);
      save_clearsv(svp);
      sv_setsv_mg(*svp, from);
      return true;

    case INTO_ANONAV: {
      AV *av = (AV *)SvRV(from);
      return do_binding_from_svs(b, AvARRAY(av), av_count(av));
    }

    case INTO_ANONHV: {
      HV *hv = (HV *)SvRV(from);
      if(b->list.nitems == 1 && (b->list.item->type == INTO_KVPAIRS))
        return do_binding_from_hv(b->list.item, hv);

      I32 nkeys = hv_iterinit(hv);
      AV *tmpav = newAV();
      SAVEFREESV((SV *)tmpav);
      av_extend(tmpav, (nkeys * 2) - 1);
      HE *he;
      while((he = hv_iternext(hv))) {
        av_push(tmpav, newSVpvn_flags(HeKEY(he), HeKLEN(he), HeUTF8(he) ? SVf_UTF8 : 0));
        av_push(tmpav, SvREFCNT_inc(HeVAL(he)));
      }
      return do_binding_from_svs(b, AvARRAY(tmpav), av_count(tmpav));
    }

    case INTO_PADAV:
    case INTO_PADHV:
      croak("ARGH! should use do_binding_from_* for type=%d", b->type);
  }

  croak("TODO: unhandled do case type=%d", b->type);
}

static bool S_do_binding_from_ANY(pTHX_ const struct IntoBinding *b, int from, void *source, IV n)
{
  SV **svp  = NULL;            /* BINDING_FROM_SVS */
  HV *srchv = NULL; HE *srche; /* BINDING_FROM_HV */

  switch(from) {
    case BINDING_FROM_SVS:
      svp = (SV **)source;
      break;

    case BINDING_FROM_HV:
      srchv = (HV *)source;
      break;
  }

  IV i;

  switch(b->type) {
    case INTO_HOLE_LIST:
      return true;

    case INTO_PADAV: {
      assert(svp);
      save_clearsv(&(PAD_SVl(b->padix)));
      AV *av = (AV *)PAD_SVl(b->padix);
      assert(SvTYPE(av) == SVt_PVAV);

      av_clear(av);
      av_extend(av, n - 1);

      for (i = 0; i < n; i++) {
        if(av_store(av, i, svp[i]))
          SvREFCNT_inc_NN(svp[i]);
      }

      return true;
    }

    case INTO_PADHV: {
      assert(svp);
      save_clearsv(&PAD_SVl(b->padix));
      HV *hv = (HV *)PAD_SVl(b->padix);
      assert(SvTYPE(hv) == SVt_PVHV);

      if(n % 2)
        ck_warner(packWARN(WARN_MISC),
          "Odd number of elements in hash assignment via `into` operator");

      hv_clear(hv);

      for(i = 0; i < n; i += 2) {
        SV *key = svp[i];
        SV *val = (i+1) < n ? svp[i+1] : &PL_sv_undef;

        if(hv_store_ent(hv, key, val, 0))
          SvREFCNT_inc(val);
      }

      return true;
    }

    case INTO_LIST:
    case INTO_ANONAV:
    case INTO_ANONHV:
    {
      assert(svp);
      IV want_min = b->list.want_min,
         trailing = b->list.trailing;

      IV leading = want_min - b->list.trailing;
      for(i = 0; i < leading && i < n; i++)
        if(!do_binding(b->list.item + i, svp[i]))
          return false;

      if(is_binding_slurpy(b->list.item + i)) {
        if(!do_binding_from_svs(b->list.item + i, svp + i, n - i - trailing))
          return false;
        i++;
      }

      IV slurpyskip = n - want_min - 1;
      for(/**/; i < b->list.nitems; i++)
        if(!do_binding(b->list.item + i, svp[i + slurpyskip]))
          return false;

      return true;
    }

    case INTO_KVPAIRS: {
      /* Beware: might be BINDING_FROM_SVS or BINDING_FROM_HV in this section */
      assert(svp || srchv);

      /* We have to handle the pairs and the rest slurpy all at once here */
      struct IntoBinding *rest = b->kvpairs.rest;

      if(rest)
        switch(rest->type) {
          case INTO_HOLE_LIST:
            break;

          case INTO_PADAV:
            save_clearsv(&(PAD_SVl(rest->padix)));
            AV *av = (AV *)PAD_SVl(rest->padix);
            assert(SvTYPE(av) == SVt_PVAV);

            av_clear(av);
            break;

          case INTO_PADHV:
            save_clearsv(&PAD_SVl(rest->padix));
            HV *hv = (HV *)PAD_SVl(rest->padix);
            assert(SvTYPE(hv) == SVt_PVHV);

            if(n % 2)
              ck_warner(packWARN(WARN_MISC),
                  "Odd number of elements in hash assignment via `into` operator");

            hv_clear(hv);
            break;

          default:
            croak("TODO: kvpairs rest item type=%d", rest->type);
        }

      char *got_req = safecalloc(b->kvpairs.npairs, 1);
      SAVEFREEPV(got_req);

      switch(from) {
        case BINDING_FROM_SVS: i = 0; break;
        case BINDING_FROM_HV:  hv_iterinit(srchv); break;
      }

      while(1) {
        SV *key, *value;
        const char *keypv;
        STRLEN keylen;
        U32 keyhash;

next_pair:
        switch(from) {
          case BINDING_FROM_SVS:
            if(i >= n) goto last_pair;
            key   =           svp[i];
            value = (i+1)<n ? svp[i+1] : &PL_sv_undef;
            i+=2;

            /* TODO: upgrade key to UTF8 */
            keypv = SvPV(key, keylen);
            PERL_HASH(keyhash, keypv, keylen);
            break;

          case BINDING_FROM_HV:
            srche = hv_iternext(srchv);
            if(!srche) goto last_pair;

            key = NULL; /* lazily fill it in later */
            /* TODO: upgrade key to UTF8 */
            keypv   = HeKEY(srche);
            keylen  = HeKLEN(srche);
            keyhash = HeHASH(srche);
            value   = HeVAL(srche);
            break;
        }

        for(int i = 0; i < b->kvpairs.npairs; i++) {
          struct IntoKVPair *pair = b->kvpairs.pairs + i;
          if(keylen != pair->keylen || keyhash != pair->keyhash)
            continue;
          if(!strEQ(keypv, pair->keypv))
            continue;

          do_binding(pair->b, value);
          got_req[pair->reqidx] = 1;
          goto next_pair;
        }

        if(!rest)
          /* TODO(leonerd): This being a runtime abort, we'll have to do
           * something about tidying up the previous variable bindings
           */
          return false;

        switch(rest->type) {
          case INTO_HOLE_LIST:
            break;

          case INTO_PADAV:
            AV *av = (AV *)PAD_SVl(rest->padix);
            av_extend(av, av_count(av)+1);
            if(!key) {
              assert(srche);
              key = hv_iterkeysv(srche);
            }
            if(av_store(av, AvFILL(av)+1, key))
              SvREFCNT_inc_NN(key);
            if(av_store(av, AvFILL(av)+1, value))
              SvREFCNT_inc_NN(value);
            break;

          case INTO_PADHV:
            HV *hv = (HV *)PAD_SVl(rest->padix);
            if(key) {
              if(hv_store_ent(hv, key, value, 0))
                SvREFCNT_inc(value);
            }
            else {
              assert(keypv);
              if(hv_store(hv, keypv, keylen, value, keyhash))
                SvREFCNT_inc(value);
            }
            break;
        }
      }
last_pair:

      for(i = 0; i < b->kvpairs.npairs; i++) {
        struct IntoKVPair *pair = b->kvpairs.pairs + i;
        if(!got_req[pair->reqidx])
          return false;
      }

      return true;
    }

    case INTO_PADSV:
      croak("ARGH! should use do_binding() for type=%d", b->type);
  }

  croak("TODO: unhandled do from SVs case type=%d", b->type);
}

#ifdef HAVE_XOP_DUMP

#define opdump_indent(level, ctx)  S_opdump_indent(aTHX_ level, ctx)
static void S_opdump_indent(pTHX_ int level, struct Perl_OpDumpContext *ctx)
{
  if(level)
    opdump_printf(ctx, "|  ");
  for(int i = 1; i < level; i++)
    opdump_printf(ctx, "   ");
}

#define opdump_binding(b, level, ctx)  S_opdump_binding(aTHX_ b, level, ctx)
static void S_opdump_binding(pTHX_ const struct IntoBinding *b, int level, struct Perl_OpDumpContext *ctx)
{
  const char *name;

  opdump_indent(level, ctx);

  switch(b->type) {
    case INTO_HOLE:
      opdump_printf(ctx, "INTO_HOLE\n");
      break;
    case INTO_HOLE_LIST:
      opdump_printf(ctx, "INTO_HOLE_LIST\n");
      break;

    case INTO_PADSV:
      name = "INTO_PADSV"; goto pad_common;
    case INTO_PADAV:
      name = "INTO_PADAV"; goto pad_common;
    case INTO_PADHV:
      name = "INTO_PADHV"; goto pad_common;
pad_common:
      opdump_printf(ctx, "%s [padix=%zd]\n", name, b->padix);
      break;

    case INTO_LIST:
      name = "INTO_LIST"; goto list_common;
    case INTO_ANONAV:
      name = "INTO_ANONAV"; goto list_common;
    case INTO_ANONHV:
      name = "INTO_ANONHV"; goto list_common;
list_common:
      opdump_printf(ctx, "%s [items=%zd", name, b->list.want_min);
      if(b->list.want_max == (size_t)-1)
        opdump_printf(ctx, "...");
      else if(b->list.want_max > b->list.want_min)
        opdump_printf(ctx, "..%zd", b->list.want_max);

      if(b->list.trailing)
        opdump_printf(ctx, " trailing=%zd]", b->list.trailing);

      opdump_printf(ctx, "]\n");

      for(int i = 0; i < b->list.nitems; i++)
        opdump_binding(b->list.item + i, level + 1, ctx);
      break;

    case INTO_KVPAIR:
      opdump_printf(ctx, "!!INTO_KVPAIR!! [key=<%.*s>%s]\n",
        b->kvpair.keylen > 16 ? 16 : b->kvpair.keylen,
        b->kvpair.keypv,
        b->kvpair.keylen > 16 ? "..." : "");
      break;

    case INTO_KVPAIRS:
      opdump_printf(ctx, "INTO_KVPAIRS {\n");
      for(int i = 0; i < b->kvpairs.npairs; i++) {
        struct IntoKVPair *pair = b->kvpairs.pairs + i;
        opdump_indent(level, ctx);
        opdump_printf(ctx, "- key=<%.*s>%s\n",
          pair->keylen > 16 ? 16 : pair->keylen,
          pair->keypv,
          pair->keylen > 16 ? "..." : "");
        opdump_binding(pair->b, level + 1, ctx);
      }
      if(b->kvpairs.rest) {
        opdump_indent(level, ctx);
        opdump_printf(ctx, "* rest\n");
        opdump_binding(b->kvpairs.rest, level + 1, ctx);
      }
      opdump_indent(level, ctx);
      opdump_printf(ctx, "}\n");
      break;

    default:
      opdump_printf(ctx, "INTO_thing %d\n", b->type);
  }
}

static void dump_into(pTHX_ const OP *o, struct Perl_OpDumpContext *ctx)
{
  const struct IntoBinding *b = (const struct IntoBinding *)cUNOP_AUXo->op_aux;
  opdump_binding(b, 0, ctx);
}
#endif

XOP xop_into1;
static OP *pp_into1(pTHX)
{
  dSP;
  const struct IntoBinding *b = (const struct IntoBinding *)cUNOP_AUX->op_aux;

  SV *sv = TOPs;

  if(check_binding(b, sv) && do_binding(b, sv))
    TOPs = &PL_sv_yes;
  else
    TOPs = &PL_sv_no;

  RETURN;
}

XOP xop_into;
static OP *pp_into(pTHX)
{
  dSP;
  dMARK;
  const struct IntoBinding *b = (const struct IntoBinding *)cUNOP_AUX->op_aux;

  IV got_nitems = SP - MARK;
  bool ok = false;

  if(!check_binding_from_svs(b, MARK + 1, got_nitems))
    goto ret_no;
  if(!do_binding_from_svs(b, MARK + 1, got_nitems))
    goto ret_no;

  ok = true;
ret_no:
  SP -= (got_nitems - 1);
  TOPs = ok ? &PL_sv_yes : &PL_sv_no;

  RETURN;
}

static bool is_scalar_op(OP *o)
{
  switch(o->op_type) {
    case OP_PADSV:
      return true;
  }

  return false;
}

static void parse_into(pTHX_ U32 flags, SV **parsedata, void *hookdata)
{
  /* We don't need to parse anything else for the operator name itself, but we
   * do need to parse the right-hand side outselves. If we just let Perl's
   * regular parser do it, a lot of things will go wrong.
   */
  struct IntoBinding *b;
  Newx(b, 1, struct IntoBinding);
  parse_binding(b);
  *parsedata = newSVuv(PTR2UV(b));

  /* We need to present something valid as a term expression to Perl's actual
   * parser so the grammar still works as an infix operator.
   */
  lex_stuff_pvs("1", 0);
}

static OP *newop_into(pTHX_ U32 flags, OP *lhs, OP *rhs, SV **parsedata, void *hookdata)
{
  /* TODO(leonerd):
   *   (optional eventually): peek at the LHS tree looking for statically
   *   obviously-stupid things about it.
   */

  /* The `rhs` argument we got here ought to just be the OP_CONST 1 */
  if(rhs->op_type != OP_CONST || SvIV(cSVOPx(rhs)->op_sv) != 1)
    croak("ARGH? expected actually parsed RHS of `into` newop to be OP_CONST[1]");
  op_free(rhs);

  /* The real RHS will arrive in parsedata */
  struct IntoBinding *b = INT2PTR(struct IntoBinding *, SvUV(*parsedata));

  if(b->type == INTO_LIST || is_binding_slurpy(b)) {
    lhs = op_contextualize(op_force_list(lhs), G_LIST);
    return newUNOP_AUX_CUSTOM(&pp_into, 0, lhs, (UNOP_AUX_item *)b);
  }
  else {
    lhs = op_contextualize(lhs, G_SCALAR);
    return newUNOP_AUX_CUSTOM(&pp_into1, 0, lhs, (UNOP_AUX_item *)b);
  }
}

struct XSParseInfixHooks infix_into = {
  .cls       = XPI_CLS_MATCH_MISC,

  .parse = &parse_into,
  .new_op = &newop_into,
};

MODULE = Syntax::Operator::Into    PACKAGE = Syntax::Operator::Into

BOOT:
  boot_xs_parse_infix(0.51);

  register_xs_parse_infix("Syntax::Operator::Into::into", &infix_into, NULL);

  XopENTRY_set(&xop_into1, xop_name, "into1");
  XopENTRY_set(&xop_into1, xop_desc, "scalar destructuring bind");
  XopENTRY_set(&xop_into1, xop_class, OA_UNOP_AUX);
#ifdef HAVE_XOP_DUMP
  XopENTRY_set(&xop_into1, xop_dump, &dump_into);
#endif
  Perl_custom_op_register(aTHX_ &pp_into1, &xop_into1);

  XopENTRY_set(&xop_into, xop_name, "into");
  XopENTRY_set(&xop_into, xop_desc, "list destructuring bind");
  XopENTRY_set(&xop_into, xop_class, OA_UNOP_AUX);
#ifdef HAVE_XOP_DUMP
  XopENTRY_set(&xop_into, xop_dump, &dump_into);
#endif
  Perl_custom_op_register(aTHX_ &pp_into, &xop_into);
