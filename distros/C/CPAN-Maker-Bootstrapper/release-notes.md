# CPAN::Maker::Bootstrapper 2.6.8 Release Notes

## Overview

This release is about not losing your files. `cmb` no longer replaces a
file that differs from the one in the new project unless you use
`--force`, and `make clean` no longer deletes modules that you wrote. A
directory of existing modules can now be converted to a project in
place, with `cmb --import . --installdir .`. A configuration file is no
longer required, and `make workflow` works again.

There are no dependency changes. Existing projects get the build system
changes with `make update`. See "Upgrading an Existing Project" before
you do that.

---

## Existing Files Are Not Replaced

Previously, a new project was copied over whatever was already in the
installation directory. If there was no `Makefile`, `cmb` replaced
modules with an empty stub, and replaced `.gitignore` and `config.mk`,
without a warning. With `--force`, `Makefile`, `buildspec.yml` and
`.includes/` were removed before the build, so a failed build left the
project without them.

**Without `--force`,** `cmb` lists the files that would be replaced and
stops without changing anything. Files that are identical do not count.
A `.pm` file that has no `.pm.in` file does count, because `make` would
overwrite it.

**With `--force`,** `cmb` names each file as it replaces it, including
your modules. Nothing in the installation directory is changed until the
build has succeeded.

**`.gitignore` is merged.** Missing lines are added to an existing
`.gitignore`, with or without `--force`.

This replaces the earlier check for an existing `Makefile`.

---

## An Existing README.md Is Kept

If the installation directory, or a project that you import, already has
a `README.md`, it becomes `README.md.in`, and `README.md` is created
from it. Edit `README.md.in` from then on. This means that `cmb` can be
run in a new repository that already has a README.

An existing `README.md.in` is now used by the first build. Previously it
was ignored, and `README.md` was created from the POD.

---

## Converting a Directory in Place

An import directory can now also be the installation directory:

    cd My-App
    cmb --import . --installdir .

Once the build has succeeded, each imported module and Perl script is
replaced by its `.in` file, and all other files stay where they are.
Modules outside `lib/` and Perl scripts outside `bin/` are moved there.
Use `--dry-run` to see the plan first, and `--exclude` for directories
that should be left alone, such as `examples/`.

An installation directory *inside* an import directory is still refused.

Three changes to what is imported go with this. The first two apply to
every import:

- `local/` and `blib/` at the top of an import directory are always
  excluded.
- `.sh` and `.dat` files under `t/` and `xt/` stay there, as documented.
  They were imported as scripts, into `bin/`.
- When you convert a directory in place, shell scripts and `.dat` files
  outside `bin/` are not moved.

---

## Syntax Checking During an Import

The first build of an import no longer checks syntax by default, because
the modules that your files need may not be installed yet. This is what
the documentation already said. Use `--syntax` to turn it on.

A new project created from a stub is still checked, and `--no-syntax`
turns that off. Later builds with `make` are not affected.

---

## No Configuration File Is Needed

`cmb` died with `Can't call method "get_config" on an undefined value`
if there was no `~/.gitconfig` or other configuration file. It now uses
the defaults. If your name or email address is not known, a new project
shows how to set them.

If the file named with `--config` or `CPAN_MAKER_CONFIG` does not exist,
`cmb` warns you and uses the defaults. Previously it died with the same
message.

---

## Build System Changes

**Generated `.pm` files are read-only again,** as documented, for every
`POD` setting.

**The build stops if a `.pm` file in `lib/` has no `.pm.in` file.**
Otherwise a module whose `.pm.in` file had been removed, with `git rm`
for example, was still added to the distribution. The message says
whether to remove the file or to rename it.

**`make clean` keeps `.pm` files that it did not create.** Since 2.6.5
it removed every `.pm` file in `lib/`, including one that you had just
written. A writable `.pm` file that has no `.pm.in` file is now kept,
with a warning.

**`make workflow` works again.** It could not install `build-requires`,
which was missing from the distribution, and it did not create
`builder`.

**Managed files are made read-only for everyone** (`chmod a-w`),
independent of your umask.

---

## Upgrading an Existing Project

Run `make update` to get the build system changes. Then:

- If the build stops because of a `.pm` file that has no `.pm.in` file,
  it is probably left over from a module that you removed. Files created
  by earlier versions are writable, so `make clean` does not remove
  them. Remove them yourself.
- If your `project.mk` creates a `.pm` file directly, change it to
  create a `.pm.in` file.
- Scripts that run `cmb` in a directory that already has files may now
  need `--force`.

---

## New Test Files

- **`t/install-safety.t`** - existing files, `README.md`, converting a
  directory, imports, syntax checking and the author warning.
- **`t/module-sources.t`** - read-only modules, modules without a
  `.pm.in` file, and `make clean`.
- **`t/config.t`** - missing configuration files.
