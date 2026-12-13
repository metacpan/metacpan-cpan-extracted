package Developer::Dashboard;

use strict;
use warnings;

use Exporter ();
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use Developer::Dashboard::GoRoutine;
use Developer::Dashboard::Handle;
use Developer::Dashboard::Version ();

our $VERSION = $Developer::Dashboard::Version::VERSION;
our @ISA = qw(Exporter);

our @EXPORT = ( 'd2', @Developer::Dashboard::GoRoutine::EXPORT );
our @EXPORT_OK = @EXPORT;

# import()
# Exports d2 and GoRoutine's public API into the requesting package, while
# installing GoRoutine's syntax filter in the importing source file.
# Input: optional list of exported symbol names.
# Output: none; symbols and the GoRoutine source filter are installed.
sub import {
    my ( $class, @symbols ) = @_;
    Developer::Dashboard::GoRoutine->import();
    return $class->export_to_level( 1, $class, @symbols );
}

my %HANDLE_BY_CWD;

# d2()
# Returns a Developer::Dashboard::Handle scoped to the current working
# directory - the same runtime, project-root discovery, and configured path
# aliases the dashboard/d2 command line resolves, callable in-process. See
# Developer::Dashboard::Handle for what the returned object can do
# (->paths, ->run, and any d2 subcommand as a bareword method).
# Memoized per working directory: repeated calls from the same directory
# reuse the same handle instead of rebuilding its registry each time.
# Input: none.
# Output: Developer::Dashboard::Handle object.
sub d2 {
    my $cwd = current_working_directory();
    $HANDLE_BY_CWD{$cwd} = Developer::Dashboard::Handle->new( cwd => $cwd ) if !$HANDLE_BY_CWD{$cwd};
    return $HANDLE_BY_CWD{$cwd};
}

# package env
# Provides the env->include(...) bareword class-method entry point usable
# from a .env.pl file after "use Developer::Dashboard;", the .env.pl
# counterpart to the "# include <skill.path>" comment directive
# Developer::Dashboard::EnvLoader recognizes in plain .env files. Perl
# resolves a bareword before "->" as a literal package name string at parse
# time regardless of any same-named sub, so this has to be a real package
# (not a plain exported sub like d2 itself) for "env->include(...)" to work
# at all - loading Developer::Dashboard is what makes it available, the same
# practical effect DD-979 asked for, even though it is not (and cannot be) a
# literal @EXPORT entry the way d2 is.
package env;

