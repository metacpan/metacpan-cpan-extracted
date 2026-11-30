void
_allocator_hook(fail_after)
    IV fail_after
  CODE:
    hook_fail_after = fail_after;
    hook_calls = 0;
    hook_live = 0;
    imgpix_set_allocator(&hooked_allocator);

void
_allocator_restore()
  CODE:
    imgpix_set_allocator(NULL);

IV
_allocator_calls()
  CODE:
    RETVAL = hook_calls;
  OUTPUT:
    RETVAL

IV
_allocator_live()
  CODE:
    RETVAL = hook_live;
  OUTPUT:
    RETVAL
