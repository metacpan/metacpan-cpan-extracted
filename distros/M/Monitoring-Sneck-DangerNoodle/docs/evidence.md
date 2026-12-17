# Evidence

An evidence document is everything DangerNoodle knows about a set of
instances at one moment, written out as a single file for an auditor.
It covers their inventory, drift, vulnerabilities, compliance, the
waivers and exceptions that apply to them, the keys their agents trust,
and who ran what on them. Three things back it up:

- Audit log :: Its SHA-256 goes in the audit log. With `audit_chain`
  on, that entry is chained to the ones around it and sent to your
  SIEM, which keeps its own copy.
- Kept copy :: The server keeps a gzipped copy, so the document can be
  fetched again exactly as it was made.
- Signatures :: People can sign it with their SSH keys, the same keys
  used for [signing jobs](signing.md), and anyone can check those with
  plain `ssh-keygen`.

The copy in the database is only as trustworthy as the server. The hash
in your SIEM is what proves a document has not changed since it was
made.

## Making One

```
dangernoodle evidence create -g web -F markdown -o web.md --sign
dangernoodle evidence create --split group -o ./evidence
dangernoodle evidence create -i web-01 --section vulns,jobs --since 90d -o web-01.json
```

It takes the usual [instance filter](concepts.md). The hash of each
document made is printed to standard error.

- `-F` :: The format: `json` (the default), `markdown`, or `text`. The
  hash, the kept copy, and any signature all cover the exact bytes of
  the format you pick. JSON is ASCII only with sorted keys. Markdown and
  text are UTF-8.
- `--section` :: Which sections to include. All of them by default.
- `--type` :: Only these inventory types or area sections.
- `--since` :: How far back jobs go, as an age such as `30d` or as a
  time. The default is 30 days.
- `--split` :: One document per `instance` or per primary `group`. Each
  gets its own hash, and -o must be a directory.
- `-o` :: Where to write it. Without -o, a single document goes to
  standard output. Files are named by the server, such as
  `evidence-12.md` or `evidence-13-web.md`.
- `--sign` :: Sign each document with your key in ssh-agent, or with
  `--key` and `--key-path` as for `job sign`, and write the signature
  next to it as `.sig`.

## What Is in It

- `instance` :: What `instance show` gives.
- `inventory` :: Every inventory type, or those given by `--type`. Area
  sections from other distros, see
  [Areas From Other Distros](inventory.md#areas-from-other-distros),
  are included when the instance has rows of them, each row's fields
  as columns.
- `drift` :: The instance's CMDB system and its `cmdb drift` rows.
- `vulns` :: Its findings, most exposed first, each with its exposure and
  any exception that covers it.
- `compliance` :: Its sneck status and compliance results.
- `waivers` :: The compliance waivers and vulnerability exceptions still
  in force that match any of its instances, at the top of the document.
- `jobs` :: Each task in the period, with its job, who made it, who signed
  the job (or its cron or template) and with which key, and how it went.
  Job details and task output are never included.
- `trust` :: The keys its agent trusts and its agent settings, as in
  `trust list`. The users those keys belong to are only shown to people
  with `key.list`.

The header has the ID, when it was made and by whom, the server
version, the filter as given, the sections, and the start of the
period.

## Afterwards

```
dangernoodle evidence list --since 90d
dangernoodle evidence show 12
dangernoodle evidence get 12 -o web.md
dangernoodle evidence sign 12
dangernoodle evidence verify web.md
```

- `list` :: The documents kept, newest first. `--by` filters on who made
  them.
- `show` :: The hash, instances, filter, and signatures of one document,
  with what the key table now says about each signer's key: `current`,
  `expired`, `removed`, or `unknown`.
- `get` :: Writes the kept copy, plus its signatures as `.sig`,
  `.2.sig`, and so on.
- `sign` :: Signs a kept document, such as when a second person signs
  off.
- `verify` :: Hashes a file and asks the server whether it made a
  document with that hash, then checks the signatures: `FILE.sig` if it
  exists, or those given with `--signature`. It exits non-zero if
  either check fails.

## Checking Without DangerNoodle

Signatures use the `dangernoodle-evidence` namespace, so they cannot be
passed off as job signatures. With an allowed signers file listing the
signers:

```
ssh-keygen -Y verify -f allowed_signers -I jdoe -n dangernoodle-evidence -s web.md.sig < web.md
sha256sum web.md
```

Compare the hash with the `evidence.create` entry in the audit log:

```
{"event":"evidence.create","who":"nss:jdoe","ok":1,"evidence":[{"id":12,"sha256":"9f86d0...","label":null}],...}
```

`evidence.sign`, `evidence.get`, and `evidence.verify` are logged with
the ID and hash as well, and signing also logs the key's fingerprint.

## Who May

A single permission, `evidence`, covers making, listing, fetching,
signing, and verifying documents. Making a document reads, for each
instance covered, everything that `instance.list`, `inventory.list`,
`cmdb.list`, `compliance.list`, `sneck.list`, `job.list`, `waiver.list`,
and `vuln_exception.list` would show, without needing those
permissions. So anyone with `evidence` can see all of that through the
document. A kept document is only visible to someone whose `evidence`
entry covers every instance in it. See
[Permissions](acl-permissions.md#what-agents-report).

Documents are never deleted, and nothing in them changes except the
signatures added to them.