# include($spec)
# Forwards to Developer::Dashboard::EnvInclude->include - see that module for
# the full resolution, loading, and namespacing behaviour.
# Input: dotted skill path string, optionally suffixed with ".*".
# Output: ordered array reference of the env files that were loaded.
sub include {
    my ( undef, $spec ) = @_;
    require Developer::Dashboard::EnvInclude;
    return Developer::Dashboard::EnvInclude->include($spec);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Developer Dashboard - a home for day-to-day development

=head1 VERSION

6.58

=head1 INTRODUCTION

Developer Dashboard brings the everyday tools of local development into one
place. Its browser interface, shell commands, prompt status, and scheduled
checks share the same saved pages, settings, and runtime data.

Use it to keep project links and notes close at hand, run repeatable checks,
open files quickly, inspect structured data, and manage recurring container
workflows. Project-specific settings can sit alongside shared home settings,
so one installation can support several codebases without forcing them to use
the same pages or commands.

=begin html

<p><img src="https://raw.githubusercontent.com/manif3station/developer-dashboard/master/docs/images/init.png" alt="A terminal session: d2 init reports the runtime it created in the home directory, and d2 page list shows the two seeded starter pages, project-context and system-status." /></p>

=end html

First run: C<d2 init> creates the runtime and reports where it lives, and a fresh install starts with two seeded pages.

=head2 Start Here

New users can follow the guide in this order:

=over 4

=item *

Install the command line tool using L</Installation>.

=item *

Create the initial runtime and open the browser using L</First Run>.

=item *

Add saved pages and actions using L<Working With Pages|Developer::Dashboard::Guide::Pages>.

=item *

Connect checks to prompt and browser status using L<Working With Collectors|Developer::Dashboard::Guide::Collectors>
and L<Prompt Integration|Developer::Dashboard::Guide::Prompt>.

=back

Experienced users can go directly to the reference topics for
L<Environment Customisation|Developer::Dashboard::Guide::EnvFiles>, L<Browser Access Model|Developer::Dashboard::Guide::Access>, L<Docker Compose|Developer::Dashboard::Guide::Docker>,
and L<Skills System|Developer::Dashboard::Guide::Skills>.

=head2 Main Capabilities

=over 4

=item *

B<Browser pages> for links, notes, forms, and reusable actions.

=item *

B<Command line tools> for opening files, navigating to project paths, querying
structured data, managing pages, and running repeatable tasks.

=item *

B<Collectors and prompt status> for scheduled checks whose latest results can
appear in the browser and shell prompt.

=item *

B<Project configuration> for path aliases, command extensions, API settings,
and Docker Compose overlays, with project settings layered over shared settings.

=item *

B<Skills and integrations> for reusable commands, pages, and runtime extensions,
including workspace-aware conversations through supported AI command line tools.

=item *

B<Cross-platform use> with installers and runtime support for macOS, Linux, and
Windows.

=back

=head1 USER GUIDE

=head2 Installation

Bootstrap a blank Alpine, Debian, Ubuntu, Fedora, or macOS machine with:

  curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh

Bootstrap a blank Windows PowerShell host from a checkout or the current shell with:

  powershell -ExecutionPolicy Bypass -File .\install.ps1
  irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex

F<install.sh> and F<install.ps1> are checkout-only bootstrap helpers. They ship
in the source tree and release tarball so operators can run them explicitly
from a checkout, extracted tarball, or streamed bootstrap. CPAN and C<cpanm>
do not install them as global commands.

When the Unix-like installer is streamed through C<sh> without a checkout,
such as C<curl ... | sh>, it uses embedded package manifests and creates a
temporary checkout before installing. This gives the bootstrap the same source
snapshot as the installer rather than relying on an older published release.

On Unix-like systems, the installer uses the package manifest for the host
(Debian-family, Alpine, Fedora, or macOS) to install system prerequisites. It
then prepares a user-local Perl environment, installs Developer Dashboard,
configures shell integration, and runs C<d2 init>.

The installer displays progress and may ask for the operating-system password
when a system package manager requires elevated access. It prepares the
runtime and shell configuration for future sessions; a terminal-backed
installation also activates the new shell setup when possible.

Security and release validation use a hardened Perl baseline: C<5.44>. The
Unix bootstrap accepts an existing host Perl from C<5.38>; when it must build
an isolated fallback, it installs C<perlbrew --notest install perl-5.44.0>.
The dependency set also pins C<HTTP::Tiny> to C<0.096> so the transitive
minimum inherited through Plack cannot resolve to versions with known TLS,
request-validation, or cross-origin redirect credential vulnerabilities. It
requires C<YAML> C<1.30> or newer because lower releases are affected by
CPANSA-YAML-2017-20285.

The Unix-like installer prepares its user-local Perl dependencies before
installing the checkout and initialising the runtime.

On Windows, F<install.ps1> installs Git, Strawberry Perl, and Node.js when
needed, then installs the dashboard and initialises its runtime. It configures
the current user's PowerShell profile to load the generated environment and
shell bootstrap files. Use C<d2 shell ps> to refresh those generated
PowerShell files later.

Future PowerShell sessions do not rely on installer-only helper functions
while loading the generated profile block.

The generated bash, zsh, POSIX sh, and PowerShell bootstraps share the same
tmux prompt behaviour. In a C<d2 workspace> session with
C<DEVELOPER_DASHBOARD_TMUX_STATUS=1>, indicators appear on the first row of the
two-line bottom status block. The second row keeps tmux's session and window
list.

The inline
prompt suppresses indicator fragments with C<d2 ps1 --no-indicators>.

Ordinary tmux sessions keep the normal inline prompt. Developer Dashboard
does not edit the user's tmux config file to provide that behaviour, and it
uses session-local tmux options
instead of changing the whole tmux server. Those dashboard-managed tmux
sessions also refresh the status block at a 15-second cadence instead of a
hot 2-second loop.

When helper staging reruns during upgrades, the managed home runtime also
removes dashboard-owned older flat helper files from
F<~/.developer-dashboard/cli/> so the public command and shell bootstrap
always converge on the current F<~/.developer-dashboard/cli/dd/> helper
generation instead of silently reusing stale wrappers from older releases.

The Windows bootstrap does not try to self-install C<App::cpanminus> while the downloaded
C<cpanm> bootstrap script is still running, which avoids the Windows file
replacement failure that can break streamed C<irm .../install.ps1 | iex>
installs.

The shipped distribution metadata also keeps C<Plack::Test> and
C<Test::Pod> out of the end-user install prerequisite path so blank Windows
hosts do not have to pull the C<Test::SharedFork> dependency chain during the
bootstrap. The Windows bootstrap target stays literal: when
C<DD_INSTALL_CPAN_TARGET> is set, F<install.ps1> passes that exact value
through to C<cpanm --notest> instead of trying to reinterpret it.

When that
override is unset in the streamed C<irm .../install.ps1 | iex> path,
F<install.ps1> clones the current GitHub C<master> checkout into a temporary
local tree and installs that local checkout so the bootstrap installs the same
snapshot that shipped the installer instead of an older CPAN release.

The Windows smoke gate also checks that a new profile-loaded PowerShell
session can resolve C<d2>, print C<d2 version>, run
C<d2 logs>, run C<d2 restart>, and install at least one real
skill after that streamed bootstrap completes.

The generated PowerShell shell
bootstrap now forces UTF-8 console input and output encoding before it returns
the multi-line prompt from C<d2 ps1>, so the prompt keeps the trailing
command marker on the next line and preserves indicator plus branch glyphs
such as heartbeat status and the trailing C<🌿branch> fragment in normal
Windows terminals.

Useful bootstrap examples:

  ./install.sh
  SHELL=/bin/zsh ./install.sh
  DD_INSTALL_CPAN_TARGET=./Developer-Dashboard-X.XX.tar.gz ./install.sh
  curl https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.sh | sh
  powershell -ExecutionPolicy Bypass -File .\install.ps1
  $env:DD_INSTALL_CPAN_TARGET = '.\Developer-Dashboard-X.XX.tar.gz'; irm https://raw.githubusercontent.com/manif3station/developer-dashboard/refs/heads/master/install.ps1 | iex

Install from CPAN with:

  cpanm --no-wget --notest Developer::Dashboard

The CLI renders its usage and help output through C<Pod::Usage> and
C<Pod::Text>. The distribution requires C<Pod::Text> 6.1.1 or later because
older C<podlators> releases are vulnerable to CPU and memory exhaustion when
formatting deeply nested POD (CVE-2026-82560). The minimum is declared in
C<cpanfile>, C<Makefile.PL>, and C<dist.ini>, and regression tests keep the
three dependency sources aligned.

The cross-platform test workflow also declares C<Test::Harness> 3.48 as a
test-only prerequisite. Its C<TAP::Harness::Env> module is needed by nested
Windows test runs and is not guaranteed to be present in Strawberry Perl, so
the Windows job installs and verifies it in the local test environment. This
does not add C<Test::Harness> to end-user runtime installation. The workflow
uses separate full-suite steps: Unix-like runners retain C<prove> in Bash,
while Windows uses PowerShell and invokes C<App::Prove> through the
workflow-selected Perl. This avoids Git Bash selecting or rewriting paths for
a different Perl installation. C<Makefile.PL> always declares
C<Test::Harness> for test runs and declares C<Devel::Cover> only outside
Windows, where its supported test toolchain can install it; Windows runs the
suite without coverage instrumentation.

Or install from a checkout with:

  perl Makefile.PL
  make
  make test
  make install

C<Makefile.PL> uses a project-local C<.perl5> library when it contains
installed modules. Otherwise it checks the user's C<perl5> library under
C<HOME> on Unix or C<USERPROFILE> on Windows. If neither home variable is set,
it safely uses only the project-local candidate and emits no
undefined-variable warning.

=head2 First Run

Initialise the runtime:

  d2 init

Inspect resolved paths:

  d2 paths
  d2 paths -o json
  d2 path resolve bookmarks_root
  d2 path add foobar /tmp/foobar
  d2 path add foobar /tmp/foobar -o json
  d2 path add .
  d2 path add scratch /tmp/scratch --create
  d2 path add scratch /tmp/scratch --create 0777
  d2 path del foobar
  d2 path rm foobar
  d2 files
  d2 files -o json
  d2 file add notes ~/notes.txt
  d2 file add notes ~/notes.txt -o json
  d2 file add scratch /tmp/scratch/notes.txt --create
  d2 file resolve notes
  d2 file del notes
  d2 which jq
  d2 which layered-tool
  d2 which nest.level1.level2.here
  d2 which --edit jq

Custom path aliases are stored in the effective d2 config root so shell
helpers such as C<cdr foobar> and C<which_dir foobar> keep working across
sessions. Installed skills can also provide C<lib/Folder.pm> with path methods:
C<cdr demo.workspace> checks the effective skill C<config/config.json> alias
first, then loads C<Folder.pm> and calls C<Folder-E<gt>workspace> only when no
configured alias exists.

If the module implements C<Folder-E<gt>__list__>, its
list-context alias names are merged into C<d2 paths>, C<d2 path
list>, C<cdr> completion, and C<d2 demo.> shell completion.

Typing a skill name
followed by a dot offers that skill's config aliases and listed module aliases;
only the named skill's module is loaded for this completion. That runtime merge
is read-only; C<d2 path add> continues to write to config, and a config alias overrides a collision
with a module method. When a project-local F<./.developer-dashboard> tree exists, alias
writes go there first; otherwise they go to the home runtime.

Under
C<DD-OOP-LAYERS>, that write stays local to the deepest participating layer:
adding one child-layer alias does not copy inherited parent C<config.json>
domains into the child file.

The child layer keeps only its own new delta and
still inherits the rest from home and parent layers at read time. When an
alias points inside the current home directory, the stored config uses
C<$HOME/...> instead of a hard-coded absolute home path so a shared fallback
runtime remains portable across different developer accounts. Re-adding an
existing alias updates it without error, and deleting a missing alias is also
safe.

For C<d2 paths>, the global alias view and skill-qualified aliases
share one installed-skill configuration inventory. Each participating skill's
layered C<config/config.json> data is read once for that operation, preserving
home-to-project precedence while avoiding a second filesystem scan.

The machine-readable C<d2 paths -o json> route does not load terminal
table-rendering helpers. Human-readable output still loads those helpers on
demand, so C<d2 paths> and C<d2 path list> retain their table
format without paying that import cost when only JSON is requested.

Runtime-layer ownership checks also canonicalise a candidate only once when
testing it against multiple layers. Each root remains freshly canonicalised
and compared at a path-component boundary, preserving symlink-aware security
checks while avoiding repeated candidate resolution.

The aggregate C<d2 paths> inventory shares its runtime-layer candidate
list only for the duration of that one inventory call. This avoids repeating
the same ancestor scan across its permission checks without retaining a stale
layer list for later operations; a subsequent lookup discovers newly created
or removed runtime layers.

C<PathRegistry::runtime_layers> follows the same freshness rule for a retained
registry object: unscoped calls refresh filesystem discovery, while the path
CLI shares a result only within one command. This keeps repeated reads within
one operation bounded while later operations discover newly created or removed
runtime layers.

When resolving path aliases, one grouped inventory is used and only each
skill's layered C<path_aliases> domain is recursively merged. Unrelated config
fields and underscored skill namespaces do not affect the alias result, so
they are omitted without changing skill alias precedence or output.

Developer Dashboard now uses one CLI output contract for operator-facing
built-ins. By default, inventory and mutation commands print a human-readable
summary table. When a script or LLM needs the full raw payload, pass
C<-o json>. Shell-plumbing commands that need one stable direct value such as
C<d2 path resolve>, C<d2 path project-root>, C<cdr>, and
C<which_dir> keep their direct output contracts instead of forcing a summary
table.

C<cdr> now follows a two-stage path flow instead of only jumping to one alias
or one top-level project name. If the first argument resolves as a saved alias
and there are no later arguments, C<cdr alias> still goes straight there.

If
the first argument resolves as a saved alias and more arguments remain,
C<cdr> enters the alias root, then searches every directory under that root
with AND-matched regex keywords taken from the remaining arguments. One match
means C<cd> into that directory; multiple matches mean print the full list and
stay at the alias root.

If the first argument is not a saved alias, C<cdr>
treats every argument as an AND-matched regex search beneath the current
directory. One match means C<cd> there; multiple matches mean print the list
and leave the current directory unchanged.

C<which_dir> follows the same
selection logic but only prints the chosen target or match list instead of
changing directory. Unreadable subdirectories are skipped explicitly during
that search so one protected tree does not abort the whole lookup.

For C<cdr> completion, the first argument lists aliases and direct child
directories only. Each following argument narrows one directory level and
lists that level's direct children; completion never recursively walks
unrelated descendants. An unregistered first argument remains a search term
just like later arguments, narrowing both directory lookup and completion.
This keeps TAB responsive in repositories with large dependency folders.

Both C<cdr> and C<which_dir> therefore use regex narrowing arguments, not
quoted substring tokens.

Examples:

  cdr foobar
  cdr foobar alpha foo bar
  cdr foobar 'alpha-foo$'
  cdr alpha red
  which_dir foobar alpha

Use C<Developer::Dashboard::Folder> for runtime path helpers. It resolves the
same runtime, bookmark, config, and configured alias names exposed by
C<d2 paths>, and therefore backs the same folder-oriented flow that
C<cdr> and C<which_dir> use, including names such as C<docker>, without relying on
unscoped CPAN-global module names.

C<d2 path add .> saves the current working directory under its basename.
C<d2 path add E<lt>nameE<gt> .> uses the current working directory as the
target for an explicit alias. C<d2 path del .> and C<d2 path rm .>
remove the alias that points at the current working directory instead of
treating C<.> as a literal error token.

C<d2 path add E<lt>nameE<gt> E<lt>pathE<gt> -c|--create[=MODE]> (DD-1005)
marks the alias as lazily creatable: the first time C<cdr>, a workspace
route, or any direct Perl caller resolves it and the target directory does
not yet exist, it is created (with parents) before being returned - chmod'd
to the given octal mode (bare, C<--create 0777>, C<--create=0777>, or
C<-c 0777> all work) when one is provided, or left at the implicit
umask-governed default otherwise.

An alias saved without C<-c>/C<--create>
behaves exactly as before this feature existed.

C<d2 file add>
accepts the identical flag, but since a file alias points at a file rather
than a directory, "lazy create" there means only the file's PARENT
directory chain is created - the file itself is left absent for the
caller to write.

Use C<Developer::Dashboard::File> for runtime file helpers. It resolves the
same built-in and config-backed file aliases exposed by C<d2 files> and
C<d2 file list>, supports direct reads and writes through one public
wrapper, and keeps file alias behaviour parallel with the folder/path contract.

It is the file-side twin of the existing Folder contract in the same way that
C<d2 of> and C<d2 open-file> are the file-side twins of
C<cdr> and C<which_dir>.

If you need the whole C<d2 paths> payload in Perl, call
C<Developer::Dashboard::Folder-E<gt>all> or
C<Developer::Dashboard::PathRegistry-E<gt>all_paths> instead of rebuilding the
hash by hand. If you need a fresh path registry object from that public Folder
inventory, call C<Developer::Dashboard::PathRegistry-E<gt>new_from_all_folders>.

Runtime-layer ancestry stops at the configured home or project boundary. Exact
path spellings stop without canonicalisation; symlink-equivalent boundaries
resolve their canonical identity once per walk.

During one C<all_paths> inventory or path CLI operation, ancestor runtime
layers are discovered once and reused by path resolution and permission checks;
the result is discarded at the operation boundary so later operations see
runtime-layer creation and removal. If you need a collector store from the same Folder-derived runtime roots, call
C<Developer::Dashboard::Collector-E<gt>new_from_all_folders>.

If you need the whole C<d2 files> payload in Perl, call
C<Developer::Dashboard::File-E<gt>all> or
C<Developer::Dashboard::FileRegistry-E<gt>all_files> instead of rebuilding the
hash by hand.

File aliases follow the same effective-config write rules as path aliases. C<d2 file add E<lt>nameE<gt> E<lt>pathE<gt>> writes to the deepest
participating config layer, keeps C<$HOME/...> storage portable when the
target lives under the current home directory, updates existing aliases
idempotently, and lets C<d2 file resolve E<lt>nameE<gt>>,
C<d2 of E<lt>nameE<gt>>, or
C<Developer::Dashboard::File-E<gt>resolve($name)> read that alias back later.

When the alias name is a valid Perl method token,
C<Developer::Dashboard::File-E<gt>$name()> also works directly.

When the alias
is numeric such as C<123>, use a scalar method name like
C<my $name = 123; Developer::Dashboard::File-E<gt>$name()> because bare
C<-E<gt>123> is not valid Perl syntax. C<d2 files> prints the full
built-in plus configured file inventory as a table by default, while
C<d2 file list> prints only the named configured file aliases.

Use
C<-o json> with either command when you need the full raw payload.

C<d2 of> and C<d2 open-file> now treat configured file aliases
as direct file targets before they fall back to Perl-module, Java-class, or
regex search behaviour. If the first token resolves as a saved path alias and
the remaining tokens join into one existing relative file path inside that
aliased directory, C<d2 of E<lt>path-aliasE<gt> E<lt>relative-fileE<gt>>
opens that exact file instead of treating the remaining tokens as regex
patterns.

That means flows such as
C<d2 file add 123 /tmp/123.txt> followed by C<d2 of 123>, or
C<d2 path add foobar .> followed by C<d2 of foobar 456.txt>, now
resolve the exact configured or scoped file target directly.

The hashed C<state_root>, C<collectors_root>, C<indicators_root>, and
C<sessions_root> paths live under the shared temp state tree, not inside the
layered runtime config tree. If a reboot or temp cleanup removes one of those
hashed state roots, the path registry recreates them automatically the next
time dashboard code resolves them.

Its F<runtime.json> metadata is rewritten
only when missing, stale, or not owner-only; an unchanged owner-owned regular
file is left untouched, and a metadata symlink is refused.

For each path-registry instance, the account name used in the state-root path
is reused while the relevant environment values stay unchanged; changes to
those values are detected and resolved again.

Use C<d2 which E<lt>targetE<gt>> to inspect what C<d2> would
execute before you run it. The command prints one
C<COMMAND /full/path> line for the resolved file and then one
C<HOOK /full/path> line for each participating hook in runtime execution
order.

That works for built-in helpers such as C<jq>, layered custom commands
such as C<layered-tool>, single-level skill commands such as
C<example-skill.somecmd>, and multi-level nested skill commands such as
C<nest.level1.level2.here>.

If you add C<--edit>, C<d2 which> skips the
inspection output and re-enters C<d2 open-file> with the resolved
command file path so the normal editor-selection behaviour is reused.

Render shell bootstrap for bash, zsh, POSIX sh, or PowerShell:

  d2 shell bash
  d2 shell zsh
  d2 shell sh
  d2 shell ps

The generated zsh bootstrap now loads C<compinit> before any C<compdef>
registration, so a fresh macOS zsh shell can evaluate it without raising
C<command not found: compdef>.

Audit runtime permissions:

  d2 doctor
  d2 doctor --fix

The doctor command also checks staged helper drift under
F<~/.developer-dashboard/cli/dd/> and repairs dashboard-managed helper content
with C<--fix> when the installed helper assets are current. On Debian-family
bash hosts it also repairs dashboard-managed shell bootstrap lines that were
previously appended after the non-interactive C<return> guard in
F<~/.bashrc>.

Resolve or open files from the CLI:

  d2 of --print My::Module
  d2 open-file --print com.example.App
  d2 open-file --print javax.jws.WebService
  d2 of --print notes
  d2 of --print . 'Ok\.js$'
  d2 of --print foobar 456.txt
  d2 open-file --print path/to/file.txt
  d2 open-file --print bookmarks index

Query structured files from the CLI:

  printf '{"alpha":{"beta":2}}' | d2 jq alpha.beta
  printf 'alpha:\n  beta: 3\n' | d2 yq alpha.beta
  printf '[alpha]\nbeta = 4\n' | d2 tomq alpha.beta
  printf 'alpha.beta=5\n' | d2 propq alpha.beta
  d2 jq file.json '$d'

Start the local app:

  d2 serve

Open the root path with no bookmark path to get the free-form bookmark editor directly. The browser now splits bookmark sections into separate editor blocks instead of making you manage one long source textarea by hand, but it still saves the same on-disk bookmark file format behind the scenes.

If you start the web service with C<d2 serve --no-editor> or C<d2 serve --no-endit>, the browser stays read-only instead and direct editor/source routes are blocked.

If you start it with C<d2 serve --no-indicators> or C<d2 serve --no-indicator>, the right-top browser chrome is cleared while normal page rendering still works.

Stop the local app and collector loops:

  d2 stop

Interactive terminal runs now print a task board on C<stderr> first, then
mark each stop step as it finishes so the command does not appear hung while
the runtime waits for managed shutdown.

Restart the local app and configured collector loops:

  d2 restart

Interactive restarts print a task board on C<stderr>. The active step is
highlighted, and completed or failed steps receive a status marker. The final
JSON result remains on C<stdout>.

Stop and restart use numeric POSIX signals. This supports minimal Alpine and
iSH Perl builds that do not accept signal names such as C<TERM>.

Create a helper login user:

  d2 auth add-user <username> <password>

Remove a helper login user:

  d2 auth remove-user helper

Helper sessions show a Logout link in the page chrome. Logging out removes both
the helper session and that helper account. Helper page views also show the
helper username in the top-right chrome instead of the local system account.
Exact-loopback admin requests do not show a Logout link.

=head1 SECURITY

Security-sensitive changes require the OWASP ASVS 5.0 review and a cross-check against the OWASP Top 10, alongside repository security checks.

=head1 SEE ALSO

The deep topics live in their own guides:

=over 4

=item * L<Developer::Dashboard::Guide::Pages> - creating and working with saved pages

=item * L<Developer::Dashboard::Guide::Collectors> - working with collectors

=item * L<Developer::Dashboard::Guide::WebSocket> - live streams over WebSocket

=item * L<Developer::Dashboard::Guide::Docker> - Docker Compose workflows

=item * L<Developer::Dashboard::Guide::Prompt> - prompt integration

=item * L<Developer::Dashboard::Guide::Access> - browser access model and API keys

=item * L<Developer::Dashboard::Guide::Runtime> - runtime lifecycle and state updates

=item * L<Developer::Dashboard::Guide::Skills> - the skills system

=item * L<Developer::Dashboard::Guide::Features> - feature reference

=item * L<Developer::Dashboard::Guide::EnvFiles> - layered environment files and variables

=item * L<Developer::Dashboard::Guide::Namespacing> - module namespacing and built-in command help

=item * L<Developer::Dashboard::Guide::FAQ> - frequently asked questions

=item * L<Developer::Dashboard::Guide::Embedding> - embedding in Perl code

=item * L<Developer::Dashboard::Guide::Maintainer> - maintainer guide

=back

=head1 AUTHOR

Developer Dashboard Contributors

=head1 LICENCE

This library is free software; you can redistribute it and/or modify it under
the terms of the MIT licence. The repository root C<LICENSE> file carries the
canonical MIT text used for repository metadata, GitHub licence detection, and
distribution packaging.

Like most widely used open-source licences, those licence texts include strong
disclaimers. In practical terms the software is provided C<"as is">, no
warranty is given, and the authors are not accepting liability for damages
caused by somebody using the free software wrongly or suffering a problem on
their own side. That licence disclaimer is the main baseline protection for
normal open-source distribution, although it is not unlimited and local law
can still matter.

=cut
