# Vulnerabilities

Agents report their installed packages, how many updates are waiting,
and known vulnerabilities, along with their inventory, using each OS's
own tools. Instances without a way to check are counted as unchecked,
never as clean.

## Where It Comes From

| OS | Packages | Vulnerabilities |
|---|---|---|
| FreeBSD | `pkg query` | `pkg audit` |
| Debian, Ubuntu | `dpkg-query` | `debsecan`, only findings with a fix out unless the agent says otherwise |
| RHEL and its relatives | `rpm` | `dnf updateinfo` |
| SUSE, openSUSE | `rpm` | `zypper list-patches` |
| Arch | `pacman -Q` | `arch-audit` |
| Gentoo | the Portage database | `glsa-check` |
| Alpine | `apk list` | Trivy, if installed |

Where [Trivy](https://trivy.dev/) is installed on an agent, it adds the
vulnerabilities of language packages, such as jars and Python, Node, Go,
and Rust packages, each with the file it was found in as its target, and
checks OS packages where there is no other way to. Trivy's findings come
with a severity and fixed version. Setting it up is under
[Optional Tools](https://github.com/VVelox/Monitoring-Sneck-DangerNoodle-Agent/blob/main/docs/install.md#optional-tools)
in the agent's docs.

Each package has its name, version, arch, origin, the port origin or
source package it was built from, and the package manager. Each finding
has the package, its version, the vulnerability ID, such as a VuXML ID,
CVE, or advisory ID, its CVEs, a summary and URL, and where known, its
severity, fixed version, what found it, and its target. A finding that
goes away is kept as removed, and one that comes back keeps when it was
first reported.

## Packages

```
dangernoodle package summary -n openssl
dangernoodle package list -n openssl --version '<3.0.14' -O freebsd
```

- summary :: How many instances have each version.
- list :: Each instance's matching packages, with the version a pending
  update would bring, if any. `-r` includes ones since removed.

`--updates` shows only packages with an update pending, on the host or
in its jails, going by what each package database last knew. Pending
updates are not known for containers.

```
dangernoodle package list --updates -g web
dangernoodle package summary --updates -n openssl
```

`-n` takes name patterns. `--version` is a pattern, such as `3.0.*`, or
a comparison, such as `'<3.0.14'` or `'>=1.1.1'`. Comparisons work the
way dpkg's do, which is right for nearly every version but not exact for
all. If the comparison has no epoch, the package's is ignored, so
`<3.0.14` matches pkg's `3.0.13,1`. Both `summary` and `list` take the
instance filter.

## Inside OSLVMs

Agents also report what is installed inside running OSLVMs, jails and
containers, shown alongside the host's own, with the OSLVM in the
`oslvm` column as `kind/name`, such as `jail/www` or `lxc/web`.

- Jails :: Checked by the host's `pkg audit` against the host's
  vulnerability database, so every jail is held to the same one.
- LXC, Incus, LXD, and nspawn containers :: Read through the
  container's root by the host's own package tool, and checked by Trivy,
  if installed on the host.
- Docker and Podman containers :: Running or not, both their packages
  and their vulnerabilities come from a Trivy scan of the image each was
  made from, shared by every container from that image. The image is in
  the `image` column, and their `source` is `trivy image`.
- Host root :: An OSLVM whose root is the host's `/` is left out, as
  its packages are the host's.

```
dangernoodle vuln list --oslvm 'jail/*' --severity critical
dangernoodle vuln list --no-host -g web
dangernoodle package list -n openssl --oslvm jail/www
```

- `--oslvm` :: Only findings inside OSLVMs matching these patterns.
- `--host`, `--no-host` :: Only the host's own, or only those inside
  OSLVMs.
- `--image` :: Patterns for the image of a Docker or Podman container,
  so `vuln list --image 'redis:*'` shows what rebuilding it would fix.
- summary :: The `oslvms` column counts how many OSLVMs have each
  vulnerability, on top of `instances`.
- Exceptions :: `--oslvm` on an exception covers only findings inside
  matching OSLVMs, never the host's own. Without it, an exception covers
  the host and its jails alike. `--image` covers a finding in matching
  images wherever they run.
- Fixing :: `vuln fix` upgrades a jail's packages inside that jail, via
  `pkg -j`, so the jail's own pkg config and ABI are used. Findings in
  containers are left out and listed, as `package_upgrade` cannot reach
  into them, and those in images say which image to rebuild.
- Counts :: The extend counts stay the host's own, so existing graphs do
  not jump, with `oslvm_vulnerabilities` and `oslvms_vulnerable` added.
- SBOMs :: `package export` is the host's own.

An OSLVM whose packages cannot be read, a stopped system container, or
a Docker or Podman container whose image has not been scanned yet, is
left as it was, not marked clean.

## Findings

```
dangernoodle vuln summary
dangernoodle vuln summary --severity critical,high --fixable
dangernoodle vuln list --cve CVE-2024-6387
dangernoodle vuln list --overdue --severity critical,high
dangernoodle vuln list --exposed --severity critical,high
```

- summary :: Each vulnerability, worst first, with how many instances
  have it and how many of those are overdue, plus how many instances are
  vulnerable, checked, and not checked. Findings covered by an exception
  are counted but not listed.
- list :: Each instance's findings, with how long each has been open, its
  SLA, if it is overdue, and the exception covering it, if any. `-r`
  includes removed ones. `--show-cves` adds a `cves` column with each
  finding's CVEs, useful where its ID is not a CVE, such as a FreeBSD
  VuXML ID.

Both take these, plus the instance filter.

- `--id`, `--cve`, `-p` :: Patterns for the vulnerability ID, CVE, and
  package. `--cve` matches any of a finding's CVEs and its ID.
- `--severity` :: One or more of critical, high, medium, low, and
  unknown. Unknown also matches findings without a severity.
- `--fixable` :: Only findings with a fixed version.

## Exposure

Each finding has an exposure, going by the packages the agent says its
listening sockets and running processes use, counting both their
binaries and the libraries they have loaded. So an OpenSSL hole shows up
on nginx's port, as nginx loads libssl. A finding counts for a package
with the same name or one built from it, matched the same way as when
fixing.

- listening :: Something listening on an address other than loopback
  uses it. `exposed_on` has the sockets, such as `tcp/443 nginx`.
- local :: Only something listening on loopback does.
- running :: Something running uses it, but nothing listening.
- installed :: Nothing running uses it.
- unknown :: The agent did not say, such as for a language package
  Trivy found, an older agent, or one with `packages.running` in `inventory_skip`.

`vuln list` puts the most exposed first, and `vuln summary`'s `exposed`
column is how many instances have it listening. `--exposure` takes any
of those, `--exposed` is just listening, `--no-exposed` everything else,
and `--running` listening, local, and running.

This is what processes have loaded now, not what could be reached. A
library only loaded by a cron job that is not running at the time counts
as installed, and something listening on an address a firewall blocks
still counts as listening.

## SLAs and Fix Times

Each finding has an SLA, how many days one of its severity may stay open,
set by the `vuln_sla_*` settings, see
[Configuration](configuration.md#vulnerability-slas). It is overdue once
it has been open longer, counted from when it was first reported, even
if it went away and came back. Covered findings are never overdue.

- `vuln list --overdue` :: Only overdue findings. `--no-overdue` leaves
  them out.
- `vuln summary` :: Counts how many instances have each open past its
  SLA.
- `vuln mttr` :: For findings fixed within `--since`, 90 days by
  default: count, mean, median, and longest time open, per severity,
  worst first, then per primary group, with `*` for every group.

```
dangernoodle vuln mttr --since 30d -g web
```

Covered findings are left out of `vuln mttr`, as they were not fixed. A
finding also goes away when its package is removed, or when the scanner
reports it under another ID, so those count as fixed too. Removed
findings are kept for `prune_inventory` days, which limits how far back
`vuln mttr` can look.

`dangernoodle extend` has the overdue counts, overall and per severity,
and the mean time to remediate per severity, for LibreNMS to alert on.
See [LibreNMS](librenms.md).

## Exceptions

A vulnerability exception marks findings as dealt with on a set of
instances, so they drop out of `vuln summary`, the SLAs, and the extend
counts, while `vuln list` still shows them with the exception covering
them.

```
dangernoodle vuln-exception create --cve CVE-2024-6387 -g batch -u 2026-12-31 -d 'no sshd exposed, OPS-12'
dangernoodle vuln-exception create -p 'org.apache.logging.log4j:*' --target '/opt/legacy/*' \
    --state not_affected --justification code_not_reachable -u 2027-03-31 -d 'JndiLookup removed'
dangernoodle vuln list --accepted
dangernoodle vuln-exception list
dangernoodle vuln-exception show 3
dangernoodle vuln-exception edit 3 -u 2027-06-30
dangernoodle vuln-exception history 3
dangernoodle vuln-exception delete 3
```

- What :: `--id`, `--cve`, `-p`, and `--target` patterns for the
  vulnerability ID, CVE, package, and the file a language package was
  found in. At least one is needed, and every one given must match.
  Findings without a target never match `--target`. A perl, python, or
  php module given to `-p` as in a
  [packages var](cmdb/packages.md#language-modules-and-mappings), such
  as `perl:JSON::XS` or `python:requests@3.12`, matches its package on
  every OS, `p5-JSON-XS` on FreeBSD and `libjson-xs-perl` on Debian
  alike.
- Where :: `-s`, `-g`, `-i`, `-O`, `-R`, `-K`, and `--var`, the same as
  waivers. Leaving them out covers every instance.
- State :: `accepted`, the default, for a known risk being lived with,
  or `not_affected`, for a finding that does not apply.
- Justification :: For not affected, one of `code_not_present`,
  `code_not_reachable`, `requires_configuration`,
  `requires_dependency`, `requires_environment`,
  `protected_by_compiler`, `protected_at_runtime`,
  `protected_at_perimeter`, or `protected_by_mitigating_control`, the
  same as CycloneDX. On edit, `--no-justification` drops it, as does
  changing the state back to accepted.
- Why and until :: `-d` and `-u` are required, and `--ticket` adds a
  ticket ID. A bare date means through the end of that day.

Exceptions are matched when findings are read, so changes and expiry
apply at once. When more than one matches, the oldest wins.
`vuln list --accepted` shows only covered findings, and `--no-accepted`
leaves them out. `vuln-exception show` lists what one covers now, `list`
leaves out expired ones unless `-e` is given, and `edit`, `delete`, and
`history` work as for waivers. In SBOMs, exceptions become the CycloneDX
analysis of the finding, making the export a VEX.

## Fixing Them

`vuln fix` builds a `package_upgrade` job against only the instances
with matching findings, upgrading the packages they need.

```
dangernoodle vuln fix --cve CVE-2024-6387 --dry-run
dangernoodle vuln fix --severity critical -g web --canary-count 1 --batch 25% --sneckary http
```

That second one upgrades one random instance first, then the rest 25%
at a time, halting if the canary's `http` sneck check is not ok after.

- Which findings :: Those matching its filters that are present, not
  covered by an exception, and have a fixed version.
  `--include-unfixed` also tries those without one.
- Which packages :: Each finding is mapped to the installed packages on
  its instance named the same, or built from it, by their origin. So a
  debsecan finding for the source package `openssl` upgrades the binary
  packages `libssl3` and `openssl`.
- Left out :: Findings in language packages, as `package_upgrade` cannot
  upgrade jars or pip packages, and findings with no installed package
  to upgrade. They are listed, with the reason.
- The job :: One job, run on only the affected instances, upgrading the
  combined list of packages. Each agent only upgrades what it has.
- Staging :: It takes the same staging options as `job create`, so a
  fix can roll out a few machines at a time. See
  [Rollouts](rollouts.md).
- Order :: Instances are fixed most exposed first, so they fill the
  first batches after any canaries, and the dry run shows each one's
  most exposed finding. See [Exposure](#exposure).
- Upgrade options :: `--allow-full`, `--update-db`, and
  `--include-phased` are the same as for a `package_upgrade` job. See
  [Upgrading Packages](jobs/packages.md#upgrading-packages).

`--dry-run` shows the packages per instance, what was left out and why,
and the Arch instances that need `--allow-full`. `-n`, `-d`, and
`--ticket` set its name, description, and ticket, and by default it is
named `vuln-fix` and described by the vulnerabilities it fixes. When
jobs need signing, sign it with `job sign`. Once it runs, agents push
their inventory, so fixed findings clear right away.

## SBOMs

`package export` writes an SBOM of what is installed, with its known
vulnerabilities, as CycloneDX 1.6 or SPDX 2.3 JSON, for tools such as
Dependency-Track or Grype.

```
dangernoodle package export --format cyclonedx -i web-01 > web-01.cdx.json
dangernoodle package export --format spdx -g web -o /var/tmp/sboms
dangernoodle package export --format cyclonedx -O freebsd --combined -o freebsd.cdx.json
```

- Shape :: Each instance is a device holding its packages.
- Package URLs :: For deb, rpm, apk, and alpm packages, and
  `pkg:generic` for FreeBSD and Gentoo, which have no official type.
- Licenses :: Not collected, so left out.
- Exceptions :: Become the CycloneDX analysis of the finding. `accepted` is
  `exploitable` with `will_not_fix`, and `not_affected` carries its
  justification. In SPDX, they are noted in the comment.
- Output :: One instance goes to standard output or the `-o` file.
  Several go to a dir given by `-o`, one file each named by full name,
  or with `--combined`, into one document.

Instances whose agent has not reported packages are left out.
