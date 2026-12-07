void
_allocator_hook(fail_after, pattern = 0xA5)
    IV fail_after
    IV pattern
  CODE:
    hook_fail_after = fail_after;
    hook_calls = 0;
    hook_live = 0;
    hook_bytes = 0;
    hook_pattern = (int)(pattern & 0xFF);
    vidfrm_set_allocator(&hooked_allocator);

void
_allocator_restore()
  CODE:
    vidfrm_set_allocator(NULL);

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

UV
_allocator_bytes()
  CODE:
    RETVAL = hook_bytes;
  OUTPUT:
    RETVAL

