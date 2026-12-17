# X-ARF schemas used by the tests

These files are copied from the published X-ARF schemas. They are unchanged.
Copies are kept here because a test must not use the network.

| File | Source |
|---|---|
| `v3/spam.schema.json` | <https://github.com/xarf/schema-discussion/blob/master/schemas/3/spam.schema.json> |
| `v3/xarf_shared.schema.json` | <https://github.com/xarf/schema-discussion/blob/master/schemas/3/xarf_shared.schema.json> |
| `v4/xarf-core.json` | <https://github.com/xarf/xarf-spec/blob/main/schemas/v4/xarf-core.json> |
| `v4/types/messaging-spam.json` | <https://github.com/xarf/xarf-spec/blob/main/schemas/v4/types/messaging-spam.json> |

Fetched on 14 December 2026. The v3 schema is from the deprecated repository
that still holds it, and is `draft-07`. The v4 schemas are `draft 2020-12`.

Licence: MIT. The v3 files are Copyright 2020 Abusix Inc.; the v4 files are
Copyright 2025 XARF Project.

`t/xarf-schema.t` checks the files that `xarf()` writes against these schemas.
The test skips when no JSON schema validator is installed.
