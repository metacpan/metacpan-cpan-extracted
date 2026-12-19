# Redux notes

The previous PETSGI prototype remains available separately as a design and code
reference. This redux intentionally changes the center of the implementation:

- CGI/shared hosting is the reference deployment rather than an adapter added later.
- `Dispatch::Fu` is the required operation-dispatch mechanism.
- PETdisk MAX and Meatloaf are separate bindings from the start.
- directory listings are semantic application responses rendered by bindings.
- SQLite is no longer part of the base runtime; a core-only file session store is included.
- subscriptions are not a primary framework concept.
- tokenized BASIC is the first executable renderer; assembler integration is deferred.

Useful code retained in revised form includes the PETdisk mock, BASIC tokenizer,
file materializer, file service, target profiles, and dynamic-view concept.
