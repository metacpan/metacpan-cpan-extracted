package CPAN::Maker::Bootstrapper;

use strict;
use warnings;

use CLI::Simple 2.8.0 ();
use CLI::Simple::Constants qw(:booleans);
use IO::Interactive qw(is_interactive);

use Role::Tiny::With;

with 'CPAN::Maker::Role::ModuleUtils';

CLI::Simple->import(qw(:roles .roles/*/role.yml));

our $VERSION   = '2.6.8';
our $GIT_SHA   = 'b2a3581e9cdb67303154f8c0ef401cd8f0f01cba';
our $GIT_DIRTY = '2.0.0-54-gb2a3581e9cdb67303154f8c0ef401cd8f0f01cba';

with 'CPAN::Maker::Bootstrapper::Role::Init';

use parent qw(CLI::Simple);

__PACKAGE__->use_log4perl( level => 'info', color => $TRUE, info_color => 'white' );

caller or exit __PACKAGE__->main;

1;

## no critic

__END__

=pod

=encoding utf8

=head1 NAME

CPAN::Maker::Bootstrapper - A complete build, dependency, and release framework for CPAN distributions

=head1 SYNOPSIS

  # Bootstrap an existing project
  cd /path/to/Foo-Bar
  cmb --import .

  # Create a configuration file (recommended first-time setup)
  cmb create-config > ~/.cpan-makerrc
  export CPAN_MAKER_CONFIG=$HOME/.cpan-makerrc

  # Create a new plain Perl module project
  cmb --module My::New::Module

  # Create a CLI module project (inherits from CLI::Simple)
  cmb --module My::New::CLI --stub cli

  # Use a custom stub
  cmb --module My::Module --stub /path/to/mystub.pm

  # Import files from another project
  mkdir My-Module
  cd My-Module
  cmb -I /path/to/my-module/lib -I /path/to/my-module/bin \
   --installdir .

  # Install into a specific directory
  cmb --module My::Module --installdir ~/git/My-Module

  # Override git identity
  cmb --module My::Module --username "Rob Lauer" --email rob@example.org

=head1 DESCRIPTION

C<CPAN::Maker::Bootstrapper> provides a complete development framework
for building, testing, maintaining, and releasing CPAN distributions.

It can scaffold a new Perl project or import an existing one, installing
a managed build framework that carries the project from source through
testing, dependency management, distribution, and release.

Core features include:

=over 4

=item * Automatic discovery, classification, and maintenance of
distribution dependencies, with independent dependency management for
author tests

=item * Conventional testing targets for distribution, author, and
smoke tests, with extensible project-specific testing and release
qualification workflows

=item * Syntax checking, perltidy, perlcritic, POD checking, and other
build-time quality gates

=item * Project-local dependency installation coupled with syntax
checking of modules and scripts to help expose undeclared dependencies

=item * Extensible project-specific build logic through F<project.mk>
without modifying managed build files

=item * Semantic versioning, release-note generation, CI workflow
support, and optional CPAN publishing through the PAUSE plugin

=item * DarkPAN dependency manifests for distributions that depend on
modules published outside CPAN

=item * Build-system update checks and managed-file drift detection,
with support for upgrading and refreshing the framework

=back

=head1 QUICK START

Install the bootstrapper and its dependencies:

 cpanm CPAN::Maker::Bootstrapper

I<Note: Before scaffolding your first project, consider running C<create-config>
to set up a personal configuration file - it pre-populates your git
identity, GitHub username, and preferred project directory so you never
have to pass them on the command line. See L</CONFIGURATION> for details.>

=head2 Scaffolding a new project from the default stub

 cmb --module My::Module

or

 # create a directory for the new CPAN distribution
 mkdir My-Module

 # cd into the directory
 cd My-Module

 # scaffold the project
 cmb --installdir .

The bootstrapper derives the primary module name from the directory
name (C<My::Module> in this example). It then installs the build
system, generates the stub source and test files, and runs C<make>
automatically to create the first distribution tarball.

By default the final build step applies full linting: syntax
checking (C<perl -wc>), perltidy conformance, and perlcritic at its
default severity (5 - the most severe violations only).

=head2 Bootstrapping an existing project

If you already have a Perl project, run C<cmb> from the project root
and import the current directory:

  cd Foo-Bar
  cmb --import .

When exactly one import directory is supplied and neither C<--module>
nor C<--installdir> determines the module name, the bootstrapper derives
the primary module name from the import directory. In this example,
F<Foo-Bar> implies C<Foo::Bar>.

Use C<--dry-run> first if you want to inspect the import plan without
creating files or running the generated build:

  cmb --import . --dry-run

You may also import from multiple directories and specify the primary
module explicitly:

  cmb --module Foo::Bar 
      --import lib 
      --import bin 
      --installdir /tmp/Foo-Bar

For projects that require explicit control over which files are
imported and their destinations, use an import manifest:

  cmb import import.yml

The manifest defines the source directory, primary module, and
file-selection rules. Use C<--dry-run> to preview the import plan
before creating the project:

  cmb --dry-run import import.yml

See L</IMPORTING FILES> for automatic discovery and manifest-driven
imports.

=head1 NEXT STEPS

=over 4

=item Review the project source

For a newly scaffolded project, edit the generated source file:

  lib/My/Module.pm.in

For an imported project, review the C<.pm.in> and C<.pl.in> files
created from the imported modules and scripts.

Files ending in C<.in> are the editable project sources. The generated
C<.pm> and C<.pl> files are build artifacts and will be overwritten by
subsequent C<make> invocations.

=item Review the framework's populated artifacts

=over 8

=item F<buildspec.yml> - controls how the distribution is built

See L<CPAN::Maker> for details regarding F<buildspec.yml>.

=item F<requires> - found dependencies

=item F<test-requires> - test dependencies

=item F<recommends> - recommended dependencies

=item F<suggests> - optional dependencies

=back

=item Manage the project version

The bootstrapper creates a F<VERSION> file containing the semantic
version number for the project. New projects begin at C<1.0.0>.

Use the version targets to increment it:

  make release    # 1.0.0 -> 1.0.1
  make minor      # 1.0.1 -> 1.1.0
  make major      # 1.1.0 -> 2.0.0

If you imported the primary module rather than generating it from a
stub, make sure its version declaration uses the project version token:

C<our $VERSION = E<64>PACKAGE_VERSIONE<64>;>

When C<make> generates the F<.pm> file from its F<.pm.in> source,
C<E<64>PACKAGE_VERSIONE<64>> is replaced with the value from
F<VERSION>.

=item Add More Modules, Scripts, and Tests

As your project grows, add new modules beneath F<lib/> as F<.pm.in>
files and scripts beneath F<bin/> as F<.pl.in> files. The build system
discovers them automatically - no Makefile changes are required.

Distribution tests belong beneath F<t/> and are executed during
normal distribution construction. To execute them directly from the
development tree, use:

  make test

Author tests conventionally reside beneath F<xt/author/>. To install
the dependencies required by the selected author tests and then
execute those tests, use:

  make author-local
  make test-author

By default, only test files directly beneath F<xt/author/> are
selected. Author testing is independent of the build process.

C<make test-smoke> executes an explicitly selected collection of tests,
while C<make test-release> provides an extension point for
project-specific release qualification.

=item Add additional files to the distribution

Edit F<buildspec.yml> to declare additional files that should be
included in the distribution.

Files may be added at the distribution root or installed beneath the
distribution's share directory.

For example:

  extra-files:
    - ChangeLog
    - share:
      - config/example.ini
      - defaults.json

Use root-level entries for files that should be packaged but not
installed into the share directory.

Use the C<share> section for files that should be installed as
distribution data.

See L</How do I include additional files in the distribution?> for
more details.

=item Rebuild Your Distribution

When you are ready to rebuild the project:

  make

The default build applies the project's dependency and quality gates,
regenerates derived source files and documentation as needed, and
produces the CPAN distribution tarball.

When dependency scanning is enabled, changed source files are scanned
and the dependency artifacts are updated only when their contents have
changed:

  requires
  test-requires
  recommends
  suggests

The build also regenerates F<README.md> when required and rebuilds only
those derived artifacts whose prerequisites have changed.

For a faster development build that skips dependency scanning and both
lint tools while retaining syntax checking, use:

  make quick

=item Verify the Distribution Installs Cleanly

After building the distribution, install the generated tarball with
C<cpanm> to verify that it can be consumed independently of the source
tree:

  cpanm --local-lib=$HOME My-Module-*.tar.gz

This exercises the packaged distribution and its declared
dependencies through the normal CPAN installation path rather than
through the project's development build environment.

=item Put Your Project Under Source Control

Initialize the repository and stage the project files recommended by
the build system:

  make git

By default, C<make git> creates the initial commit after staging the
managed build files, project configuration, editable source files, and
other tracked project artifacts.

If you want to initialize and stage the project without creating the
commit yet, use:

  make git NO_COMMIT=1

=item Learn More About C<CPAN::Maker::Bootstrapper>

See L</CUSTOM BUILD TARGETS> for adding project-specific build
logic and customizing the managed build framework.

See L</Dependencies Management> for details on dependency discovery,
classification, filtering, and generated dependency artifacts.

See L<README-TESTING.md|https://github.com/rlauer6/CPAN-Maker-Bootstrapper/blob/main/README-TESTING.md>
for a comprehensive guide to testing with the framework.

See L</FAQ> for common questions and practical recipes.

=back

=head1 WHY YOU SHOULD CONSIDER USING CPAN::Maker::Bootstrapper

Many build systems place the build procedure inside the CI platform:
workflow files describe the steps, the CI runner executes them, and a
separate local workflow is needed to reproduce the same build.

C<CPAN::Maker::Bootstrapper> takes the opposite approach.

The build belongs to the project.

The same dependency graph, quality gates, generated artifacts, tests,
and distribution rules run whether C<make> is invoked on your laptop,
on a remote host, inside C<make build-ci>, or from GitHub Actions.

CI is therefore a caller of the build system rather than the place
where the build system lives.

A fresh checkout remains directly buildable with:

  git clone <repository>
  cd <project>
  make

The CI layer can add isolation and automation, but it does not define a
second build procedure that must be kept synchronized with local
development.

=head2 The Stack

The build system is built on three tools with deliberately different
responsibilities:

=over 4

=item * B<GNU make> - models causality.

Targets, prerequisites, timestamps, pattern rules, and order-only
dependencies describe what must be rebuilt and why. Make decides what
work is necessary.

=item * B<bash> - performs process orchestration.

Shell recipes connect command-line tools, manage files and temporary
state, and express the small imperative steps needed to carry out a
build action.

=item * B<Perl> - handles transformations that deserve a real
programming language.

Dependency analysis, metadata generation, configuration processing,
distribution assembly, and other non-trivial transformations remain
readable and testable Perl rather than growing into increasingly
complex shell fragments.

=back

C<CPAN::Maker::Bootstrapper> provides the conventions that connect
those layers.

GNU make owns the dependency graph, bash performs the orchestration,
and Perl implements the complex transformations. The result is a
build system that remains visible and auditable: C<make -n> shows what
would run, C<bash -x> exposes shell execution, C<make help> documents
the available targets, and F<project.mk> provides an upgrade-safe place
for project-specific behavior.

=head2 Best Practices Out of the Box

The installed build system makes several professional development
practices part of the project structure without forcing them on the
developer on every build:

=over 4

=item * B<Editable source and generated artifacts are distinct> -
F<.pm.in> and F<.pl.in> files are the project sources; the corresponding
F<.pm> and F<.pl> files are generated artifacts. Changes belong in the
F<.in> files and are propagated by C<make>.

=item * B<Dependencies are derived from the source> -
C<scandeps-static.pl> maintains F<requires>, F<test-requires>,
F<recommends>, and F<suggests> as the source changes. Pinning, sticky
entries, and skip lists allow the generated dependency model to be
adjusted when necessary.

=item * B<Quality checks are part of the dependency graph> -
syntax checking, C<perltidy>, C<perlcritic>, and POD validation are
build gates rather than separate release-time procedures. The gates
remain independently controllable when a project needs different
development or runtime behavior.

=item * B<Managed build policy remains upgradeable> -
C<make update> refreshes the build framework installed beneath
F<.includes/>, while C<make upgrade> checks for and installs newer
versions of C<CPAN::Maker::Bootstrapper>.

=item * B<Project-specific behavior stays outside managed files> -
F<project.mk> is the upgrade-safe extension point for custom targets,
additional dependencies, lifecycle hooks, and project-specific
variables. Projects extend the framework without modifying the files
maintained by the bootstrapper.

=back

=head2 Perl Quality Tools

The build system supports syntax checking, perltidy, and perlcritic as
build-time quality gates.

=head3 Linting

Perltidy and perlcritic are controlled by C<LINT>, which acts as the
master switch for both tools:

  make LINT=OFF

The tools may also be disabled individually:

  make PERLTIDY=""
  make PERLCRITIC=""

This allows one linting tool to remain enabled while the other is
disabled.

C<PERLTIDYRC> and C<PERLCRITICRC> configure the corresponding tools;
they do not enable or disable them.

For example:

  make PERLTIDYRC=.perltidyrc
  make PERLCRITICRC=.perlcriticrc

C<PERLTIDYRC> and C<PERLCRITICRC> are initialized in the
autogenerated F<build-config.mk> file. During generation,
Bootstrapper searches for the corresponding configuration
files in the following order:

=over 4

=item 1. environment (C<PERLTIDYRC>, C<PERLCRITICRC>)

=item 2. F<.perltidyrc>, F<.perlcriticrc> in the project root

=item 3. F<perltidyrc>, F<perlcriticrc> in the project root

=item 4. F<$HOME/.perltidyrc>, F<$HOME/.perlcriticrc>

=back

If no profile is specified, the corresponding tool uses its default
configuration.

If a profile variable names a file that does not exist, the operation
fails.

I<NOTE: For reproducible builds, keep your lint configuration
files in the project. Relying on configuration files in individual
developers' home directories may produce inconsistent results
across development environments and CI.>

=head3 Syntax Checking

Syntax checking is controlled independently with C<SYNTAX_CHECKING>:

  make SYNTAX_CHECKING=OFF

Modules or scripts that cannot be syntax-checked outside their runtime
environment may be added to C<PERLWC_SKIP> in F<project.mk>:

  PERLWC_SKIP = bin/startup.pl

Inter-module build dependencies may also be declared explicitly in
F<project.mk> when they cannot be inferred automatically:

  lib/Foo/Bar.pm: lib/Foo.pm

=head3 Skipping Quality Gates

C<make quick> provides a fast development build that disables
distribution dependency scanning and both lint tools while leaving
syntax checking enabled:

  make quick

This is equivalent to:

  make SCAN=OFF LINT=OFF

To establish consistent quality gate settings across development
environments and CI, define them in F<config.mk> and commit that
file to source control. See L</THE PROJECT MAKEFILE>.

=head2 A GNU Make Tutorial in Disguise

Because the build system is implemented with ordinary GNU make, the
managed files beneath F<.includes/> are also working examples of the
techniques used to model a non-trivial build.

They include:

=over 4

=item * Pattern rules and sentinel files for incremental quality gates

=item * C<define>/C<endef> blocks for reusable shell and Perl fragments

=item * C<$(shell ...)>, C<$(eval ...)>, C<$(call ...)>,
C<$(filter-out ...)>, C<$(addprefix ...)>, and C<$(patsubst ...)> for
deriving and transforming build state

=item * C<?=>, C<:=>, C<+=>, and C<=> with their distinct evaluation
semantics

=item * Order-only prerequisites, C<.DEFAULT_GOAL>, C<-include>, and
C<.SHELLFLAGS := -ec>

=item * C<mktemp>, shell traps, and bash conditionals inside recipes

=item * Perl programs embedded in make variables when a transformation
is better expressed in Perl than in shell

=back

The build system is deliberately transparent to not only reveal I<how
the sausage is made> but to expose these techniques to the developer
so you can incorporate them in your recipes. However, the build system
framework itself is read-only to discourage you from tampering with a
complex set of recipes that have been carefully crafted and can easily
be broken. Your extension point remains the F<project.mk> file and the
double-colon targets.

=head1 IMPORTING FILES

The C<--import|-I> option allows you to bring existing Perl source
files into a new Bootstrapper project. This is the primary mechanism
for migrating an existing project or consuming a scaffold tarball
generated by C<cli-simple -scaffold>.

The C<--import> option may be specified multiple times to import from
several directories in a single operation:

  cmb --module My::Script \
    --import /path/to/roles \
    --import /path/to/bin \
    --installdir .

=head2 Determining the Primary Module

The bootstrapper determines the primary module name in the following
order:

=over 4

=item 1. C<--module>

If C<--module> is supplied, that value is used.

=item 2. Custom stub

If no module name was supplied and C<--stub> names a file, the first
package found in that file is used.

=item 3. Installation directory

If the module name is still unknown and C<--installdir> was supplied,
the bootstrapper derives the module name from the installation directory
name.

=item 4. Single import directory

If the module name is still unknown and exactly one C<--import> path was
supplied, the bootstrapper derives the module name from the basename of
that directory.

For example:

  cd Foo-Bar
  cmb --import .

infers C<Foo::Bar>.

=back

When deriving a module name from a directory name, hyphens are converted
to C<::>, so F<Foo-Bar> implies C<Foo::Bar>.

The resulting name must be a valid Perl module name.

When importing an existing project, the corresponding module file must
also exist beneath one of the import paths. For example, C<Foo::Bar>
must be found as F<Foo/Bar.pm> somewhere beneath one of the directories
supplied with C<--import>.

=head2 Manifest-Driven Imports

The C<import> command provides an alternative to automatic file
discovery when importing an existing Perl project.

  cmb import import.yml

An import manifest explicitly identifies the source directory,
primary module, and files to import. It also allows source files
to be mapped to specific destinations in the generated project.

For example:

  base-dir: /path/to/existing/project
  module: Foo::Bar

  import:
    - lib:
        path: lib
        recurse: true
        ext: pm
    - bin:
        path: bin
        recurse: true
    - t:
        path: t
        recurse: true

The following top-level keys are required:

=over 4

=item C<base-dir>

The root directory containing the files to import. Relative source
paths in the manifest are resolved against this directory.

=item C<module>

The primary Perl module for the generated project.

=item C<import>

A list of import specifications. Each entry identifies a destination
directory and the source files or directories to import.

=back

Each import specification supports the following keys:

=over 4

=item C<path>

A source file, directory, or list of paths relative to C<base-dir>.
Absolute paths are also accepted, provided they remain within
C<base-dir>.

=item C<recurse>

When true, recursively searches the specified source directories.
The default is false.

=item C<ext>

Restricts imported files to matching filename extensions. Accepts
a single extension or a list of extensions. When omitted, all
extensions are eligible.

=item C<exclude>

Excludes matching files or directories from the import. Exclusions
may also be specified at the top level of the manifest.

=item C<dest>

An optional subdirectory appended to the import destination.

=back

Each entry in C<import> must specify exactly one destination.

Use C<--dry-run> to preview the file mappings before generating
the project:

  cmb --dry-run import import.yml

The import command uses the same underlying project construction
mechanism as C<install>, but obtains its file-selection plan from
the manifest rather than automatic discovery.

Syntax checking is disabled during the initial import build.
This allows projects with dependencies or runtime environments
that have not yet been configured to be imported before addressing
those requirements.

The C<--import> option remains available for automatic discovery
without a manifest.

=head2 What Gets Imported

When importing an existing project, the bootstrapper scans each
C<--import> directory and builds an explicit import plan.

The following files are recognized:

=over 4

=item * Perl modules

Files ending in F<.pm> are imported as distribution modules and placed
beneath F<lib/>.

For example:

  lib/Foo/Bar.pm

becomes:

  lib/Foo/Bar.pm.in

The package declared by the module determines its destination beneath
F<lib/>.

=item * Perl scripts

Files ending in F<.pl> are imported beneath F<bin/> and converted to
generated source files ending in F<.in>.

=item * Executable files

Executable files not otherwise classified are imported beneath F<bin/>
and converted to generated source files ending in F<.in>.

=item * Test files and test helpers

Files beneath the following recognized test directories are preserved in
place:

  t/
  xt/author/
  xt/release/
  xt/smoke/

The importer preserves these directory conventions independently of
the testing targets. Imported release and smoke tests are not
automatically selected for execution; the project defines its release
qualification procedure and smoke test selection in F<project.mk>.

Within those directories, files with the following extensions are
treated as test material:

  .pm
  .pl
  .t
  .sh
  .dat

The directory takes precedence over the file extension. For example:

  t/lib/TestHelper.pm

remains:

  t/lib/TestHelper.pm

and is not imported as:

  lib/TestHelper.pm.in

Likewise:

  xt/author/check.pl

remains beneath F<xt/author/>.

=item * Change logs

The following root-level change log files are preserved when present:

  ChangeLog
  CHANGELOG
  Changes
  CHANGES

Their original names are retained.

=back

Files not matching one of the recognized categories are not imported.

=head2 Excluding Import Paths

Use C<--exclude> to omit directories beneath an import root. F<local/> and
F<blib/> are always excluded, because they have files that were installed or
built.

The option may be supplied more than once:

  cmb --import . 
      --exclude examples
      --exclude Foo-Bar-1.2.3

Each exclusion is interpreted relative to the import root and excludes
that directory and everything beneath it.

For example:

  --exclude examples

excludes:

  examples/
  examples/lib/
  examples/bin/

but does not exclude an unrelated directory with the same name outside
the import root.

The following source-control directories are always excluded and do not
need to be specified explicitly:

  .git
  .hg
  .svn

These directories are pruned wherever they occur beneath an import
root.

=head2 Previewing an Import

Use C<--dry-run> to inspect the import plan without modifying the
filesystem or running the generated build.

For example:

  cmb --import . 
      --exclude local 
      --dry-run

The bootstrapper scans the import directories, applies exclusions,
classifies the recognized files, determines their destinations, and
prints the resulting import plan.

No installation directory is created, no files are copied, and C<make>
is not run.

This is useful when importing an existing project because it allows the
proposed mapping to be reviewed before any project files are generated.

=head2 Creating a Project Tarball

Use C<--project-tarball> to create an archive containing the complete
generated CPAN::Maker::Bootstrapper project instead of installing that
project into a directory.

For example:

  cmb --import . 
      --exclude local 
      --project-tarball

The bootstrapper performs the normal import and build process in a
temporary working directory and then writes a project archive to the
directory from which C<cmb> was invoked.

For a module named C<Foo::Bar>, the resulting archive is named:

  Foo-Bar-cmb.tar.gz

The archive contains a top-level project directory:

  Foo-Bar/

and includes the generated CPAN::Maker::Bootstrapper project, including
the Makefile, build configuration, imported source files, test files,
build support files, logs, and the generated CPAN distribution tarball.

This is different from the CPAN distribution tarball produced by the
build. The CPAN distribution contains the files intended for release to
CPAN; the project tarball contains the complete CPAN::Maker::Bootstrapper
development project used to build that distribution.

The temporary dependency installation directory used during the import
build is not included in the project archive.

=head2 Import Destination Safety

When importing an existing project into a directory, the bootstrapper
refuses to create the generated project inside one of the directories
being imported.

For example, this is not allowed:

  cmb --import . --installdir ./converted

when F<converted/> would be created beneath the import root.

This check prevents the generated project from becoming part of the
source tree while that source tree is being scanned and imported.

C<--force> does not override this safety check.

You can use the import root itself as the installation directory. See
L</Converting a Directory>.

The check applies only when installing the generated project into a
directory. C<--project-tarball> does not create an installation
directory and therefore does not require this restriction.

=head2 Converting a Directory

To turn a directory that has your modules into a project, import it into
itself:

  cd My-App
  cmb --import . --installdir .

Use C<--dry-run> first to see what would happen to each file.

Once the new project has been built, each module and Perl script that was
imported is replaced by its F<.in> file:

  lib/My/App.pm is now lib/My/App.pm.in

Edit the F<.in> files from then on. C<make> creates the others from them.
Modules that were not in F<lib/>, and Perl scripts that were not in F<bin/>,
are moved there. Use C<--exclude> for directories where they should stay,
such as F<examples/>.

All other files stay where they are. If the build fails, nothing is changed.
As always, a file that is already there is not replaced unless you use
C<--force>.

=head2 Import Build Policy

After constructing the imported project, the bootstrapper runs the
generated build to verify that the project can be built successfully.

The initial import build enforces the following settings:

  SCAN=on
  SYNTAX_CHECKING=off
  LINT=off
  SKIP_TESTS=1

Use C<--syntax> to check the syntax of the files.

Dependency scanning remains enabled during the initial import build.

=head2 First Task After a Successful Import

After a successful import you either have a project tree built for you
or a tarball if you used the C<--project-tarball> option.

The project is now capable of producing a CPAN distribution with the
following caveats:

=over 4

=item * a local-lib environment has not yet been provisioned

The first time you run make with C<SYNTAX_CHECKING=on> (the default)
Bootstrapper will install all of the dependencies it detected in
F<local/lib/perl5>.

=item * Tests were not run

Tests are disabled during import since dependencies have not yet been
installed. Running C<make> the first time will install dependencies
and attempt to run your tests.

=item * syntax checking was not done

Running C<make> the first time will syntax check all of your files
after installing dependencies. C<.pm> files are created and syntax
checked in an order that respects the intra-project module
dependencies.

=item * linting was not performed

Your files may not conform to C<perltidy> and they may not pass
C<perlcritic>'s critique.

=item * running C<make> the first time will perform the following actions:

=over 8

=item - install Perl module dependencies

=item - syntax check your files

=item - run C<perltidy> if installed

=item - run C<perlcritic> if installed (severity level 5)

=item - create a distribution with testing enabled

=back

=back

So, your first task is to make sure the dependencies are installed
properly and the distribution builds. That means fixing tests as
necessary, specifying dependencies missed by the scanner, tidying
files or resolving C<perlcritic> findings. If you are not interested
in linting yet, turn that off on your first make (C<make
LINT=off>). To turn linting off permanently add C<LINT=off> to your
F<config.mk> file.

See L</FAQ> for more troubleshooting information for broken
builds. 

=head2 Next Steps

Once your project produces a CPAN distribution and passes your tests
there are some other actions you should consider.

=over 4

=item 1. Review and edit the generated F<buildspec.yml> - verify the
module name, author, and resource links are correct

=item 2. Manually import files missed by the importer

Your project may want to package additional files that are installed
into the distribution's share directory. Move them into an appropriate
directory or the root of the project and add them to the
F<buildspec.yml> file.

 extra-files:
   - ChangeLog
   - share:
     - config/some-file.ini
     - my-app.json

=item 3. Initialize a git repository with C<make git>

=item 4. Run C<make tidy> if you wish to format the imported source

  make tidy

Perltidy uses the C<perltidy> configuration file pointed to by C<PERLTIDYRC>.

=item 5. Control how you build

Dependency scanning may be disabled with:

  make SCAN=OFF

Perltidy may be disabled independently with:

  make PERLTIDY=""

Perlcritic may be disabled independently with:

  make PERLCRITIC=""

Both lint tools may be disabled together with:

  make LINT=OFF

To disable dependency scanning and both lint tools while retaining
syntax checking, use:

  make quick

=item 6. Test installation

  cpanm -n -v ./My-Script-1.0.0.tar.gz

=back

=head2 Limitations

=over 4

=item * C<--import> cannot be used with C<--stub> - they are mutually
exclusive ways to create the initial source

=item * The importer uses the package declarations inside C<.pm> files
to determine where to place them under F<lib/>. If the importer cannot
match the filename with a package declaration inside the file, it will
warn and skip that file

=item * Imported files are not tidied automatically.

Run C<make tidy> after import if you want to format the imported source.

If C<PERLTIDYRC> is configured, that profile is used. Otherwise
perltidy runs with its default configuration.

=item * Inter-module dependencies are normally detected automatically.
The build generates F<deps.mk> from dependencies between modules in the
distribution so prerequisite modules are built before syntax checking
modules that depend on them.

If a dependency cannot be inferred automatically, declare it explicitly
in F<project.mk>:

  lib/My/Script.pm: \
    lib/My/Script/Role/Frobnicate.pm \
    lib/My/Script/Role/List.pm

See the inter-module dependencies entry under L</CUSTOM BUILD TARGETS>
for details.

=back

=head2 Importing a CLI::Simple Scaffold Tarball

Suppose you have a project that used C<CLI::Simple> as base class and
now want to use the C<CPAN::Maker::Bootstrapper> framework.

The C<import-scaffold> command is a convenience wrapper around
C<--import> specifically designed to consume tarballs generated by
C<cli-simple -scaffold>:

  cmb import-scaffold my-script-roles.tar.gz --module My::Script --installdir .

The tarball is extracted to a temporary directory and fed to the
importer automatically. See L<CLI::Simple> for details on generating
scaffold tarballs.

=head1 CONFIGURATION

C<cmb> reads configuration from an INI-format file. The configuration
file may be selected explicitly with C<--config>, specified through
the C<CPAN_MAKER_CONFIG> environment variable, or discovered
automatically.

Configuration values can be used to set defaults when scaffolding
distributions and to configure installed extensions.

See L<CPAN::Maker::Bootstrapper::ConfigReader/new> for the
configuration file discovery order.

When C<--installdir> is not supplied when you bootstrap a project, the
bootstrapper uses C<basedir> from the configuration when one is
defined. Otherwise, it uses the current working directory as the base
directory for the new project.

An explicit C<--installdir> always takes precedence.

If C<name> or C<email> is missing from the C<[user]> section,
Bootstrapper attempts to obtain the missing values from
F<~/.gitconfig>.

You can configure your name, email address, and GitHub identity with:

  git config --global user.name <your-full-name>
  git config --global user.email <your-email>
  git config --global user.github <your-github-identity>

If you typically create projects in one directory, add the C<basedir>
option:

 git config --global cpan-maker.basedir $HOME/git

A Bootstrapper configuration file may contain entries such as:

  [user]
 	email = your-email@somedomain
 	name = First Last
        # use to construct GitHub resource URLs
 	github = github-user

  [cpan-maker]
 	basedir   = /home/myhome/git
        # indicates the resources section of Makefile.PL should contain github references
        resources = github

See L<CPAN::Maker::Bootstrapper::ConfigReader> for a complete description of the
configuration file.

Use the C<--config> option to use your custom config.

You can generate a starter configuration with:

 cmb create-config > ~/.cpan-makerrc

Then point C<cmb> at it by setting the
C<CPAN_MAKER_CONFIG> environment variable in your shell profile:

 export CPAN_MAKER_CONFIG=$HOME/.cpan-makerrc

=head2 Environment

=over 4

=item C<CPAN_MAKER_CONFIG>

Path to an INI-format configuration file. Takes precedence over
automatically discovered configuration files but is overridden by
C<--config>.

See L<CPAN::Maker::Bootstrapper::ConfigReader/new>.

=item SCAN

Controls dependency scanning during C<make>. Set to C<OFF> to disable
distribution dependency scanning. The default is C<ON>.

=back

=head1 INSTALLED PROJECT FILES

The following files are installed into the project directory:

=over 4

=item * C<Makefile> - the complete build system. Derives project paths
and names from C<MODULE_NAME>, the package name in a custom stub, or
the project directory name. See L</THE PROJECT MAKEFILE>.

=item * C<buildspec.yml> - generated from the template, pre-populated
with your module name, git identity, GitHub username, and project URLs.

=item * C<lib/E<lt>Module/PathE<gt>.pm.in> - stub module, populated from
either C<class-module.pm.tmpl> or C<cli-module.pm.tmpl> when
C<--stub cli> is used.

I<Note: Files under F<lib/> and F<bin/> use C<.pm.in> and C<.pl.in>
as editable sources. The generated C<.pm> and C<.pl> files are derived
from them by the Makefile and will be overwritten by subsequent
builds.>

=item * C<t/00-E<lt>project-nameE<gt>.t> - generated bootstrap test that calls
C<use_ok> on your module.

=item * F<.includes/> - the managed build system directory. Contains
all C<.mk> files installed and maintained by the bootstrapper. These
files are write-protected and should never be edited directly. Updated
with C<make update>.

  .includes/bootstrap.mk       - used internally by the bootstrapper
  .includes/bash-completion.mk - make bash-completion target
  .includes/build-init.mk      - used to initialize build-time variables
  .includes/modulino.mk        - make modulino target
  .includes/git.mk             - make git target
  .includes/help.mk            - make help target
  .includes/local.mk           - vendors dependencies for syntax checking
  .includes/perl.mk            - pattern rules, syntax checking, tidy, critic
  .includes/test.mk            - recipes for distribution, author, and smoke testing
  .includes/update.mk          - make update target
  .includes/upgrade.mk         - make upgrade/check-upgrade targets
  .includes/version.mk         - make release/minor/major targets

=item * F<project.mk> - your extension point for custom make rules,
inter-module dependencies, and project-specific variables. Never
touched by C<make update>. See L</CUSTOM BUILD TARGETS>.

=item * F<modulino.tmpl> - template used by C<make modulino> to
generate bash wrapper scripts for modulino-style modules.

=item * F<VERSION> - contains the current version string in
C<major.minor.patch> format. Managed by C<make release>, C<make minor>,
and C<make major>.

=item * F<ChangeLog> - empty placeholder, required by the distribution.

=item * F<config.mk> - developer-maintained Make configuration for
persistent project build settings. This file is not managed by
C<make update>.

=item * F<build-config.mk> - generated Make configuration containing
resolved project values and discovered build helper commands. It is
created automatically as needed and should not be edited or committed.

=back

=head1 THE PROJECT MAKEFILE

The F<Makefile> serves as the orchestration layer for building and
maintaining a bootstrapped Perl project. It coordinates the recipes
required to generate source files, resolve dependencies, run tests,
build distributions, and perform other development and release
operations. The individual recipes are organized into Makefile
fragments under F<.includes/>, which are included by the main
F<Makefile>.

Before these recipes can run, Make needs to establish the project's
configuration. On the initial invocation, Make creates F<config.mk> if
it does not exist, then invokes C<cmb create-build-config> to generate
F<build-config.mk>. The generated file contains the resolved project
settings and paths to the tools used by the build.

C<cmb create-build-config> determines the primary module name from
C<MODULE_NAME>, if supplied, or derives it from the project directory
name. It uses that name to construct values such as C<MODULE_PATH>,
C<PROJECT_NAME>, and C<UNIT_TEST_NAME>. It also resolves configured
defaults and locates development tools such as Perl, Git, and the
dependency installers.

For example, a project with C<MODULE_NAME=My::New::Module> produces:

  MODULE_NAME    := My::New::Module
  MODULE_PATH    := lib/My/New/Module.pm
  PROJECT_NAME   := My-New-Module
  UNIT_TEST_NAME := t/00-my-new-module.t

F<build-config.mk> is generated configuration derived from the
current build environment. It provides reasonable defaults by
discovering available tools, configuration files, and other
settings needed by the build. It is regenerated when a fresh
build environment is established and should not be edited or
committed.

F<config.mk> provides persistent, project-specific overrides
for these discovered settings. Values defined in F<config.mk>
take precedence over the corresponding defaults in
F<build-config.mk>.

Because discovered settings may differ between development
machines and CI environments, projects should record their
intended build policy in F<config.mk> and commit that file to
source control.

Changes to F<config.mk> cause F<build-config.mk> to be
regenerated so the build incorporates the updated settings.

=head2 Makefile Targets

=over 4

=item C<make> / C<make all>

Builds the distribution tarball. When dependency scanning is enabled,
updates F<requires>, F<test-requires>, F<recommends>, and F<suggests>,
and generates F<README.md> as prerequisites.

=item C<make bash-completion>

Generates and installs a bash completion function for your project's
modulino, then prints the C<source> line to enable it. The function is
produced by C<< <modulino> -generate-completion >> (available to any
C<CLI::Simple>-based modulino) and written to
F<~/.local/share/bash-completion/completions/E<lt>aliasE<gt>>.

 make bash-completion
 # then, as it instructs:
 source ~/.local/share/bash-completion/completions/<alias>

The target depends on the modulino, the project's primary YAML manifest
(if present), and registered F<.roles/*/role.yml> manifests. Changes to
these files or plugin registrations cause completion to be regenerated.
Install changes to the primary manifest before generating completion if
your application loads it from its installed share directory.

Completion is only available for modulinos that subclass C<CLI::Simple>.

=item C<make help>

Lists the available build targets and commonly used build variables.
Project-specific targets in F<project.mk> are included when their
target definition contains a C<##> description.

=item C<make requires> / C<make test-requires>

Scans source files with C<scandeps-static.pl> and writes the dependency
files specified in the C<buildspec.yml> file used by C<make-cpan-dist.pl>.

Any change to your C<.pm.in> files will trigger a rescan of your
modules for new dependencies. This can add a significant delay when
you have many modules and a large number of dependencies. You can
avoid the scan if you know that no new dependencies have been added by
setting the environment variable C<SCAN> to C<OFF> (case insensitive).

 make SCAN=OFF

You can make scanning deliberate by adding C<SCAN=OFF> to your
F<config.mk> file. Then, to rescan:

 make SCAN=ON

=item C<make recommends> / C<make suggests>

Companion targets to C<make requires>. The dependency scanner classifies
each discovered module into one of three tiers: hard C<requires>,
C<recommends> (soft, non-eval conditional dependencies), and C<suggests>
(eval-wrapped, optional dependencies).

These files are consumed by L<CPAN::Maker> when it generates the
distribution metadata, including the corresponding dependency sections
in F<Makefile.PL>. See L</Dependencies Management>.

=item C<DARKPAN_REQUIRES>

Set C<DARKPAN_REQUIRES> to a true value (C<1>, C<yes>, C<on>, or
C<si>) to generate dependency manifests for modules available from a
configured DarkPAN.

This is useful when a distribution published to CPAN has one or more runtime
dependencies that are intentionally hosted on a separate CPAN-compatible
repository. CPAN metadata can still declare those dependencies normally, but
standard installers need additional information to locate distributions that
should be obtained from the DarkPAN.

The generated DarkPAN manifests provide that information without duplicating
the dependency declarations maintained in F<requires>. They are included in
the distribution as installation aids for the person or process installing
the module. They are not automatically consulted by Perl installers during a
normal installation; the installer must explicitly use the appropriate
manifest or configure the DarkPAN repository.

When enabled, C<DARKPAN_URL> must specify the base URL of the
CPAN-compatible repository:

  DARKPAN_REQUIRES = yes
  DARKPAN_URL = https://cpan.example.com/repository

C<make> examines F<requires> and generates:

  cpanfile.darkpan
  cpanm.darkpan

When C<DARKPAN_REQUIRES> is enabled, F<cpanfile.darkpan> and F<cpanm.darkpan>
are added to F<buildspec.yml> as extra files and are therefore included
in the distribution. They are expected to be tracked by git unless the
developer explicitly adds them to F<extra-files.skip>.

For each module listed in F<requires>, the build checks whether the module
is available from the configured DarkPAN. Modules found there are added to
the generated DarkPAN manifests.

For modules available from the DarkPAN, the build also checks MetaCPAN. If
a module is available from both CPAN and the DarkPAN, the DarkPAN version is
preferred and the module remains in the generated manifests. This allows the
DarkPAN to provide a version of a module that is also published on CPAN.

Modules that should not be obtained from the DarkPAN may be listed in
F<darkpan.skip>, one module name per line. Those modules are omitted from
both generated DarkPAN manifests.

F<cpanfile.darkpan> contains dependencies selected for resolution from
the DarkPAN in cpanfile syntax. F<cpanm.darkpan> contains the same
dependencies in a form suitable for passing to
L<cpanm|App::cpanminus>.

The configured DarkPAN must publish:

  modules/02packages.details.txt.gz

under C<DARKPAN_URL>.

=item C<make package>

Runs the quality and dependency gates together (C<lint> plus a
dependency scan) - a convenience for pre-release verification.

=item C<TARBALL_ORDER_ONLY_PREREQS>

Additional order-only prerequisites for the distribution tarball.

Set this in F<project.mk> when project-specific generated artifacts or
other preparation steps must complete before the tarball is built but
should not themselves determine whether the tarball is out of date.

 TARBALL_ORDER_ONLY_PREREQS += prepare-assets

=item C<make release> / C<make minor> / C<make major>

Bumps the patch, minor, or major version number in C<VERSION>.

=item C<make clean>

Removes build artifacts registered for cleaning. Does not affect
F<buildspec.yml>, F<VERSION>, or any C<*.in> source files. A writable
F<.pm> file that has no F<.pm.in> file is not removed, because it may be
yours.

If your project needs a project-specific clean recipe, use the
C<clean-local> target with a double-colon.

  clean-local::
         rm -rf workdir

=item C<make test>

Builds the source files as necessary, installs required distribution
dependencies, and executes the distribution tests beneath F<t/> in
the development tree. The target also invokes C<test-local>.

=item C<make test-local>

An extension point for project-specific development testing activities.
Projects may extend this target using a double-colon rule in
F<project.mk>. Distribution tests should not depend on preparation
performed by this target.

=item C<make author-local>

Discovers and installs Perl module dependencies required by the
selected author tests into F<local/>. These dependencies are managed
independently of the distribution dependencies.

=item C<make test-author>

Executes the tests selected by C<AUTHOR_TESTS>, which defaults to the
F<.t> files directly beneath F<xt/author/>. Subdirectories are not
searched by default. The same variable controls dependency discovery
by C<make author-local>.

  make author-local
  make test-author

Both targets perform no default operation when C<AUTHOR_TESTS> is empty.
C<make test-author> does not build source files or install dependencies.

=item C<make test-release>

An extension point for project-specific release qualification. Define
the desired procedure using C<test-release::> in F<project.mk>. CMB does
not provide a default release testing procedure.

=item C<make test-smoke>

Executes the tests explicitly selected by C<SMOKE_TESTS> without
building source files or installing dependencies. For example:

  make test-smoke SMOKE_TESTS=t/01-basic.t

If C<SMOKE_TESTS> is empty, no tests are executed by the default recipe.
The target may be extended using C<test-smoke::> in F<project.mk>.

See L<README-TESTING.md|https://github.com/rlauer6/CPAN-Maker-Bootstrapper/blob/main/README-TESTING.md>
for details on test selection, dependency management, and specialized
testing workflows.

=item C<make tidy>

Runs C<perltidy> on all C<.pm.in> and C<.pl.in> source files.

If C<PERLTIDYRC> is set, the named profile is used:

  make tidy PERLTIDYRC=.perltidyrc

If C<PERLTIDYRC> is not set, perltidy runs using its default
configuration.

If C<PERLTIDYRC> names a file that does not exist, the target fails.

The target also performs syntax checking before modifying the source
files.

=item C<make critic>

Runs C<perlcritic> on the project's Perl source files.

If C<PERLCRITICRC> is set, the named profile is used:

  make critic PERLCRITICRC=.perlcriticrc

If C<PERLCRITICRC> is not set, perlcritic runs using its default
configuration.

If C<PERLCRITICRC> names a file that does not exist, the target fails.

The target also honors:

  PERLCRITIC_THEME
  PERLCRITIC_SEVERITY

and performs syntax checking before running perlcritic.

=item C<make lint>

Runs both linting targets:

  make tidy
  make critic

The perltidy and perlcritic configuration variables described above
apply to their respective targets.

=item C<make git>

Initializes a git repository, stages all recommended project files
including F<.includes/*>, and makes an initial C<BigBang> commit.

=item C<make quick>

Builds the distribution tarball with distribution dependency scanning
and perltidy/perlcritic disabled. Syntax checking remains enabled.

Useful during active development when you want fast iterative builds
without updating F<requires>, F<test-requires>, F<recommends>, or
F<suggests>.

 make quick

Equivalent to:

 make SCAN=OFF LINT=OFF

=item C<make workflow>

Installs a CI build script (F<builder>), its default environment file
(F<builder.env>), and a GitHub Actions workflow
(F<.github/workflows/build.yml>) into your project, templated with your
module and project name. Also merges any build-only dependencies
C<builder> needs into F<build-requires>.

  make workflow
  git add build-requires builder builder.env .github/workflows/build.yml

Commit these files - GitHub Actions will then run C<./builder> on
every push to C<main> or C<dev>. See L</Continuous Integration> for
what C<builder> does, how to customize its environment and build
lifecycle, and how to run it outside of GitHub Actions.

=item C<make build-ci>

Runs F<builder> locally inside Docker, against your current working tree,
to reproduce a CI build without pushing. Requires C<docker> and a
F<builder> script (run C<make workflow> first if you don't have one).

 make build-ci

See L</Continuous Integration> for the variables that control this
target.

=back

=head2 README.md

The F<Makefile> will automatically create a F<README.md> from your
Perl module's pod. The stock F<buildspec.yml> will include that
F<README.md> in the distribution's share directory. If you want the
F<README.md> to be included in the distribution but not installed,
edit the F<buildspec.yml> file.

B<Before>

  extra-files:
    - ChangeLog
    - share:
      - README.md

B<After>
  extra-files:
    - ChangeLog
    - README.md

If you want to generate F<README.md> from a custom source, create a
F<README.md.in> file. That file will be filtered through
F<markdown-render> (from L<Markdown::Render>) to produce a C<.md> file.

If you create a project in a directory that already has a F<README.md>, or
import a project that has one, it becomes F<README.md.in>. Edit that file
from then on, because F<README.md> is created from it.

=head1 COMMANDS

=over 4

=item install (default)

Scaffolds a new project. This is the default command, so:

 cmb -m My::Module

...is the same as:

 cmb -m My::Module install

=item create-config

Outputs a stub configuration file to STDOUT. Create and edit a new
config to customize the behavior of C<cmb>.

 cmb create-config > ~/.cpan-makerrc

Then set C<CPAN_MAKER_CONFIG> to point to it:

 export CPAN_MAKER_CONFIG=$HOME/.cpan-makerrc

=item deps-filter

 cmb deps-filter requires

Filters a dependency list so that modules already provided by another
listed distribution are removed.

The command consults the public CPAN package index and any repositories
listed in F<build-mirrors>. Repository indexes are cached under the
user's cache directory and conditionally refreshed on subsequent runs.

This command is normally invoked automatically by the generated
Makefile for C<requires>, C<recommends>, C<suggests>, and
C<test-requires>.

=item dist-file

 cmb dist-file distribution-name filename

Copies a distribution file to STDOUT. Searches the root and F<share/>
directories of the distribution for file. Throws an exception if
either the file is not found or the distribution is invalid.

Example:

 cmb dist-file CPAN-Maker-Bootstrapper builder.env

=item extra-files

 cmb extra-files path file1 file2 ...

Adds files to the distribution. Use C<.> for files that should appear
at the root of the distribution tarball but not be installed into the
share directory. Use C<share> for files that should be installed into
the distribution share directory.

I<NOTE: file should be the relative path within the project that points to the file.>

Example:

 cmb extra-files . README.md
 cmb extra-files share share/config.json 

Entries may be removed by editing F<buildspec.yml> directly, which is
usually the clearest approach.

The C<cmb extra-files> command also supports removing an entry by
prefixing the filename with C<->:

 cmb extra-files . -README.md

This is primarily useful from scripts or other automated workflows.

=item create-deps

 cmb create-deps [module.pm.in ...]

Emits GNU make dependency rules (to STDOUT) capturing the
B<inter-module> dependencies within your distribution -- i.e. which of
your own C<.pm> files C<use> which others. Uses
L<Module::ScanDeps::Static> to scan each source module, then prints
C<target: prerequisite> lines (in F<deps.mk> form) for the internal
packages only, so C<make> rebuilds a dependent module when a module it
depends on changes. With no arguments every project module is scanned;
name one or more modules to restrict the output.

=item create-darkpan-requires

  cmb create-darkpan-requires [--filter file] [requires-file]

Examines F<requires> (or C<requires-file>) and identifies dependencies
available from the configured DarkPAN. Each dependency is checked
against the DarkPAN F<02packages.details.txt.gz> index. Dependencies
found on the DarkPAN are included in the generated manifests.

For each dependency found on the DarkPAN, MetaCPAN is also checked. If the
module is available from both CPAN and the DarkPAN, a warning is emitted and
the DarkPAN is preferred.

The optional C<--filter> argument names a file containing module names to
exclude from the generated manifests, one module per line:

  cmb create-darkpan-requires --filter darkpan.skip requires

This is useful when a module is available from both CPAN and the DarkPAN but
the distribution author wants that dependency to be resolved from CPAN.

When invoked through the generated Makefile, F<darkpan.skip> is used
automatically when it exists.

The presence of F<darkpan.skip> affects only which dependencies are
written to the manifests; it does not change the distribution or
source-control treatment of the generated files.

The generated files are intended as installation aids and are included with
the distribution. They do not alter normal Perl dependency resolution by
themselves and are not automatically consulted during installation. Instead,
they are intended to be consumed explicitly by your installation tool, such
as C<cpm> or C<cpanm>.

For distributions that include these files, the C<cpan-distfile> utility
provided with L<DarkPAN::Resolver::SQLite> can be used to retrieve them
directly from a CPAN distribution without manually downloading and unpacking
the tarball.

  cpan-distfile Some::Module cpanm.darkpan > cpanm.darkpan

See L<DarkPAN::Resolver::SQLite> for examples of using these manifests with
C<cpm> and C<cpanm>.

The command generates two representations of those dependencies:

  cpanfile.darkpan
  cpanm.darkpan

F<cpanfile.darkpan> uses cpanfile syntax:

  requires 'Amazon::API::CloudWatchLogs', '1.43.90';

F<cpanm.darkpan> contains one cpanm module requirement per line:

  Amazon::API::CloudWatchLogs~1.43.90

The version constraints are taken from F<requires>; the DarkPAN index
is used only to determine whether a module is available from a DarkPAN
repository.

This command is normally invoked automatically by C<make> when
C<DARKPAN_REQUIRES> is enabled.

=item critique

 cmb critique file ...
 cmb critique --file-list manifest

Runs L<Perl::Critic> over the given files (or a newline-delimited
C<--file-list>). Defaults to the C<pbp> theme at severity 5; override
with the C<PERLCRITIC_THEME>, C<PERLCRITIC_SEVERITY>, and
C<PERLCRITICRC> environment variables. Requires L<Perl::Critic> to be
installed.

=item import

Imports an existing Perl project using a YAML manifest.

  cmb import import.yml

The manifest identifies the primary module, source directory,
and files to import into the generated project.

Unlike the C<--import> option, which discovers source files
automatically, the C<import> command uses explicit file-selection
and destination rules.

Use C<--dry-run> to preview the import plan:

  cmb --dry-run import import.yml

Syntax checking is disabled during the initial import build.
This allows projects with unresolved dependencies or specialized
runtime requirements to be imported before those requirements
are addressed.

See L</IMPORTING FILES> for the manifest format and available
file-selection options.

=item add-plugin

Registers an installed extension in the current project.

  cmb add-plugin Example

Normally this command is invoked through C<make add-plugin> so that
the managed build framework is also refreshed. See L</EXTENSIONS>.

=item resolve-vars

 cmb resolve-vars [--vars-file FILE] [--no-strict] source-file

Filters C<source-file> to STDOUT, substituting C<@TOKEN@> placeholders
with values drawn from the environment (or from a C<--vars-file>). This
is the mechanism the generated F<Makefile> uses to turn F<.pm.in> and
F<.pl.in> sources into their built C<.pm>/C<.pl> counterparts -- for
example filling C<2.6.8> from the F<VERSION> file or
C<@BUILD_DATE@> at build time.

A placeholder is required to have a value only when it appears in live
code. Placeholders that occur solely inside POD or C<#> comments are
treated as references, not substitutions: they never trigger a "no
value present" error and are left untouched when no value is
available. This lets you document a token in your POD (e.g. mention
C<@BUILD_DATE@> in a description) without breaking the build.

For placeholders that I<do> appear in code, behavior depends on
C<--strict> (the default):

=over 4

=item * B<strict> (default) - a placeholder in code with no value is a
fatal error; the build stops.

=item * B<--no-strict> - a placeholder in code with no value produces a
warning and is left in place literally (as C<@TOKEN@>) rather than being
substituted to an empty string.

=back

See C<--vars-file> and C<--strict, --no-strict> under L</OPTIONS>.

=back

=head1 OPTIONS

=over 4

=item C<--basedir|-b> DIR

Base directory in which to create the project. Defaults to the
current working directory when C<--installdir> and C<--basedir> are not
provided. The directory must exist or the script will throw an
exception.

I<Note: If C<--installdir> is provided it takes precedence and
C<--basedir> is ignored.>

default: pwd

=item C<--color|--no-color>

default: color

To turn color off use --no-color.

=item C<--dry-run|-D>

Previews an operation without completing it.

For C<import>, displays the planned file mappings without creating
the project.

=item C<--config|-c> configuration file

Explicitly selects an INI-format configuration file, overriding
C<CPAN_MAKER_CONFIG> and automatic configuration discovery.

See L<CPAN::Maker::Bootstrapper::ConfigReader/new> for the
configuration file discovery order.

=item C<--email|-e> EMAIL

Override the author email. Defaults to C<user.email> from the
configuration file, your local F<.git/config> or the global git
configuration.

=item C<--force|-f>

Replace files that are already in the installation directory.

Without this option, the bootstrapper never replaces a file that differs
from the one in the new project. It shows the files that it would replace,
including your modules, and stops without changing anything. A F<.pm> file
that has no F<.pm.in> file counts too, because C<make> would replace it.

With this option, it shows the files and replaces them once the new project
has been built. If the build fails, nothing is changed.

Lines are added to an existing F<.gitignore>, with or without this option.
Your F<README.md> is kept too. See L</README.md>.

To refresh the build system of a project, use C<make update> instead.

=item C<--github-user|-g> USER

Override the GitHub username used to construct repository URLs in
C<buildspec.yml>. Defaults to C<user.github> from your configuration
file, your local F<.git/config> or the global git configuration.

=item C<--import|-I> path

A path that contains C<.pm> or C<.pl> files for importing into the
project. You can specify multiple paths. You cannot use C<--stub> and
C<--import> together.

Example:

 cmb --module Foo::Bar -I ~/foo-bar/lib -I ~/foo-bar/bin

=over 8

=item * The primary module must be determinable from either directory
name or supplied using the C<--module> option. The corresponding
module file must exist beneath one of the import paths.  For example,
C<Foo::Bar> must be found as F<Foo/Bar.pm>.

=item * The F<Makefile> will automatically attempt to substitute the
token C<E<64>PACKAGE_VERSIONE<64>> inside your C<.pl.in> or C<.pm.in>
files with the current semantic version in the F<VERSION> file. If you
want to use that for versioning your scripts and modules add the token
as shown below:

 C<our $VERSION = 'E<64>PACKAGE_VERSIONE<64>';>

=back

=item C<--installdir|-i> DIR

Directory in which to create the project. When supplied, this overrides
the configured or command-line C<basedir>. The directory is created if
it does not exist.

Example:

  cmb --installdir ~/git/My-Module

The install directory should include the project name.

I<Note: C<--installdir> overrides C<--basedir>>.

=item C<--module|-m> MODULE

The Perl module name for the new project, e.g. C<My::New::Module>.
Used to derive the project directory name, source file path, and
tarball name.

You may omit this option when the module name can be determined from
a custom stub file or from the project directory name.

=item C<--resources|-r> github

Currently takes only a single value: 'github' that indicates that the
resources section of F<Makefile.PL> should be populated with GitHub
URL references. Future versions may support additional providers.

=item C<--strict>, C<--no-strict>

Controls how C<resolve-vars> treats an C<@TOKEN@> placeholder that
appears in code but has no value in the environment or C<--vars-file>.
C<--strict> (the default) makes this a fatal error. C<--no-strict>
downgrades it to a warning and leaves the placeholder literal in the
output.

This affects code placeholders only. Placeholders that appear solely in
POD or C<#> comments are always ignored by the missing-value check
regardless of this flag, so C<--no-strict> is not needed merely to
document a token.

=item C<--stub|-s> TYPE|PATH

Controls the module stub used to generate the initial C<.pm.in> source
file. Three forms are accepted:

=over 4

=item * Omitted - uses the default plain class stub (C<class-module.pm.tmpl>).

=item * C<cli> - uses the CLI stub (C<cli-module.pm.tmpl>), which
inherits from L<CLI::Simple> and includes a skeleton C<main>, C<init>,
and a placeholder command.

=item * A file path - uses the specified file as the stub. The file
must exist or the command will die with an error. This allows you to
supply your own template or bootstrap a project around a module you
have already started writing. You can omit the C<--module> option if
you supply your own stub file. See the explanation for the
C<--module> option for details.

=back

When specifying a stub you cannot use the C<--import> option.

=item C<--syntax>, C<--no-syntax>

Check the syntax of your modules and scripts during the first build of a new
project. This is off by default when you import files, because the modules
that they need may not be installed. After that, C<make> checks them unless
you use C<SYNTAX_CHECKING=off>.

=item C<--username|-u> NAME

Override the author name used in the module stub and C<buildspec.yml>.
Defaults to C<user.name>, your local F<.git/config> or the global git
configuration.

=item C<--vars-file>

The path to a file containing template variable values used by
C<resolve-vars>.

=back

=head1 EXTENSIONS

C<CPAN::Maker::Bootstrapper> supports optional extensions that introduce
new C<cmb> commands, command-line options, configuration settings, and
Makefile targets.

Extensions allow developers to add specialized workflows to their
projects while retaining the build and release infrastructure provided
by Bootstrapper. Each project can install and configure only the
capabilities it needs.

An extension is packaged as a Perl distribution named
C<CPAN::Maker::Bootstrapper::Role::ExtensionName>. It provides a
F<role.yml> manifest, one or more Perl roles, and optionally a
F<role.mk> file containing Makefile recipes.

Extensions must be installed before they can be added to a project.

Two extensions illustrate this approach:

=over 4

=item * C<CPAN::Maker::Bootstrapper::Role::LLM>

Integrates large language models into development workflows, providing
commands for tasks such as source code review and documentation analysis.

=item * C<CPAN::Maker::Bootstrapper::Role::PAUSE>

Integrates distribution uploads to PAUSE (the Perl Authors Upload Server)
into the project's release workflow.

=back

Both extensions are distributed independently of Bootstrapper and can
be installed and enabled on a per-project basis.

=head2 Installing an Extension

First, install the extension distribution using your preferred CPAN
client. For example:

  cpanm CPAN::Maker::Bootstrapper::Role::Example

Then, from the root of an existing Bootstrapper project, run:

  make add-plugin PLUGIN=Example

The C<add-plugin> target invokes C<cmb add-plugin>, installs the
extension's project files, and runs C<make update>.

The extension is registered beneath:

  .roles/CPAN-Maker-Bootstrapper-Role-Example/

The directory contains a copy of the extension's F<role.yml> manifest
and, when supplied, its F<role.mk> file.

The extension's Perl modules remain installed in the Perl environment;
they are not copied into the project.

If the extension is already registered, C<add-plugin> refuses to
overwrite it. To replace the project-local extension files, use:

  make add-plugin PLUGIN=Example FORCE=1

The existing files are backed up during installation and restored if
validation fails.

The project-local F<.roles/> directory should be committed to version
control so that other developers receive the same extension
registration when checking out the project.

Those developers must also install the corresponding Perl extension
distribution.

=head2 Publishing to CPAN

CPAN publishing is an optional extension rather than a requirement of
the Bootstrapper build framework.

Install and register the PAUSE plugin in your project:

  cpanm CPAN::Maker::Bootstrapper::Role::PAUSE
  make add-plugin PLUGIN=PAUSE

The plugin provides the C<make publish> target, which incorporates
distribution validation into the publishing process.

Refer to the PAUSE plugin documentation for its commands, credential
configuration, and publishing procedures.

=head2 Extension Components

An extension can provide two complementary forms of functionality:
commands executed by C<cmb> and Makefile targets executed by C<make>.

=head3 F<role.yml>

The F<role.yml> manifest is required. It declares the Perl roles and
commands supplied by the extension, along with any option specifications
and default option values.

The manifest is loaded by C<CLI::Simple>, which integrates the
extension's commands and options with those provided by
C<CPAN::Maker::Bootstrapper>.

When an extension is added to a project, C<add-plugin> verifies that
F<role.yml> exists, that the merged manifest is valid, and that the
roles contributed by the extension can be loaded.

=head3 Perl Roles

Extension functionality is implemented in Perl roles composed using
C<Role::Tiny>.

These roles are installed as part of the extension distribution.
C<CLI::Simple> composes the roles associated with the selected command,
rather than loading every extension role for every invocation.

This allows extensions to introduce dependencies that are needed only
when their commands are executed.

=head3 F<role.mk>

The optional F<role.mk> file supplies GNU Make recipes.

The generated project Makefile includes extension Makefiles using:

  -include $(wildcard .roles/*/role.mk)

Consequently, targets defined in an extension's F<role.mk> become
available to the project after the extension has been registered.

An extension that provides only C<cmb> commands does not need a
F<role.mk> file.

Run:

  make help

to discover documented Makefile targets, including those contributed
by extensions.

=head2 Participating in Project Updates

Extensions can participate in the project update lifecycle by adding
recipes to the C<pre-update> and C<post-update> targets.

The C<make update> operation executes these phases in order:

=over 4

=item 1. C<pre-update>

Runs extension or project recipes before Bootstrapper-managed files
are refreshed.

=item 2. Update managed files

Refreshes the project build infrastructure from the installed
C<CPAN::Maker::Bootstrapper> distribution.

=item 3. C<post-update>

Runs extension or project recipes after the managed files have been
updated.

=back

An extension may augment either hook using GNU Make double-colon
rules in its F<role.mk>:

  pre-update::
          @echo "Preparing extension update"

  post-update::
          @echo "Updating extension files"

Double-colon rules allow multiple extensions and the project itself
to contribute recipes to the same targets without replacing one
another's implementations.

Extensions are responsible for managing their own project files.
The presence of a F<role.mk> file does not automatically make those
files part of Bootstrapper's managed-file inventory.

An extension can use C<post-update> to install or refresh files
needed by its commands or Makefile targets.

=head2 Commands and Roles

Extension commands are registered through their F<role.yml>
manifests. When C<cmb> recognizes a command, C<CLI::Simple> composes
the roles associated with that command using C<Role::Tiny>.

Role declarations may use the original scalar class name or a mapping
containing a description and references to command-specific options.
For example:

  roles:
    example-list:
      role: CPAN::Maker::Bootstrapper::Role::Example
      description: List resources
    example-create:
      role: CPAN::Maker::Bootstrapper::Role::Example
      description: Create a resource
      options:
        - example-name
      required:
        - example-name
  options:
    - spec: example-name=s
      description: Resource name

C<cmb -h> lists the registered commands. C<cmb example-create -h>
(or C<cmb help example-create>) displays the command's description and
available options, including required options. Help does not execute
the command or load its role.

Option specifications are declared once at the top level of the
manifest. Options not referenced by a command's C<options> list remain
global. A command-specific list references canonical option names,
not Getopt specifications. Core Bootstrapper options must remain global
because the common initialization role depends on their accessors. Do
not list core options in a plugin's C<options> references; they are
already available to every command. They may be referenced by
C<required> when appropriate.

Extension authors should prefix option names with an identifier
associated with their extension to avoid collisions with core options
or options provided by other extensions, for example C<example-model>
or C<example-max-items>. Option names and aliases must be unique across
all registered manifests.

Extensions may also define command groups using nested C<commands>
mappings inside role declarations, with roles and options inherited
by descendants. See L<CLI::Simple> for the complete manifest format.

=head2 Extension Configuration

Extensions may define configuration settings in the Bootstrapper
configuration file. Each extension should use a separate INI
section corresponding to its option prefix.

For example:

  [example]
  model = standard
  max-items = 25
  identifier = "00123"
  enabled = true

Bootstrapper combines the section name and configuration key to
identify the corresponding option accessor, replacing hyphens with
underscores.

The settings above map to the following accessors:

  get_example_model()       set_example_model()
  get_example_max_items()   set_example_max_items()
  get_example_identifier()  set_example_identifier()
  get_example_enabled()     set_example_enabled()

Configuration values are applied only when the corresponding setter
exists and the option has not already been defined. Unrecognized
settings are ignored.

Numeric values are converted to numbers, and the values C<true> and
C<false> are converted to boolean values. Numeric-looking strings can
be preserved by enclosing them in double quotes, as illustrated by
the C<identifier> setting above. The surrounding quotes are removed
before the value is assigned.

The existing C<[cpan-maker]> section is handled separately to preserve
its established configuration names and behavior.

=head2 Option Precedence

Bootstrapper resolves option values according to the following
precedence, from highest to lowest:

=over 4

=item 1. Command-line options

Values explicitly supplied on the command line take precedence over
configuration settings and defaults.

=item 2. Configuration file

Values defined in Bootstrapper's configuration file are applied when the corresponding
option has not already been defined.

=item 3. Manifest defaults

Default values declared in F<role.yml> are applied to options that
remain undefined after initialization.

=back

This precedence follows the C<CLI::Simple> initialization lifecycle.
Bootstrapper loads configuration settings during C<init()>, after
command-line parsing. C<CLI::Simple> subsequently applies manifest
defaults only to options that remain undefined.

Consequently, extension authors can provide sensible defaults in
F<role.yml> while allowing projects to override those defaults through
Bootstrapper's configuration file.

=head1 CUSTOM BUILD TARGETS

The installed F<Makefile> and files under F<.includes/> are managed by
C<CPAN::Maker::Bootstrapper>. They are intentionally write-protected and
may be replaced by C<make update> when the bootstrapper is upgraded.

Project-specific build logic belongs in F<project.mk>, which is always
writable and is never touched by C<make update>. This provides an
upgrade-safe extension point for project-specific targets, variables,
and build ordering.

The managed include files live in the F<.includes/> directory,
where they are write-protected and clearly separated from project
files. The F<Makefile> includes them automatically:

 include .includes/bootstrap.mk
 include .includes/perl.mk
 include .includes/local.mk
 include .includes/help.mk
 include .includes/version.mk
 include .includes/git.mk
 include .includes/update.mk
 include .includes/upgrade.mk
 include .includes/bash-completion.mk
 include .includes/modulino.mk

These files are included if they exist:

 include config.mk
 include project.mk
 include extra-files.mk

=head2 Immutability Is a Feature

The managed build system is deliberately B<immutable>: the
F<Makefile>, everything under F<.includes/>, and the generated
F<.pm>/F<.pl> files are write-protected on purpose. This is a feature,
not a restriction. It lets C<make update> replace those files with
newer, better versions without clobbering anything of yours, and it
guarantees that two projects on the same bootstrapper version use the
same managed build rules -- there is no per-project drift hiding in a
locally edited managed rule.

You I<can> override any of it -- these are your files, and nothing stops you
from C<chmod +w> and editing a generated module or a managed include. But
you should not need to, and if you do, C<make update> will overwrite your
change. Every legitimate customization has a sanctioned hook that survives
C<make update>:

=over 4

=item * B<Project-specific targets, rules, and build ordering> --
F<project.mk> (always writable; never touched by C<make update>).

Reach for F<project.mk> when your project needs to do something the
generic build system can't know about, for example:

=over 4

=item * B<Build a companion artifact> the managed build doesn't produce --
generate a F<.pm.in> from a JSON/YAML schema, render documentation, compile
assets, or (as C<Amazon::API> does) build a Storable data file consumed at
runtime.

=item * B<Declare inter-module build order> the scanner can't infer --
C<lib/Foo/Bar.pm: lib/Foo.pm> when one module must be built before another.

=item * B<Deploy or publish> -- an C<scp>/upload/notify target that runs
after C<all>.

=item * B<Extend cleanup> -- a C<clean-local::> double-colon rule to remove
your own generated files, and C<CLEANFILES +=> for anything else.

=back

See L</What Belongs in F<project.mk>> for worked examples of each, and
L</What Does NOT Belong in F<project.mk>> for the line between your extensions
and the managed core.

=item * B<Build-behavior toggles> (dependency scanning, linting, syntax
checking, version-drift strictness) -- make variables set on the command
line or in F<config.mk> (see L</CONFIGURATION> and the variable list below).

=item * B<Template tokens in your source> -- declare them in
C<TEMPLATE_VARS> and let C<cmb resolve-vars> fill them, rather than
hand-editing a generated F<.pm> (see L</Custom Template Tokens>).

=item * B<Extra distribution files> -- list them in F<buildspec.yml>;
C<extra-files.mk> wires them into the tarball automatically.

=item * B<Dependencies the scanner cannot see> -- the sticky C<+> prefix in
F<requires> (see L</Dependencies Management>).

=back

If you find yourself wanting to edit a managed file, check this list first:
the hook you need almost certainly exists, and using it keeps you on the
upgrade path instead of forking the build system.

I<Why the generated F<.pm>/F<.pl> files are read-only:> they are
regenerated from their F<.pm.in>/F<.pl.in> sources when its
prerequisites require regeneration, so any edit you make directly to a
generated F<.pm> would be silently lost on the next C<make>.  The
C<chmod -w> is there to stop you from making that mistake. Edit the
F<.pm.in> source, not the generated F<.pm>.

The build stops if there is a F<.pm> file in F<lib/> that has no F<.pm.in>
file, because it would be added to the distribution. If you wrote it, rename
it to F<.pm.in>. If you removed the F<.pm.in> file, remove the F<.pm> file
too, or run C<make clean>.

=head2 How the Makefile Works

The installed F<Makefile> is structured around a few key concepts:

=over 4

=item * B<Source files> live in F<lib/> as F<.pm.in> and in F<bin/> as
F<.pl.in>. The build generates the final F<.pm> and F<.pl> files from
these sources by substituting C<E<64>PACKAGE_VERSIONE<64>> and other
tokens, running syntax checks, and optionally running perltidy and
perlcritic.

=item * B<Sentinel files> - the build uses sentinel files to track
incremental quality-gate state. F<.checked> records successful syntax
and validation checks, F<.tdy> records successful perltidy processing,
and F<.crit> records successful perlcritic processing. Each sentinel is
regenerated only when the source or the prerequisites for that gate
change.

=item * B<Dependency scanning> - C<scandeps-static.pl> scans your
source files and maintains the dependency files used by L<CPAN::Maker>
when generating distribution metadata, including F<requires>,
F<test-requires>, F<recommends>, and F<suggests>. Controlled by
C<SCAN=ON|OFF>.

=item * B<The distribution tarball> is the final output of C<make>.
It is built by C<make-cpan-dist.pl> using F<buildspec.yml>.

=item * B<Inter-module dependency discovery> - the build scans modules
within the distribution and generates F<deps.mk> so C<make> can build
modules in dependency order before syntax checking them. Dependencies
that cannot be inferred automatically may be added in F<project.mk>.

=back

Key build variables you can override on the make command line or in
F<config.mk>:

=over 4

=item C<SCAN=OFF> - skip distribution dependency scanning

=item C<LINT=OFF> - skip perltidy and perlcritic

=item C<SYNTAX_CHECKING=OFF> - skip C<perl -wc> syntax checks

=item C<MIN_PERL_VERSION=5.016> - minimum Perl version for Makefile.PL

=item C<PERLTIDYRC=/path/to/rc> - path to perltidy configuration

=item C<PERLCRITICRC=/path/to/rc> - path to perlcritic configuration

=item C<SKIP_TESTS=1> - interpreted by L<CPAN::Maker>; skips running
the test suite when building the distribution tarball

=item C<PERLWC_SKIP="file1 file2">  - space-separated list of files
to exclude from syntax and POD checks

=item C<POD=extract|remove> - extract POD to a companion F<.pod> file
or strip it entirely from the built F<.pm>

=item C<PERLINCLUDE="-I path"> - additional include paths used during
the C<perl -wc> syntax check. Defaults to C<-I lib -I local/lib/perl5>
for project-local checking; see L</The local dependency library>.

=item C<CPAN_INSTALLER=cpm|carton> - selects the installer used to
populate F<local/> for syntax checking and testing. Auto-detected (C<cpm>
preferred) if unset.

=back

Two further toggles, C<CMB_UPDATE_CHECK> and C<CMB_VERSION_DRIFT>, are set
in F<config.mk> rather than on the command line; see L</Automatic Drift and
Update Checks>. F<config.mk> is read on every invocation of C<make> and is
the right place for durable, machine- or project-wide build settings such as
C<SYNTAX_CHECKING=OFF> on a box without an installer.

=head2 What Belongs in F<project.mk>

=over 4

=item Custom targets

Any target specific to your project - generating assets, running
linters, deploying, sending notifications:

 .PHONY: deploy
 deploy: all ## deploy the distribution
     scp $(TARBALL) user@myserver:/opt/cpan

Add C<##> followed by a description to a target definition to include
the target in the output from C<make help>. Because F<project.mk> is
included in C<MAKEFILE_LIST>, project-specific targets are discovered
automatically:

 make help

There is no separate help table to maintain.

=item Inter-module dependencies

If your modules have build-time dependencies on each other, declare
them here rather than modifying the Makefile:

 lib/Foo/Bar.pm: lib/Foo.pm

=item Additional file generation

If your project generates code or configuration from templates beyond
what the standard Makefile handles:

 lib/Foo/Generated.pm.in: schema/foo.json
     perl bin/generate-module.pl $< > $@

=item Project-specific variables

 DEPLOY_HOST = myserver.example.com
 DEPLOY_PATH = /opt/cpan/incoming

=item Extending CLEANFILES

Add project-specific generated files to the cleanup target by
appending to C<CLEANFILES>:

 CLEANFILES += mygenerated.pm config/generated.yml

=item Extending the clean target

  clean-local::
         rm -rf workdir

=item Extending the test recipe

Use C<test-local> to incorporate additional development testing
activities into C<make test>, such as tests that use an alternative
test harness. Distribution tests should not depend on preparation
performed by this extension point.

For independently executable collections of author tests, delegate to
C<test-author> rather than duplicating the test harness invocation:

 .PHONY: test-integration
 test-integration: ## run integration tests
     $(NO_ECHO)$(MAKE) test-author AUTHOR_TESTS="$(INTEGRATION_TESTS)"

Define C<INTEGRATION_TESTS> in F<project.mk> to identify the desired
collection. Prepare its Perl module dependencies separately using
C<author-local> with the same test selection.

See L<README-TESTING.md|https://github.com/rlauer6/CPAN-Maker-Bootstrapper/blob/main/README-TESTING.md>
for examples of project-specific testing targets.

=back

=head2 What Does NOT Belong in F<project.mk>

=over 4

=item * Modifications to existing targets like C<all>, C<clean>, C<requires>

=item * Replacing managed variables such as C<DEPS> or C<CLEANFILES>.

Use documented extension points such as C<CLEANFILES +=> where
provided rather than redefining the managed value.

=item * Anything that duplicates logic already in the managed Makefile

=back

=head2 Custom Template Tokens

The build generates each F<.pm>/F<.pl> from its F<.pm.in>/F<.pl.in> source
by substituting C<E<64>TOKENE<64>> placeholders through C<cmb resolve-vars>.
The standard tokens (C<E<64>PACKAGE_VERSIONE<64>>, C<E<64>MODULE_NAMEE<64>>,
C<E<64>GIT_SHAE<64>>, and the other git-metadata variables) are always
available, but the mechanism is extensible: a project can define its own
tokens without editing any managed file.

To add a token, declare its name in C<TEMPLATE_VARS> (in
F<project.mk>) and provide a value -- as a make variable, an exported
environment variable, or through the variables file passed to
C<resolve-vars>. For example, to stamp a build timestamp:

  # in project.mk
  BUILD_DATE      := $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
  TEMPLATE_VARS   += BUILD_DATE

  # in a .pm.in source
  our $BUILD_DATE = 'E<64>BUILD_DATEE<64>';

C<cmb resolve-vars> then fills C<E<64>BUILD_DATEE<64>> from the value
when its prerequisites require regeneration. The token grammar is
uppercase-only (C<E<64>[A-Z0-9_]+E<64>>), so placeholders never
collide with real Perl such as C<@_> or C<@ISA>.

By default, substitution is B<fail-loud> for placeholders that appear
in live code: if a token has no value, the build stops and names the
offending token rather than silently substituting an empty string.

Placeholders that occur only in POD or comments do not require values.
C<--no-strict> may be used to downgrade a missing live-code value to a
warning and leave the placeholder unchanged.

=head2 Keeping the build system up to date

The following targets manage the lifecycle of the build system itself:

=over 4

=item C<make check-upgrade> / C<make upgrade-check>

Checks MetaCPAN to see if a newer version of
C<CPAN::Maker::Bootstrapper> is available.

=item C<make upgrade>

Checks MetaCPAN, installs the latest version via C<cpanm>, then
automatically runs C<make update> to refresh the managed project
files.

=item C<make update>

Copies the managed files from the currently installed bootstrapper
distribution into your project directory. After running, use
C<git diff> to review what changed.

The following files are managed and may be updated:

 Makefile
 .includes/bootstrap.mk
 .includes/perl.mk
 .includes/local.mk
 .includes/git.mk
 .includes/help.mk
 .includes/update.mk
 .includes/upgrade.mk
 .includes/version.mk
 .includes/bash-completion.mk
 .includes/modulino.mk

Your F<project.mk>, F<buildspec.yml>, F<requires>, F<VERSION>, source
files and tests are B<never> touched by C<make update>.

=item C<make cpanm>

Installs C<cpanminus> if it is not already available on your
C<PATH>. Required for C<make upgrade> to work:

 make cpanm && make upgrade

=back

=head2 Automatic Drift and Update Checks

Every build runs two checks before proceeding, so you don't have to
remember to run C<make check-upgrade> yourself:

=over 4

=item *

Is a newer C<CPAN::Maker::Bootstrapper> published on CPAN than the
one installed on this machine?

=item *

Do this project's managed files still match what the I<currently
installed> C<CPAN::Maker::Bootstrapper> would produce?

=back

These are independent questions - your installed bootstrapper can be
fully current while a given project has still drifted from it (most
commonly because the project hasn't been through C<make update>
since you last upgraded), or your bootstrapper itself can be behind
CPAN while every project stays perfectly in sync with it.

I<Drift> can happen for either of two reasons: your installed
C<CPAN::Maker::Bootstrapper> was upgraded since this project last ran
C<make update>, or a managed file was hand-edited despite the
warnings not to (see L</What You Should Never Modify>). C<make>
doesn't try to tell these apart - the fix is the same either way:

 make update

Two variables, set in F<config.mk>, control how strict these checks
are:

=over 4

=item C<CMB_UPDATE_CHECK> (C<ON>|C<OFF>, default C<ON>)

Set to C<OFF> to skip the MetaCPAN lookup - useful in CI or offline
environments where the network call would just fail or slow things
down.

=item C<CMB_VERSION_DRIFT> (C<FAIL>|C<WARN>|C<IGNORE>, default C<FAIL>)

Controls what happens when a project's managed files no longer match
the installed bootstrapper. C<FAIL> stops the build until you run
C<make update>; C<WARN> prints a message and continues; C<IGNORE>
skips the check entirely.

=back

=head2 What You Should Never Modify

The files in F<.includes/> - F<perl.mk>, F<git.mk>, F<help.mk> etc.  -
are managed files that will be overwritten by C<make update>.  Do not
modify managed files directly. Use F<config.mk> for documented build
variables and F<project.mk> for project-specific targets, rules, and
build ordering.

The F<Makefile> itself is also managed and will be overwritten by
C<make update>. Use the documented project-level configuration and
extension files instead.

=head2 Dependencies Management

The build system scans F<.pm.in> and F<.pl.in> source files and
maintains the dependency files used by L<CPAN::Maker> when generating
distribution metadata:

 F<requires>
 F<test-requires>
 F<recommends>
 F<suggests>

Dependencies required exclusively by author tests are discovered and
installed separately using C<make author-local>. They are installed
into the same F<local/> library but are not incorporated into the
distribution dependency metadata by this operation.

Distribution dependency scanning is controlled by C<SCAN>. Set
C<SCAN=OFF> to skip updates to F<requires>, F<test-requires>,
F<recommends>, and F<suggests> for a build; the default is C<ON>.

To prevent an entry in a distribution dependency file from being
removed by a rescan, prefix the module
name with C<+>. These entries are sticky and survive all subsequent
scans even if the scanner no longer detects them.  To pin a specific
version, simply edit the version number in the F<requires> file. If
the scanner subsequently detects a different version, the Makefile
will preserve your pinned version. Note that pinned versions are
B<never> updated automatically - if you want to adopt a newer version
you must edit the file manually.

In your requires file:

  +Foo::Bar 1.0    # sticky - survives all rescans
  Baz::Qux  2.5   # version pinned - scanner won't override this version

I<Note: These two mechanisms are independent - C<+> controls whether an entry
survives rescans, while the version number controls what version is
required.>

=head3 The local dependency library

Syntax checking is performed in a project-local environment: each
generated F<.pm> is compiled with C<perl -wc> against C<lib> and a
project-local library at F<local/lib/perl5>, with C<PERL5LIB>
explicitly cleared for the check. This reduces reliance on modules
installed outside the project and helps expose undeclared dependencies.
The local library may accumulate modules installed for author tests
or earlier versions of the software. An independently prepared build
environment provides additional assurance that the distribution's
dependency declarations are complete.

To populate that library, the build installs required runtime and
distribution test dependencies into F<local/> using C<cpm> (preferred)
or C<carton>:

  make local

Dependencies classified as C<recommends> or C<suggests> are not
automatically installed. Author test dependencies can be installed
explicitly using C<make author-local>.

This runs automatically as a prerequisite of the module build, so a
normal C<make> installs dependencies first, then syntax-checks against
them.

C<cpm> is preferred because it supports multiple resolvers directly
from F<build-mirrors>. C<carton> is also supported; see
L</build-mirrors> for its mirror behavior.

The use of a F<build-mirrors> file versus specifying the mirrors in
the dependency files determines the scope of their
use. F<build-mirrors> (and F<cpanfile> mirror declarations) set the
resolvers used for B<every> dependency in the build. To route a
B<single> module to a specific mirror, URL, or distribution -- without
affecting how anything else resolves -- annotate that module's entry
in F<requires> with C<mirror=>, C<url=>, or C<dist=> (see
L</build-mirrors>).

The C<+> prefix also allows authors to declare required dependencies
that static scanning (C<scandeps-static.pl>) cannot discover, such as a
module loaded dynamically through a method call rather than a C<use>
statement. Declare such modules explicitly in F<requires> with C<+>,
which makes the entry sticky and preserves it across rescans:

  +Log::Log4perl    # loaded at runtime via a framework call; scanner can't see it

=head3 F<build-mirrors>

When using the preferred CPAN installer (C<cpm>), the build system
reads mirror URLs, one per line, from a F<build-mirrors> file in the
project root and passes each as a resolver. This allows the build to
resolve dependencies against one or more configured CPAN-compatible
repositories, including private DarkPAN repositories.

When C<carton> is used, because it does not support multiple mirrors
when setting the mirror using an environment variable, the build
system will use the first mirror in your F<build-mirrors> file if
present. C<carton> supports multiple mirrors only by specifying them
in the F<cpanfile>.

Entries in F<requires>, F<suggests>, and F<recommends> may carry optional
qualifiers after the version to control where a module resolves from:

  +Foo::Bar 1.0 mirror=https://cpan.openbedrock.net/orepan2
  +Baz::Qux 2.5 url=https://example.com/authors/id/D/DU/DUMMY/Baz-Qux-2.5.tar.gz
  +Xyz::Abc 0.9 dist=Xyz-Distribution

Only C<dist=>, C<url=>, and C<mirror=> are permitted after the version;
anything else is an error. Prefix such entries with the sticky C<+> so the
scanner does not strip the annotation on a later rescan. See L<CPAN::Maker>
for the full format.

=head1 MODULINOS

A modulino is a Perl module that doubles as a runnable script by
checking whether it was invoked directly or loaded as a library:

 package Foo::Bar;

 caller or __PACKAGE__->main;

 sub main {
   ...
   exit 0;
 }

Modulinos are useful for CLI scripts because they encourage
encapsulation, simplify unit testing, and keep logic organized
in named methods rather than inline code.

The C<Makefile> provides a C<modulino> target that generates a wrapper
script for invoking your module. By default it uses C<MODULE_NAME>,
producing a script named after the module:

 make modulino

For a project named C<Foo::Bar> this creates C<bin/foo-bar.in>.
C<make> then builds C<bin/foo-bar> from that source file via a
pattern rule, and the executable ends up in the distribution.

To create a modulino wrapper for a module other than the primary
project module, override C<MODULE_NAME>:

 make modulino MODULE_NAME=Foo::Bar::Buz

This creates C<bin/foo-bar-buz.in> invoking C<Foo::Bar::Buz>.

To give the wrapper a short or memorable name independent of the
module name, set C<ALIAS>:

 make modulino MODULE_NAME=Foo::Bar::Buz ALIAS=fbb

This creates C<bin/fbb.in> which still invokes C<Foo::Bar::Buz>.
C<ALIAS> accepts either a plain name (C<fbb>) or a module-style
name (C<Foo::Bar::Buz>) - colons are converted to hyphens and
the result is lowercased.

The generated wrapper scripts (without the C<.in> suffix) are
automatically added to F<.gitignore> since they are build artifacts.
The C<.in> source files are tracked by git.

=head2 Continuous Integration

CPAN::Maker::Bootstrapper provides a clean-room build path that can be
used locally or from a CI system.

The CI design separates source acquisition from project build
responsibilities:

  source acquisition       caller or CI system
  build environment        builder
  project build            make

A CI system such as GitHub Actions is responsible for checking out the
project. F<builder> then operates on that existing project directory,
installs the required build environment and dependencies, and runs the
project build.

C<make build-ci> provides the corresponding local clean-room build. It
uses the current working tree as its source, copies that tree into a
disposable container build directory, removes the copied F<local/>
directory, and invokes F<builder> there.

This separation keeps F<builder> independent of repository hosting,
branch selection, and source-control workflow while allowing the same
build mechanism to be used both locally and in CI.

The build lifecycle is:

 builder.env
     |
     v
 builder-pre
     |
     v
   make
     |
     v
 builder-post

F<builder> can run unmodified in GitHub Actions, in another CI runner,
or by hand from the command line.

=head3 Running builder manually

F<builder> operates on an existing project directory. Source acquisition
is deliberately outside its responsibility; the caller must clone,
check out, or otherwise provide the project before invoking F<builder>.

Run it from the root of a project:

  ./builder

or pass the project directory explicitly:

  /builder /path/to/project

The project directory defaults to the current working directory.

F<builder> changes to that directory, loads the project CI environment,
resolves and installs the required build dependencies, and runs the
configured build lifecycle.

For the standard containerized clean-room build, use:

  make build-ci

C<make build-ci> copies the current working tree into a disposable build
environment and invokes F<builder> there. Because it operates on the
current working tree rather than cloning the repository, the build may
include uncommitted and untracked files present on disk.

=head3 Environment variables

F<builder> accepts environment variables that control dependency
installation and build behavior. These values may also be set in
F<builder.env>.

=over 4

=item C<INSTALLER>

The command used to install Perl dependencies.

The default is:

  cpm install -g --show-build-log-on-failure --verbose

=item C<SCAN>

Controls dependency scanning during the project build.

The builder default is:

  SCAN=on

=item C<SYNTAX_CHECKING>

Controls Perl syntax checking during the project build.

The builder does not enable syntax checking by default. To use syntax
checking as a CI quality gate, add the following to F<builder.env>:

  SYNTAX_CHECKING=on

=item C<LINT>

Controls the perltidy and perlcritic quality gates.

The builder does not enable linting by default. To enable configured
lint tools during CI, add:

  LINT=on

to F<builder.env>.

=item C<PERLTIDYRC>

Specifies the perltidy profile used when linting is enabled.

If C<PERLTIDYRC> is not defined, F<builder> looks for F<.perltidyrc>
or F<perltidyrc> in the project. An explicitly supplied value is not
overwritten by profile discovery.

When a profile is configured and C<LINT=on>, F<builder> installs
L<Perl::Tidy> before running the project build.

If C<PERLTIDYRC> names a file that does not exist, the build fails.

=item C<PERLCRITICRC>

Specifies the perlcritic profile used when linting is enabled.

If C<PERLCRITICRC> is not defined, F<builder> looks for
F<.perlcriticrc> or F<perlcriticrc> in the project. An explicitly
supplied value is not overwritten by profile discovery.

When a profile is configured and C<LINT=on>, F<builder> installs
L<Perl::Critic> and the supporting policy modules required by the
managed build.

If C<PERLCRITICRC> names a file that does not exist, the build fails.

Setting C<LINT=on> without either a perltidy or perlcritic profile is
treated as a configuration error.

=item C<NO_ECHO>

Passed through to the generated Makefile when set.

=item C<CMB_VERSION_DRIFT>

Controls how F<builder> handles differences between the installed
CPAN::Maker::Bootstrapper version and the version expected by the
project.

The generated F<builder.env> defaults this to:

  CMB_VERSION_DRIFT=ignore

=back

=head3 F<builder.env>

Before installing project build dependencies or running the project
build, F<builder> loads F<builder.env> from the project root when that
file exists.

Variables defined there are exported to the build environment and are
used when resolving the effective CI build policy.

A generated project includes:

  CMB_VERSION_DRIFT=ignore
  NO_ECHO=

The default builder performs a clean distribution build but does not
enable syntax checking or linting as CI phase gates. Projects that want
those checks may opt in through F<builder.env>.

For example:

  SYNTAX_CHECKING=on
  LINT=on

When linting is enabled, provide a F<perltidyrc>, F<.perltidyrc>,
F<perlcriticrc>, or F<.perlcriticrc> for each lint tool the CI build
should run. The corresponding tool dependencies are installed by
F<builder> before C<make> is invoked.

F<builder.env> therefore provides a project-local place to define CI
policy without modifying F<builder> itself.

=head3 Builder lifecycle hooks

F<builder> exposes two Makefile hooks around the main project build:

  builder-pre
  builder-post

The build lifecycle is:

  builder.env
      |
  builder-pre
      |
  make
      |
  builder-post

C<builder-pre> runs after F<builder.env> has been loaded and before the
main C<make> invocation.

C<builder-post> runs only after the main build completes successfully.

Generated projects define both targets as empty double-colon targets:

  builder-pre::

  builder-post::

Projects may extend them in F<project.mk> without modifying the managed
Makefile.

For example:

  builder-pre::
          ./prepare-ci-environment

  builder-post::
          ./collect-build-artifacts

These hooks are intended for project-specific CI setup and post-build
work that should remain outside the managed build files.

=head3 C<make build-ci>

C<make build-ci> runs the current project in a disposable containerized
build environment.

Unlike a CI workflow that clones the repository, C<build-ci> uses the
current working tree as its source. The project is mounted read-only,
copied into the container build area, and then passed to F<builder>
after the copied F<local/> directory has been removed.

This means the build reflects the files currently present on disk,
including uncommitted changes and untracked files.

The local Perl module installation is therefore reconstructed independently
of the author's existing F<local/> directory. The source tree itself
is not modified by the container build.

C<make build-ci> accepts the following variables:

  DOCKER_BUILD_IMAGE  - container image used for the build
  DOCKER_CPAN_INSTALLER
                      - dependency installer command used in the container
  BUILD_LOG           - path used for captured build output
  MODULE_NAME         - primary module name passed into the clean-room build

For example:

  make build-ci

or:

  make build-ci DOCKER_BUILD_IMAGE=debian:trixie

The command exits with the status of the container build even though
the output is also written to C<BUILD_LOG>.

=head3 Builder input files

F<builder> recognizes project files that supply additional build
requirements without modifying F<builder> itself.

=over 4

=item F<build-requires>

Additional Perl modules required to build the project. F<builder>
installs these dependencies before invoking the project build.

=item F<build-apt-deps>

A whitespace-separated list of additional Debian packages required by
the project build.

F<builder> installs these packages in addition to its standard build
environment before installing Perl dependencies.

For example:

  libxml2-dev
  libpq-dev

=item F<build-mirrors>

A list of CPAN mirror URLs, one per line.

Use this file when the build requires a DarkPAN or another additional
CPAN-compatible repository.

For example:

  https://cpan.openbedrock.net
  https://cpan.metacpan.org

The configured mirrors are used when resolving project dependencies.

=back

These files describe build inputs. For environment variables use
F<builder.env>; for project-specific Makefile behavior use
F<project.mk>.

=head3 C<perlcritic> and C<perltidy> Gates

Linting is disabled by default in the builder. To enable it, set
C<LINT=on> in F<builder.env> and provide the appropriate lint profiles
as described under L</Environment variables>.

For reproducible CI builds, keep the project's C<perltidyrc> and
C<perlcriticrc> aligned with the configuration used in your development
environment.

Many editors and IDEs run Perltidy or Perl::Critic automatically while
you work. If those tools use a personal configuration that differs from
the project's checked-in configuration, code that appears clean locally
may fail when linting is enabled during C<build-ci>.

=head3 See Also

See the C<make workflow> entry under L</Makefile Targets> and
L</make build-ci>.

=head1 PREREQUISITES

The following tool(s) must be on your C<PATH>:

=over 4

=item * C<git> - used to read global identity config

=item * C<make> - GNU make is required to build the project

=item * C<curl> - used by C<make upgrade> to query MetaCPAN

=item * C<cpm> or C<carton> - installs declared dependencies into a
project-local library (F<local/lib/perl5>) for syntax checking and testing

=back

You can set make variables like C<SYNTAX_CHECKING> in F<config.mk>, which
is included on every invocation of C<make>, to alter build behavior -- for
example C<SYNTAX_CHECKING=OFF> to skip the check when neither installer is
present (this also disables a check that can expose undeclared
dependencies).

I<Note: neither C<cpm> nor C<carton> is a hard prerequisite of
C<CPAN::Maker::Bootstrapper> itself; they are needed only to populate the
local library for development and testing. C<cpm> is preferred for its
multi-mirror support (see L</build-mirrors>).>

=head1 CAVEATS

=over 4

=item F<.pm> and F<.pl> Generation

Generated F<.pm> and F<.pl> files are derived from their
F<.pm.in>/F<.pl.in> sources through C<cmb resolve-vars> and are
read-only. Always edit the F<.in> source.

Use C<E<64>PACKAGE_VERSIONE<64>> like this:

C<our $VERSION ='>C<E<64>PACKAGE_VERSIONE<64>>C<';>

=item The import feature cannot be used with C<--stub>

=item git

C<git> is used throughout the framework. C<make git> initializes the
repository and creates the initial commit, and the Bootstrapper reads
user identity and related defaults from your configuration file,
your local F<.git/config> or the global C<git> configuration.

=back

=head1 FAQ

=head2 My build is failing with a module not found error during syntax
checking

There are several common causes.

One possible cause is an inter-module build-order dependency. The build
system normally detects dependencies between modules in the distribution
and writes them to F<deps.mk>, allowing C<make> to build prerequisite
modules before syntax-checking modules that depend on them.

For example, if C<lib/Foo/Bar.pm> uses C<lib/Foo.pm>, the generated
dependency rules ensure that C<Foo.pm> is built first.

If the dependency cannot be inferred automatically, declare it explicitly
in F<project.mk>:

 lib/Foo/Bar.pm: lib/Foo.pm

See the inter-module dependencies entry under L</CUSTOM BUILD TARGETS>
for details.

Another cause is a required dependency that is not available to the
Perl interpreter. Syntax checking clears C<PERL5LIB> and includes
F<lib/> and F<local/lib/perl5> by default. This helps expose undeclared
dependencies, although modules available through Perl's standard
include paths may still be found.

Confirm it is in F<requires> (add it with a sticky C<+> if the scanner
can't see it -- see L</Dependencies Management>), then C<make local>
to install it. This can expose a missing declaration on your machine
instead of on someone else's.

If the module genuinely cannot be loaded outside its runtime
environment (an Apache handler, a mod_perl module, etc.), add it to
C<PERLWC_SKIP> in F<project.mk>:

 PERLWC_SKIP = lib/My/Apache/Handler.pm

Files listed in C<PERLWC_SKIP> are excluded from the C<perl -wc>
syntax-checking and POD-checking stages. They are still built and
included in the distribution; only those validation steps are skipped.

=head2 How do I do a fast build during development?

 make quick

This disables distribution dependency scanning and all linting
(perltidy, perlcritic) for the current build. F<requires>,
F<test-requires>, F<recommends>, and F<suggests> are not updated.
Syntax checking remains enabled.

Use C<make> without flags when you are
ready to do a full build before committing or releasing.

You can also disable individual features:

 make SCAN=OFF             # skip distribution dependency scanning only
 make LINT=OFF             # skip all linting only
 make SYNTAX_CHECKING=OFF  # skip syntax checking only

=head2 How do I run a single test without rebuilding the distribution?

 make test-smoke SMOKE_TESTS=t/01-basic.t

This executes the selected test against the existing development
sources and local Perl installation without rebuilding the software
or installing dependencies. If you have changed a source template,
regenerate the corresponding source file first, for example with
C<make check>.

=head2 How do I install dependencies for author tests?

 make author-local
 make test-author

Both targets use C<AUTHOR_TESTS> to select tests. By default, they
operate on test files directly beneath F<xt/author/>. Dependencies
needed exclusively by author tests are not added to the distribution's
dependency declarations by C<author-local>.

See L<README-TESTING.md|https://github.com/rlauer6/CPAN-Maker-Bootstrapper/blob/main/README-TESTING.md>
for examples of selecting tests and organizing specialized test suites.

=head2 Why should I commit config.mk to my project?

The bootstrapper generates F<build-config.mk> using the tools
and configuration available in the current build environment.
This provides a usable starting configuration without requiring
the developer to specify every build setting.

However, discovered settings may differ between machines.
For example, developers may have different perltidy or
perlcritic configuration files, or different tools installed.

F<config.mk> allows the project to override these discovered
settings and establish a consistent build policy.

For example:

  SCAN = ON
  LINT = ON
  SYNTAX_CHECKING = ON
  PERLTIDYRC = .perltidyrc
  PERLCRITICRC = .perlcriticrc

Commit F<config.mk> and any referenced configuration files
to source control so that developers and CI use the same
project-defined settings.

F<build-config.mk>, on the other hand, is generated for the
current environment and should not be committed.

=head2 How do I add a new module or script to the project?

Create the source file with the C<.pm.in> or C<.pl.in> extension in
the appropriate directory:

 lib/My/New/Module.pm.in
 bin/my-script.pl.in

The build system discovers them automatically via C<find-files> - no
changes to the Makefile are required. The next C<make> will include
them in the dependency scan and the distribution.

=head2 How do I include additional files in the distribution?

Edit F<buildspec.yml> and add entries to the C<extra-files> section:

 extra-files:
   - ChangeLog
   - README.md
   - share:
     - my-config-template.yml
     - my-data-file.json

Files listed under C<share:> are installed into the distribution's
share directory and can be accessed at runtime via
L<File::ShareDir>.

The build verifies that files listed in C<extra-files> are tracked by
git. This helps catch files that have been added to the distribution
but accidentally omitted from the project repository.

Some extra files are generated build artifacts and therefore B<should
not be committed> to the repository. Add those files to
F<extra-files.skip>, one file per line:

 generated/service-data.dat
 share/generated-index.json

Blank lines and lines beginning with C<#> are ignored.

F<extra-files.skip> only disables the git tracking check for those
files. The files remain part of the distribution and continue to be
included as dependencies when determining whether the distribution
tarball must be rebuilt.

When C<DARKPAN_REQUIRES> is enabled, F<cpanfile.darkpan> and
F<cpanm.darkpan> are automatically added to F<buildspec.yml> as extra
files. They are therefore subject to the normal git tracking check. If
the developer wants to include these generated manifests in the
distribution without tracking them in the repository, they may be
added explicitly to F<extra-files.skip>. See the C<DARKPAN_REQUIRES>
entry under L</Makefile Targets>.

=head2 I want to pin a version or add a module the scanner missed

Edit F<requires> directly. Prefix the module name with C<+> to make
the entry sticky - it will survive all subsequent rescans even if the
scanner no longer detects it:

 +My::Required::Module 1.5

To pin a version without making the entry sticky, just set the version
number. The scanner will preserve your version if it detects a
different one on subsequent builds:

 Some::Module 2.0

These two mechanisms are independent - C<+> controls survivability,
the version number controls what version is required. See L</Dependencies Management>
for full details.

=head2 I want to exclude a module the scanner found

Create a F<requires.skip> file in the project root with one module
name per line:

 My::Own::Module
 Some::Transitive::Dep

The scanner will never add these to F<requires>. Use
F<test-requires.skip> for the same effect on test dependencies.

Note that on a clean first build neither skip file has any effect
since there is no prior F<requires> file to compare against. The skip
list takes effect from the second build onward.

=head2 I edited a .pm file and my changes disappeared

The C<.pm> files in F<lib/> are generated from the C<.pm.in> sources
and are write-protected. Always edit the C<.pm.in> file - the C<.pm>
is regenerated when its prerequisites require regeneration and your
changes will be lost.

If you are unsure which file to edit:

 ls -l lib/My/Module.pm lib/My/Module.pm.in

The C<.pm.in> file is the one you own.

=head2 Why does my build say it has drifted from the installed bootstrapper?

This means your project's managed files (F<Makefile>,
F<.includes/*.mk>) no longer match what your I<currently installed>
C<CPAN::Maker::Bootstrapper> would generate. There are two ways this
happens - upgrading your bootstrapper (e.g. via C<cpanm
--upgrade-all>) instantly "drifts" every project you haven't yet
updated, or a managed file was edited by hand. Both are fixed the
same way:

 make update

If you don't want a drifted project to fail the build outright, set
C<CMB_VERSION_DRIFT=WARN> (or C<=IGNORE>) in that project's
F<config.mk>. See L</Automatic Drift and Update Checks>.

=head2 make update overwrote something I changed in a managed file

The managed files in F<.includes/> should never be edited directly.
Use F<config.mk>, F<project.mk>, or the other documented project-level
extension points instead.

This is why C<make git> and committing your F<.includes/> directory is
strongly recommended - git is your safety net for the entire build
system.

=head2 C<make> says nothing to do but my source changed

The most common cause is that the generated C<.pm> file is newer than
the C<.pm.in> source. This can happen if you accidentally edited the
C<.pm> directly or if file timestamps got out of sync. Force a rebuild:

 touch lib/My/Module.pm.in

Or do a clean rebuild:

 make clean && make

=head2 How do I disable dependency scanning temporarily?

 make SCAN=OFF

This skips distribution dependency scanning for that run, so
F<requires>, F<test-requires>, F<recommends>, and F<suggests> are not
updated.

Inter-module dependency discovery for F<deps.mk> is independent of
C<SCAN> and may still run when syntax checking is enabled. The default
is C<SCAN=ON>.

=head2 How do I disable syntax checking temporarily?

 make SYNTAX_CHECKING=OFF

Similarly you can disable individual quality gates:

 make PERLTIDY="" PERLCRITIC=""

=head2 How do I upgrade the build system?

 make upgrade

This checks MetaCPAN for a newer version of
C<CPAN::Maker::Bootstrapper>, installs it via C<cpanm>, and
automatically refreshes the managed files in F<.includes/> with
C<make update>. Review the changes with C<git diff>.

If C<cpanm> is not installed:

 make cpanm && make upgrade

=head2 I want to add a bash script to my distribution

Create the script in F<bin/> with a C<.sh.in> extension:

 bin/my-script.sh.in

The build system will process it through the standard token
substitution (replacing C<E<64>PACKAGE_VERSIONE<64>> and
C<E<64>MODULE_NAMEE<64>>), make it executable, and include it in the
distribution automatically.

If your script is more than a few lines of bash, consider writing it
as a I<modulino> instead - a Perl module that doubles as a runnable
script. Modulinos are easier to test, encourage encapsulation, and
give you the full power of Perl and CPAN. The build system has
first-class support for them:

 make modulino

This generates a bash wrapper in F<bin/> that invokes your module as
a script if it uses the modulino pattern:

 caller or __PACKAGE__->main;

See L</MODULINOS> for full details.

=head2 Can I distribute the POD in my modules separately?

When you package your CPAN distribution you can strip the pod from
your modules or you can extract the pod and provide them as separate
C<.pod> files. The C<POD> make variable controls that behavior:

=over 4

=item C<make POD=extract>

C<extract> will strip POD from your module and create a C<.pod> file
containing the stripped POD that will be added to your distribution.

=item C<make POD=remove>

C<remove> will strip POD from your module. No POD will be included in
the distribution.

=back

=head2 My build is failing during syntax checking with
C<...use_log4perl() requires Log::Log4perl...>

If you are using C<CLI::Simple> with its built-in logging support based
on C<Log::Log4perl>, you probably have something similar to this in
your code:

  __PACKAGE__->use_log4perl({ level => 'info' });

This requires C<Log::Log4perl> to be installed at runtime.

C<CPAN::Maker::Bootstrapper> scans your project to discover
dependencies and installs them into an isolated build environment for
syntax checking. This reduces the possibility that modules installed
outside the project mask undeclared dependencies.

Because your code does not directly load C<Log::Log4perl>, the
dependency scanner may not discover it. Furthermore, C<CLI::Simple>
declares C<Log::Log4perl> as an optional dependency, so it is not
automatically installed.

You can explicitly declare the dependency in either of two ways:

=over 4

=item 1. Add an appropriate dependency declaration near the call to
C<__PACKAGE__->use_log4perl()>

  require Log::Log4perl;

or

  use Log::Log4perl();

=item 2. Add C<Log::Log4perl> directly to your C<requires> file:

  +Log::Log4perl

=back

The C<+> prefix instructs C<CPAN::Maker::Bootstrapper> to retain this
manually declared dependency when rescanning your project.

I<Note: The same approach applies to other required modules that the
dependency scanner cannot discover. See L</Dependencies Management>.>

=head2 Something still doesn't work - how do I report an issue?

First check the L</FAQ> sections above - your
issue may already be covered.

If you believe you have found a bug or want to request a feature,
please open an issue on GitHub:

 https://github.com/rlauer6/CPAN-Maker-Bootstrapper/issues

When reporting a bug please include:

=over 4

=item * The version of C<CPAN::Maker::Bootstrapper> (C<cmb --version>
or C<perl -MCPAN::Maker::Bootstrapper -e 'print $CPAN::Maker::Bootstrapper::VERSION'>)

=item * The output of C<make -n> or C<make --debug=v> if the issue is
build-related

=item * Your F<buildspec.yml> and F<project.mk> if relevant (redact
any sensitive information)

=item * The Perl and GNU make versions (C<perl --version>, C<make --version>)

=item * B<MAKE SURE YOUR SUBMISSION DOES NOT CONTAIN SECRETS!>

=back

Pull requests are welcome. The project follows the standard GitHub
fork-and-PR workflow.

=head1 SEE ALSO

L<CPAN::Maker> - the distribution builder driven by C<buildspec.yml>
(includes C<make-cpan-dist.pl>)

L<CLI::Simple> - the CLI framework used by the bootstrapper itself and
optionally by generated CLI module stubs

L<CPAN::Maker::Bootstrapper::ConfigReader> - the config reader bundled
with this distribution, available for use in your own tools.

L<Module::ScanDeps::Static> - the static scanner used for CPAN
dependency discovery and for inter-module build-order discovery
through F<deps.mk>.

=head1 DEPENDENCIES

The current runtime, build, test, recommended, and suggested
dependencies are declared in the distribution metadata generated by
L<CPAN::Maker>.

See F<Makefile.PL>, F<META.json>, or F<META.yml> in the distribution
for the authoritative dependency set.

Some optional features require additional dependencies only when those
features are used. Dependencies needed exclusively for author tests
are managed separately and are not part of the distribution metadata.

=head1 VERSION

This documentation refers to version 2.6.8

=head1 AUTHOR

Rob Lauer - E<lt>rlauer@treasurersbriefcase.comE<gt>

=head1 LICENSE

Copyright 2026, Robert C. Lauer All right reserved.

This library is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=cut
