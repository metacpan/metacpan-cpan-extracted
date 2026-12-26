#define newUNOP_CUSTOM(func, flags, first) S_newUNOP_CUSTOM(aTHX_ func, flags, first)
static OP *S_newUNOP_CUSTOM(pTHX_ OP *(*func)(pTHX), U32 flags, OP *first)
{
  OP *unop = newUNOP(OP_CUSTOM, flags, first);
  unop->op_ppaddr = func;
  return unop;
}
