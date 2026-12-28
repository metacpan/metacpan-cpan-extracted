# Coming from Sigma

Sigma is the generic detection format... a YAML signature language written
once and compiled to whatever SIEM backend runs it, Splunk, Elastic, or the
next one. Baphomet is not a SIEM, but beside banishing it is a live
[detection engine](log-analysis.md), and its `json` rule type was built on
Sigma's detection model on purpose, so a Sigma rule over a log source Baphomet
can parse ports almost verbatim. The difference is where it runs:
Sigma is a query compiled against a data lake, here it is a matcher run live
on a log stream, and the verdict is a banishment, or a detection `sighting`,
not a dashboard alert.

## The concept map

| Sigma                                        | here                                                                                           |
|----------------------------------------------|------------------------------------------------------------------------------------------------|
| `detection:` named selections                | `selections`, each a list of predicates                                                        |
| `condition`                                  | `condition`... `and`/`or`/`not`, `all of them`, `1 of them`, `N of <prefix>_*`                 |
| `field: value`                               | a `gate`/selection predicate over a flattened field                                            |
| `\|contains` / `\|startswith` / `\|endswith` | `op: contains` / `startswith` / `endswith`                                                     |
| `\|re`                                       | `op: re` (a tokened regexp)                                                                    |
| `\|cidr`                                     | `op: cidr`                                                                                     |
| `\|base64` / `\|base64offset`                | `decode: [ base64 ]` / `[ base64offset ]`                                                      |
| `\|wide` / `\|utf16le` / `\|utf16be`         | `decode: [ utf16le ]` / ... (`wide` an alias)                                                  |
| `\|windash`                                  | `decode: [ windash ]`                                                                          |
| `\|lt` / `\|lte` / `\|gt` / `\|gte`          | `op: lt` / `le` / `gt` / `ge`                                                                  |
| `\|cased`                                    | the default (Baphomet matches case-sensitively); `nocase: true` is Sigma's default-insensitive |
| `\|fieldref`                                 | `fieldref`, comparing to another field's live value                                            |
| `\|exists: true` / `\|exists: false`         | `op: exists` / `op: exists` with `negate`                                                      |
| `\|expand`                                   | a `values` list, or a `namtar_list` gate (spliced at conversion)                               |
| `field: null` / absent                       | `op: exists` with `negate`                                                                     |
| `title` / `description`                      | `msg`                                                                                          |
| `level`                                      | `severity` (informational->info, else 1:1)                                                     |
| `tags: attack.tXXXX`                         | `attack`                                                                                       |
| `id` / `references`                          | `references`                                                                                   |
| `logsource` (product/service)                | the rule type, parser, and `daemons`                                                           |
| the query verdict                            | a `sighting` (detection rule) or a ban                                                         |

## The modifier surface, matched

The whole of Sigma's field-modifier vocabulary lands on the json rule's
predicate layer (see [rules](rules.md)):

- The string ops `contains`/`startswith`/`endswith`, the regexp `re`, the
  numeric `lt`/`le`/`gt`/`ge`, and `cidr` membership are all `op:` values.
- The transforms `base64`, `base64offset`, `utf16le`/`utf16be`/`wide`,
  `windash`, and `url` are a `decode:` chain, run left to right before the
  compare... `decode: [ base64, utf16le ]` with `op: contains` is the
  PowerShell `-enc` shape. `windash` folds the Unicode dashes to `-` and
  leaves a `/` be, so a flag that may be written either way wants both as
  values.
- `all` (every value must match), `negate` (invert, holding on an absent
  field, Sigma's field-absent semantics), `nocase` (case-fold the compare),
  `fieldref` (compare to another field), and `exists` (field presence) round
  it out.
- `expand` is the one that resolves at conversion rather than at match... a
  placeholder becomes a literal `values` list, or, for a config-managed set, a
  `namtar_list` gate.

So every modifier in the table above has somewhere to go.

## Porting a rule

There is no converter command yet, so a Sigma rule ports by hand, and for a
supported log source the translation is mechanical.

1. **Check the logsource.** A `product: linux` service becomes a `syslog`
   rule with a `daemons` gate; a webserver category an `http` or `http_error`
   rule; a generic JSON log a `json` rule. A windows or sysmon source has no
   parser here, unless it is forwarded as syslog.
2. **Selections become selections.** Each `detection` selection maps to a
   `selections` entry, and each `field: value` (with its modifiers) to a
   predicate per the concept map. A json rule's fields are the flattened dotted
   paths (`attr.remote`, `process.command_line`).
3. **The condition carries over** near-verbatim... `and`/`or`/`not`, the
   `all of them` / `1 of them` / `N of <prefix>_*` quantifiers.
4. **Carry the metadata.** `title`/`description` to `msg`, `level` to
   `severity`, `tags` to `attack`, `references` to `references`.
5. **Choose ban or detect.** A Sigma rule alerts and does not firewall, so it
   is naturally a `detection_var: [ SRC ]` rule, or a `ban_var` to turn it into
   a ban... see [the two verdicts](log-analysis.md#the-two-verdicts).
6. **Add tests and verify.** Paste sample lines into a `tests:` block and run
   them with `baphomet check_rules`... see [tests](rules.md#tests).
