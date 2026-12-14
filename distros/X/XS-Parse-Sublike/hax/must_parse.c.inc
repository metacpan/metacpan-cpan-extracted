/* vi: set ft=c : */

/* TODO: likely we want to move this behaviour to core perl, perhaps gated by
 *   a flag like PARSE_THROW
 */

#if HAVE_PERL_VERSION(5,44,0)
#  define croak_parser_error()  defer_error(NULL)
#elif HAVE_PERL_VERSION(5,38,0)
/* before perl 5.44, defer_error() was called qerror() but not actually made
 * visible in a shortname macro */
#  define croak_parser_error()  Perl_qerror(aTHX_ NULL)
#else
/* before perl 5.38, the qerror(NULL) API did not exist; we have to do it
 * manually. Perl has (probably?) been collecting these up in ERRSV */
#  define croak_parser_error()  croak_sv(ERRSV)
#endif

#define must_parse_arithexpr(flags)  S_must_parse_arithexpr(aTHX_ flags)
OP *S_must_parse_arithexpr(pTHX_ U32 flags)
{
  assert(PL_parser->error_count == 0);
  OP *ret = parse_arithexpr(flags);
  if(PL_parser->error_count) {
    op_free(ret);
    croak_parser_error();
  }
  return ret;
}

#define must_parse_block(flags)  S_must_parse_block(aTHX_ flags)
OP *S_must_parse_block(pTHX_ U32 flags)
{
  assert(PL_parser->error_count == 0);
  OP *ret = parse_block(flags);
  if(PL_parser->error_count) {
    op_free(ret);
    croak_parser_error();
  }
  return ret;
}

#define must_parse_fullexpr(flags)  S_must_parse_fullexpr(aTHX_ flags)
OP *S_must_parse_fullexpr(pTHX_ U32 flags)
{
  assert(PL_parser->error_count == 0);
  OP *ret = parse_fullexpr(flags);
  if(PL_parser->error_count) {
    op_free(ret);
    croak_parser_error();
  }
  return ret;
}

#define must_parse_listexpr(flags)  S_must_parse_listexpr(aTHX_ flags)
OP *S_must_parse_listexpr(pTHX_ U32 flags)
{
  assert(PL_parser->error_count == 0);
  OP *ret = parse_listexpr(flags);
  if(PL_parser->error_count) {
    op_free(ret);
    croak_parser_error();
  }
  return ret;
}

#define must_parse_termexpr(flags)  S_must_parse_termexpr(aTHX_ flags)
OP *S_must_parse_termexpr(pTHX_ U32 flags)
{
  assert(PL_parser->error_count == 0);
  OP *ret = parse_termexpr(flags);
  if(PL_parser->error_count) {
    op_free(ret);
    croak_parser_error();
  }
  return ret;
}
