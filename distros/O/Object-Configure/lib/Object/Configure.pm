package Object::Configure;

use strict;
use warnings;
use autodie qw(:all);

use Carp;
use Config::Abstraction 0.38;
use Cwd ();
use Digest::SHA ();
use File::Spec;
use Log::Abstraction 0.41;
use mro;
use Params::Get 0.13;
use Readonly;
use Return::Set;
use List::Util   qw(any first);
use Scalar::Util qw(blessed reftype weaken);
use Time::HiRes  qw(time);
use File::stat;
use POSIX qw(WNOHANG);
use Storable ();

# Avoid magic literals scattered across hot paths and signal handlers.
# Centralising here makes global search-replace safe and self-documents intent.
Readonly my $OS_WINDOWS      => 'MSWin32';
Readonly my $LOGGER_NULL     => 'NULL';
Readonly my $SIG_DEFAULT     => 'DEFAULT';
Readonly my $SIG_IGNORE      => 'IGNORE';
Readonly my $POLL_SLEEP      => 0.1;   # seconds between waitpid polls in disable_hot_reload
Readonly my $KILL_TIMEOUT    => 5;     # seconds before SIGKILL escalation after SIGTERM
Readonly my $DEFAULT_INTERVAL => 10;   # default hot-reload poll interval in seconds

# register_object() drops dead weak references from a class's registry list
# whenever the list reaches this size, or twice its size after the last
# clean-up, whichever is larger: amortised O(1) per registration, and the
# list never holds more than twice the live objects (plus this floor).
Readonly my $REGISTRY_PRUNE_MIN => 64;

# Cache entries carry this format number; an entry with any other is ignored,
# so a persistent cache filled by an older release cannot be misread.
Readonly my $CACHE_FORMAT => 1;

# Environment variables, besides the section's own prefix, that can change
# what Config::Abstraction reads for a config file: the environment name
# (selects base.ENV.* / local.ENV.*), the encryption key, and the variables
# its default search directories and script-name lookups are built from.
Readonly my @CACHE_ENV_VARS => qw(
	PLACK_ENV NODE_ENV ENCRYPTION_KEY ENCRYPTION_KEY_FILE
	HOME DOCUMENT_ROOT CONFIG_DIR SCRIPT_NAME
);

# Largest config file, in bytes, that will be read.  Real config files are a
# few hundred bytes; 8K is generous, and 16K leaves headroom.  A bigger file is
# almost certainly a mistake (a log or data file named by accident) or an
# attempt to make every load and every hot reload parse a huge document.
Readonly my $MAX_CONFIG_FILE_SIZE => 16 * 1024;

# Matches any path segment that is exactly ".." (anchored start, slash, or end).
# Catches: ../foo  foo/../bar  foo/..  and leading ../
# Used through _is_path_traversal() so every guard stays in sync.
Readonly my $RE_PATH_TRAVERSAL => qr{(?:\A|/)\.\.(?:/|\z)};

# Windows also accepts \ as a separator, and strips trailing dots and spaces
# from every path component, so "...", ".. " and ". .." all open "..".  Any
# component made only of dots and spaces that holds two or more dots is
# therefore a way up the tree there.  (On Unix those are ordinary names.)
Readonly my $RE_PATH_TRAVERSAL_WIN32 => qr{(?:\A|[/\\])(?=[. ]*\.[. ]*\.)[. ]+(?:[/\\]|\z)};

# Extensions tried, in order, when looking for an ancestor's config file.
# The primary file's own extension is always tried first (see _config_candidates).
Readonly my @CONFIG_EXTENSIONS => qw(.conf .yml .yaml .json);

# File::stat fields compared by the watcher.  mtime alone misses a file that is
# replaced by an older copy (cp -p, rsync -t, a VCS checkout) and an edit made
# within the same second; size and inode catch most of those cases.
Readonly my @WATCHED_STAT_FIELDS => qw(mtime size ino);

# Global registry - intentionally package-level so that the END block and
# signal handlers installed in one call site share state with all others.
# This is a deliberate singleton design; see LIMITATIONS for the trade-offs.
our %_object_registry   = ();
our %_config_watchers   = ();
our %_config_file_stats = ();
our %_registry_prune_at = ();  # class => list size that triggers the next clean-up

# Memoization caches - keyed by inputs; valid for the process lifetime because
# Perl @ISA hierarchies and filesystem layouts are stable after module load.
# Both caches include undef sentinels (use exists, not defined, to check hits).
our %_chain_cache = ();  # class         => [UNIVERSAL, ..., Class] (base-first)
our %_find_cache  = ();  # "\0"-joined key => file path or undef

# Saved before we install our SIGUSR1 handler so we can chain and restore it.
our $_original_usr1_handler;

# While our SIGUSR1 handler is installed, this holds an
# Object::Configure::_Usr1Chain guard.  Releasing it (at END, or by
# restore_signal_handlers) runs its DESTROY, which puts the previous handler
# back if ours is still the live one.
our $_usr1_guard;

# Config::Abstraction objects kept between hot reloads, one per loaded file
# and section ("FILE\0SECTION" => object).  Filled and pruned only by
# reload_config(), so it holds parsers for files that registered objects use,
# and nothing for programs that never reload.
our %_config_sources = ();

# Config::Abstraction gained reload() in 0.44.  With an older one, each
# reload builds a new parser instead.  A package variable (not Readonly) so
# tests can exercise the fallback on a newer Config::Abstraction.
our $_config_abstraction_can_reload = Config::Abstraction->can('reload') ? 1 : 0;

=head1 NAME

Object::Configure - Runtime Configuration for an Object

=head1 VERSION

0.28

=cut

our $VERSION = '0.28';

=head1 DESCRIPTION

C<Object::Configure> lets the users of your Perl classes change how an object
behaves by editing a settings file or setting an environment variable,
without changing any code.  It also gives every object a logger.

It is a thin layer on top of two other modules: L<Config::Abstraction>, which
reads settings files and environment variables, and L<Log::Abstraction>,
which writes log messages.

You call C<configure($class, \%params)> at the start of your class's C<new()>
method.  It:

=over 4

=item 1. Finds the settings file for your class, and for every class your
class inherits from (its parent classes, through C<@ISA>).

=item 2. Merges those files, then applies any environment variables named
C<ClassName__key>.

=item 3. Creates a L<Log::Abstraction> logger and puts it in the C<logger> key.

=item 4. Returns a hash reference.  You pass it to C<bless> to make your object.

=back

The module can also do I<hot reload>: a background process watches the
settings files, and when one changes, every registered object is updated
while the program keeps running.

B<Hot reload is not supported on Windows> (Windows has no C<SIGUSR1> signal).

=head2 Words used in this document

=over 4

=item * B<class> -- a Perl package that makes objects, such as C<My::Module>.

=item * B<config file> (configuration file, settings file) -- a text file,
usually YAML, that holds settings.  For example C<timeout: 30>.

=item * B<section> -- the part of a config file that belongs to one class.
Its name is the class name with C<::> replaced by C<__>
(C<My::Module> becomes C<My__Module>).

=item * B<merge> -- combine two sets of settings into one.  When both have
the same key, the one with higher priority wins.  See
L</Configuration resolution order>.

=item * B<ancestor> -- a parent class, or a parent of a parent, and so on.
C<UNIVERSAL> is the ancestor of every Perl class.

=item * B<environment variable> -- a named value set outside the program,
for example with C<export NAME=value> in a Unix shell.

=item * B<logger> -- an object with methods such as C<info()>, C<warn()> and
C<error()> that records messages.

=item * B<signal> -- a short message the operating system delivers to a
running program.  C<SIGUSR1> is a signal with no fixed meaning; programs may
use it for anything.  This module uses it to mean "reload your settings".

=item * B<signal handler> -- the code Perl runs when a signal arrives.  It is
stored in C<$SIG{USR1}>.

=item * B<watcher> -- a small background process, started by
C<enable_hot_reload()>, that checks the config files and sends C<SIGUSR1>
when one changes.

=item * B<registry> -- the list of objects that hot reload updates.  An
object is added with C<register_object()>.

=item * B<weak reference> -- a reference that does not keep an object
alive.  The registry uses them, so registering an object never stops it
from being freed.

=item * B<cache> -- an object that remembers results so that they do not
have to be worked out again.  See L</Caching parsed config files>.

=back

=head2 Before you start

=over 4

=item * Perl 5.16 or later.

=item * A parser for each config file format you use.  For YAML (C<.yml>,
C<.yaml>) install L<YAML::XS>.  Without the right parser, a file is skipped
with a warning.

=item * For hot reload: a Unix-like system (Linux, macOS, the BSDs).

=item * For the optional cache: a cache module such as L<CHI>.

=back

All functions are called with their full name, for example
C<Object::Configure::configure(...)>.  The module exports nothing.

=head1 SYNOPSIS

=head2 Example 1: Add configurable logging to your own class

    package My::Module;
    use Object::Configure;

    sub new {
        my ($class, %args) = @_;

        # configure() reads config files + env vars, sets up a logger,
        # and returns a hashref ready to bless.
        my $params = Object::Configure::configure($class, \%args);

        return bless $params, $class;
    }

    sub do_work {
        my $self = shift;
        $self->{logger}->info('Starting do_work');
        # ...
    }

    # Usage -- reads /etc/myapp/my-module.yml (and any ancestor files beside it):
    my $obj = My::Module->new(config_file => '/etc/myapp/my-module.yml');
    $obj->do_work;

=head2 Example 2: Configure a third-party class you cannot modify

    use Object::Configure;

    # Wrap LWP::UserAgent so it reads its settings from a YAML file.
    my $ua = Object::Configure::instantiate(
        class       => 'LWP::UserAgent',
        config_file => '/etc/myapp/lwp.yml',
        timeout     => 30,      # fallback if the file has no timeout key
    );

    $ua->get('https://example.com');

=head2 Example 3: Multi-level inheritance -- config files merge automatically

    # ~/.conf/my-base-class.yml
    # My__Base__Class:
    #   timeout: 30
    #   retries: 3

    # ~/.conf/my-child-class.yml
    # My__Child__Class:
    #   timeout: 60   # overrides base; retries:3 is inherited

    package My::Child::Class;
    our @ISA = ('My::Base::Class');
    use Object::Configure;

    sub new {
        my ($class, %args) = @_;
        # Walks @ISA, merges base config then child config.
        # Result: timeout=60, retries=3
        my $params = Object::Configure::configure($class, \%args);
        return bless $params, $class;
    }

=head2 Example 4: Hot reload -- objects update when the config file changes

    package My::Service;
    use Object::Configure;

    sub new {
        my ($class, %args) = @_;
        my $params = Object::Configure::configure($class, \%args);
        my $self   = bless $params, $class;

        # Register so reload_config() updates $self in-place on file change.
        Object::Configure::register_object($class, $self)
            if $params->{_config_file};

        return $self;
    }

    package main;

    my $svc = My::Service->new(config_file => '/etc/myapp/service.yml');

    # Fork a background watcher; it sends SIGUSR1 when the file changes.
    Object::Configure::enable_hot_reload(
        interval => 5,
        callback => sub { print "Config reloaded at ", scalar localtime, "\n" },
    );

    while (1) { sleep 1 }          # event loop

    Object::Configure::disable_hot_reload();    # clean shutdown

=head2 Example 5: Override settings with environment variables (no file needed)

    # Shell:
    #   export My__Worker__log_level=debug
    #   export My__Worker__timeout=120

    package My::Worker;
    use Object::Configure;

    sub new {
        my ($class, %args) = @_;
        # configure() picks up My__Worker__* env vars automatically.
        my $params = Object::Configure::configure($class, \%args);
        return bless $params, $class;
    }

    my $obj = My::Worker->new;
    # $obj->{log_level} eq 'debug'   $obj->{timeout} == 120

=head2 Example 6: Make constructors faster with a cache

    use CHI;
    use Object::Configure;

    # One cache for the whole program.  Each config file is then parsed
    # once, not once per object, until it (or the environment) changes.
    our $cache = CHI->new(driver => 'Memory', global => 1);

    package My::Request;

    sub new {
        my ($class, %args) = @_;
        my $params = Object::Configure::configure($class, {
            %args,
            config_file => '/etc/myapp/my-request.yml',
            cache       => $cache,
        });
        return bless $params, $class;
    }

=head2 Example 7: Capture log messages in a test

    use Test::More;

    my @log;
    my $obj = My::Module->new(logger => \@log);    # messages go into @log

    $obj->do_work;
    ok(scalar(@log), 'do_work logged something');

    # Or turn logging off completely:
    my $quiet = My::Module->new(logger => 'NULL');

=head2 Example 8: Keep your own SIGUSR1 handler working

    # Install your handler first ...
    $SIG{USR1} = sub { print "USR1 received\n" };

    # ... then register objects (My::Service from Example 4 calls
    # register_object()).  Object::Configure installs its own handler,
    # which reloads the objects and then calls yours.
    my $svc = My::Service->new(config_file => '/etc/myapp/service.yml');

    # When the program ends, your handler is put back in $SIG{USR1}.

=head1 CONFIGURATION

=head2 Config file naming

The config file name is derived from the class name by lowercasing it and replacing
C<::> with hyphens (C<->):

    My::Parent::Class  =>  my-parent-class.yml

The file is searched for in the directory of the C<config_file> argument, then in
any directories listed in C<config_dirs>.

=head2 Config file size limit

Config files must be small.  Any config file larger than 16K (16384 bytes)
is refused before it is parsed: C<configure()> croaks, and a hot reload
warns and keeps the object's current settings.  This applies to every file
that would be read, including ancestor class files and C<universal.yml>.

=head2 Caching parsed config files

Every C<configure()> call normally parses every config file again: with a
two-level hierarchy that is most of the time a constructor takes.  Pass a
cache object to skip the parse when nothing has changed:

    use CHI;
    my $cache = CHI->new(driver => 'Memory', global => 1);

    my $params = Object::Configure::configure($class, {
        config_file => 'my-app.yml',
        cache       => $cache,
    });

Any object with C<get($key)> and C<set($key, $value)> will do (L<CHI>,
L<Cache::Cache>, L<Cache::Memcached>, or your own).  What is cached is the
settings read from each file for each class, as plain data; the key covers
everything that can change them:

=over 4

=item * the file itself (device, inode, size and modification time, to
sub-second precision where the filesystem keeps it);

=item * every other file Config::Abstraction read for it (C<base.*>,
C<local.*> and the like), which is checked again on every hit
(Config::Abstraction 0.44 or later; with an older one only the file itself);

=item * the class's C<CLASS__*> environment variables (matched in any case,
as Config::Abstraction reads them), the environment name
(C<CLASS__ENV>, C<PLACK_ENV>, C<NODE_ENV>), the encryption key settings,
C<HOME>, C<DOCUMENT_ROOT>, C<CONFIG_DIR> and C<SCRIPT_NAME>;

=item * C<--CLASS__key=value> arguments in C<@ARGV>, the current directory,
C<$0>, and the versions of Object::Configure and Config::Abstraction.

=back

So an edited file, or a changed environment variable, is simply a cache miss.
Each entry is used through a private copy, so caches that return references
(such as CHI's C<RawMemory> driver) cannot be corrupted through an object.
The cache is only consulted for config files: the environment-only path, and
hot reload (which must re-read), do not use it.  If the cache dies, a warning
is given and the file is parsed normally.

Things the key cannot see, and which therefore need the cache's own expiry
(for example C<CHI-E<gt>new(..., expires_in =E<gt> '10 min')>) if they matter
to you:

=over 4

=item * a config file that did not exist when the entry was cached and has
appeared since (such as a new C<local.yaml>);

=item * a new encryption key given in the same key file with the same size
and timestamp.

=back

B<Security:> the cached settings are the decrypted values.  If your config
files hold encrypted secrets, use a cache only your program can read (an
in-memory one), not a shared or file-based one.

=head2 Section key naming inside the config file

Inside the YAML (or JSON or conf) file, the section key uses double underscores in
place of C<::>:

    # my-parent-class.yml
    ---
    My__Parent__Class:
      timeout: 30
      retries: 3

=head2 Configuration resolution order

The following sources are merged from I<lowest> to I<highest> priority.  A value
from a higher-priority source always wins over a lower-priority one.

=over 4

=item 1. B<Caller-supplied params> -- the hashref you pass to C<configure()>.  Despite
the name "defaults", these are the I<lowest> priority and are overridden by everything
else.

=item 2. B<UNIVERSAL section> -- the C<UNIVERSAL:> block in C<universal.yml> (or
C<universal.conf>, C<universal.json>) in your config directories, if the file exists.

=item 3. B<Ancestor class config files> -- walked base-first through C<@ISA> using
the class's Method Resolution Order (MRO).

=item 4. B<Primary config file> -- the file named by the C<config_file> argument.

=item 5. B<Environment variables> -- named C<ClassName__key=value>, where C<::> in
the class name is replaced by C<__>.  These are the I<highest> priority.

=back

=head2 UNIVERSAL configuration

If you create C<universal.yml> in your config directory with a C<UNIVERSAL:> section,
those settings apply to every class that uses C<Object::Configure> unless a
more-specific source overrides them:

    # ~/.conf/universal.yml
    ---
    UNIVERSAL:
      timeout: 30
      logger:
        level: warning

=head2 Logging

C<configure()> always sets C<$params-E<gt>{logger}> to a L<Log::Abstraction>
instance.  You can control it by passing a C<logger> key:

    # Arrayref: messages are captured into @log (protected from merge override)
    configure($class, { logger => \@log });

    # Hashref: options forwarded to Log::Abstraction::new()
    configure($class, { logger => { level => 'debug', file => '/var/log/app.log' } });

    # String 'NULL': disables all logging
    configure($class, { logger => 'NULL' });

    # Existing Log::Abstraction object: used as-is
    configure($class, { logger => $my_logger });

B<Note:> a concrete logger -- C<'NULL'>, an arrayref, a logger object or a
coderef -- is set aside before the config merge and always wins.  A hashref is
treated as options and merges like any other config, so a C<logger:> section
in a config file overrides individual keys.  See L</COMMON PITFALLS>.

=head2 Environment variable format

Environment variable names are constructed as:

    ClassName__key

where C<::> in the class name is replaced by two underscores.

    export My__Module__timeout=60
    export My__Module__logger__level=debug

=head1 HOT RELOAD

Hot reload lets you edit a config file and have all live objects update themselves
without restarting the program.

=head2 How it works

=over 4

=item 1. Your constructor calls C<register_object($class, $self)> to opt in.

=item 2. Your main program calls C<enable_hot_reload()> to fork a background watcher.

=item 3. The watcher polls config files every C<interval> seconds and sends
C<SIGUSR1> to the parent when it detects a change.

=item 4. The C<SIGUSR1> handler calls C<reload_config()>, which re-reads files and
updates every registered object in-place.

=item 5. Your main program calls C<disable_hot_reload()> on shutdown.

=back

Steps 1 and 2 may happen in either order: C<enable_hot_reload()> installs
the C<SIGUSR1> handler itself if no object has been registered yet.  (Before
version 0.27, starting the watcher first meant the first config edit ended
the program, because nothing handled the signal.)

=head2 Sharing SIGUSR1 with other code (daisy chaining)

Object::Configure does not take C<SIGUSR1> away from code that already uses it.
When the first object is registered, whatever C<$SIG{USR1}> holds is saved and
Object::Configure's handler is installed in its place.  On every signal, that
handler:

=over 4

=item 1. reloads the registered objects, then runs the C<enable_hot_reload()>
callback, if any (a failure in either is reported with C<carp>, never thrown);

=item 2. calls the saved handler with the same arguments Perl passed (the
signal name), before returning.

=back

The saved handler may be a coderef or a sub I<name>, as C<%SIG> allows
(C<'My::Pkg::on_usr1'>, or C<'on_usr1'>, which means C<main::on_usr1>).
C<DEFAULT> and C<IGNORE> need no call.  Anything the saved handler throws
propagates as it would have without Object::Configure.

When the program ends, the previous handler is put back (in the C<DESTROY>
of a small guard object that lives exactly as long as the installation).
This is only done if Object::Configure's handler is still the one in
C<$SIG{USR1}>: if other code installed its own handler afterwards, that one
is left in place, and if it chains to ours the signal still reaches the
original handler.  Call C<restore_signal_handlers()> to put the saved handler
back immediately and unconditionally.

Private keys (those whose names start with C<_>) are never overwritten during
reload, so internal bookkeeping is safe.

B<Hot reload is not supported on Windows.>

=head1 COMMON PITFALLS

=head2 Nested settings are merged; lists are replaced

When two sources set the same key, what happens depends on the value:

=over 4

=item * B<Two hashes> (nested settings) are merged key by key, at every level.

=item * B<Anything else> -- a string, a number, a list (array) or C<undef> --
replaces the lower-priority value completely.  Lists are never joined.

=back

    # Passed by the caller:        # In the config file:
    #   nested => { b => 2 }       #   nested:
    #   list   => [9, 9, 9]        #     a: 1
    #                              #   list: [1, 2]
    #
    # Result:
    #   nested => { a => 1, b => 2 }    (merged)
    #   list   => [1, 2]                (replaced, not [9, 9, 9, 1, 2])

=head2 undef is a value, not "no value"

An empty value in a config file (C<key: ~> or C<key:> in YAML, C<null> in
JSON) sets the key to C<undef>, and C<undef> replaces whatever a
lower-priority source gave, including the caller's value.  To keep the
lower-priority value, leave the key out of the file completely.

Passing C<undef> as the whole second argument is fine: it is treated like
C<{}>.

=head2 The section name must match the class exactly

Inside a config file, settings must be under a section named after the
class, with C<__> in place of C<::> (C<My__Module:>, not C<My::Module:>).
With any other name there is B<no warning>: the class's settings are simply
not applied, and the whole section may appear on the object as a single
key with the section's name.

=head2 Do not set $SIG{USR1} to 'DEFAULT' while hot reload is running

While the watcher runs, it sends C<SIGUSR1> whenever a config file changes.
Object::Configure's handler deals with it, but if other code later sets
C<$SIG{USR1} = 'DEFAULT'>, the next signal B<ends the program>, because that
is Perl's default action for C<SIGUSR1>.  To turn hot reload off, call
C<restore_signal_handlers()> or C<disable_hot_reload()> instead: they stop
the watcher.

=head2 A hashref logger is merged; any other logger always wins

A concrete logger choice cannot be merged with config, so it is kept exactly as
given, whatever C<universal.yml> or a site-local file (such as
C<~/.conf/local.yaml>) says:

    # Kept as given -- never overridden by config files
    configure($class, { logger => 'NULL' });
    configure($class, { logger => \@captured });
    configure($class, { logger => $existing_obj });

A hashref is options for L<Log::Abstraction> and follows the normal precedence
rules: a C<logger:> section in a config file overrides the keys you pass.

    # level may be replaced by a logger: section in a config file
    configure($class, { logger => { level => 'debug' } });

Before 0.27 only arrayrefs were protected, so a site file could silently replace
an explicit C<'NULL'>.

=head2 Caller-supplied keys are the LOWEST priority

Despite being called "defaults", keys you pass directly to C<configure()> are
overridden by config files and environment variables:

    # My__Module__timeout=60 is set in the shell.
    # $params->{timeout} will be 60, not 30.
    configure('My::Module', { timeout => 30 });

Use caller-supplied keys only as a last-resort fallback.

=head2 register_object() pushes; it does not replace

Calling C<register_object()> twice for the same class registers B<two> entries.
Both objects receive updates on every reload.  The second call does not remove the
first.

    Object::Configure::register_object('My::Class', $obj_a);
    Object::Configure::register_object('My::Class', $obj_b);
    # reload_config() now updates BOTH $obj_a and $obj_b

=head2 Private keys are never updated on hot reload

Any key whose name begins with C<_> is skipped during C<reload_config()>.
A config key named C<_my_setting> in your YAML file will be ignored at reload time.

=head2 The 'class' key appears on objects created by instantiate()

C<instantiate()> intentionally leaves the C<class> key in the hashref passed to
C<$class-E<gt>new()> as a debugging aid.  Your object will have a C<class>
attribute set to the class name:

    my $obj = Object::Configure::instantiate(class => 'My::Thing', ...);
    print $obj->{class};    # prints 'My::Thing'

=head2 Memoization caches are not invalidated during a run

C<_get_inheritance_chain()> and C<_find_class_config_file()> cache their results
for the lifetime of the process.  If you alter C<@ISA> or add config files after
the first C<configure()> call for a given class, the cache returns stale results.

=head2 disable_hot_reload() blocks for up to five seconds

It waits for the watcher process to exit (SIGTERM first, then SIGKILL).  Do not
call it from inside a signal handler or a timing-sensitive loop.

=head2 config_file must be developer-controlled

The C<config_file> path is validated against directory traversal (C<../>) but is
not otherwise restricted.  On Windows, C<\> also counts as a separator, and any
path component made only of dots and spaces with two or more dots (C<...>,
C<.. >) is refused too, because Windows strips trailing dots and spaces and
would open C<..>.  It must always be a developer-supplied path, never raw
user input.

=head2 The cache cannot see brand-new files

With the C<cache> argument, a cached result is checked against every file
that was read to make it.  A file that did not exist then, and has been
created since (such as a new C<local.yaml>), is not noticed until the entry
expires.  Give the cache an expiry time if this matters.  See
L</Caching parsed config files>.

=head1 ENCODING

Which text can contain non-ASCII characters (accented letters, other
scripts, emoji), and in what form you get it back:

=over 4

=item * B<Values in YAML and JSON config files> -- full UTF-8 is supported,
including emoji.  Save the file as UTF-8.  The values you get back are Perl
I<character> strings: C<length()> counts characters, not bytes.  Other
formats depend on the parser L<Config::Abstraction> uses for them.

=item * B<Values in environment variables> -- any bytes are accepted, but
they are B<not decoded>.  You get the raw bytes, so C<"caf\x{e9}"> set as
UTF-8 arrives as 5 bytes, not 4 characters.  Decode them yourself if you
need characters:

    use Encode qw(decode);
    my $name = decode('UTF-8', $obj->{name});

=item * B<Class names> -- ASCII only: letters, digits and C<_>, separated by
C<::>, and each part must start with a letter or C<_>.  Anything else is
refused with an error.  Environment variable names are built from the class
name, so they are ASCII too.

=item * B<Config file paths> (C<config_file>, C<config_dirs>) -- passed to
the operating system unchanged, as bytes.  On Unix, non-ASCII names work if
you pass them encoded the same way the file system stores them (usually
UTF-8).  On Windows, use ASCII paths.

=item * B<Keys> (setting names) -- use ASCII.  Environment variables can
only set ASCII keys, and hot reload compares keys exactly.

=item * B<Log messages> -- passed to L<Log::Abstraction> unchanged; see its
documentation for how it writes them.

=back

=head1 SUBROUTINES/METHODS

No public routine changes the caller's C<$@>, C<$!>, C<$?> or C<$_>, or
disturbs a pending C<alarm()>.  (C<$?> matters at program end, when it is
the exit status: stopping the watcher must not change it.)  This matters because C<reload_config()> runs from a
C<SIGUSR1> handler, at whatever point the program happened to be.

=head2 configure($class, \%params)

Merge configuration for C<$class> from all available sources and return a hashref
ready to pass to C<bless>.  This is the core function; call it at the start of your
C<new()> method.

=head3 Arguments

=over 4

=item * C<$class> (Required, string)

The fully-qualified Perl class name to configure (e.g., C<'My::Module'>).  Must
start with a letter or underscore; each C<::>-separated component must also start
with a letter or underscore.  Digits, newlines, and shell metacharacters are rejected.

=item * C<$params> (Optional, hash reference; C<undef> means C<{}>)

Your own values for the object's settings, plus the special keys listed in
L</Keys of $params>.  Your values have the I<lowest> priority: config files
and environment variables override them.  The hash you pass is copied, never
changed.

=back

=head3 Keys of $params

Any key may be used.  These keys have a special meaning:

=over 4

=item * C<config_file> (string, optional) -- path to the primary YAML/JSON/conf file.

=item * C<config_dirs> (arrayref of strings, optional) -- additional directories to
search when C<config_file> is a bare filename with no directory component.  A
directory that cannot be searched is skipped.  An empty list counts as none.

=item * C<logger> (various, optional) -- see L</Logging>.

=item * C<carp_on_warn> (boolean, optional, default 0) -- if true, the logger uses
C<Carp::carp> instead of C<warn>.

=item * C<croak_on_error> (boolean, optional) -- passed to L<Log::Abstraction> when
set, so that C<$logger-E<gt>error()> croaks.  When absent, Log::Abstraction's own
default applies (C<error()> does not croak).  Ignored when you pass a ready-made
logger object.

=item * C<cache> (object, optional) -- a cache for parsed config files, such as
a L<CHI> object.  It must provide C<get($key)> and C<set($key, $value)>.  See
L</Caching parsed config files>.  Like any object argument it is also left in
the returned hash, so it reaches the object's constructor too.

=back

Code references and objects you pass (other than C<logger>) are never read
as settings: they are returned exactly as given.

=head3 Returns

A hashref containing all merged configuration keys plus:

=over 4

=item * C<logger> -- a L<Log::Abstraction> instance, or the string C<'NULL'>.

=item * C<_config_file> -- path of the primary config file that was actually read
(the full path when it was found through C<config_dirs>).  Absent if no file was
loaded.

=item * C<_config_files> -- arrayref of every config file that was loaded (only if
at least one was loaded), base class first.

=item * C<_config_sections> -- arrayref running parallel to C<_config_files>:
the section each file was read with (C<UNIVERSAL>, C<My__Base>, ...).  Hot
reload uses it to re-merge every file exactly as C<configure()> did.  Set
together with C<_config_files>, and only by C<configure()>.

=back

=head3 Error messages

=over 4

=item * C<Object::Configure: configure: what class do you want to configure?> --
C<$class> was C<undef> or an empty string.  Pass C<ref($self)> or C<__PACKAGE__>.

=item * C<Object::Configure: configure: invalid class name (must be a valid Perl package name): CLASS> --
C<$class> contains characters not allowed in a Perl package name (for example, a
digit as the first character of a C<::>-component, a newline, or a semicolon).

=item * C<CLASS: config_file contains path traversal sequences: FILE> --
C<config_file> contains a C<..> segment (e.g., C<../../etc/passwd>), or on
Windows any segment Windows would treat as C<..> (C<...>, C<.. >, and C<\>
separators).  The C<config_file> argument must always be a developer-controlled
path.

=item * C<CLASS: FILE: OS-ERROR> --
C<config_file> is not readable and no C<config_dirs> (or an empty list) were supplied.  OS-ERROR is
the locale's text for C<ENOENT> when the file does not exist, and for C<EACCES>
when it exists but cannot be read.  Check the path and permissions, or add
C<config_dirs>.

=item * C<CLASS: FILE: config file is too large (SIZE bytes; the limit is 16384 bytes)> --
a config file that would be read (the primary file, an ancestor's file or
C<universal.yml>) is larger than 16K.  See L</Config file size limit>.

=item * C<Warning: Can't load configuration from FILE: DETAIL> --
L<Config::Abstraction> rejected the file (typically a YAML/JSON syntax error).
This is a warning, not fatal; C<configure()> continues with an empty config.

=item * C<Warning: Can't load configuration from FILE: no settings could be read (is a parser for this format installed?)> --
the file was found but nothing could read it, typically because the optional
parser L<Config::Abstraction> needs for its format is not installed (for
example L<YAML::XS> for C<.yml>, or L<Config::IniFiles> for an INI-style
C<.conf>).  Also a warning; that file's settings are skipped and the caller's
values are kept.

=item * C<Object::Configure: config_path contains path traversal sequences: PATH> --
An environment variable set a C<config_path> value containing C<..>.

=item * C<Object::Configure: configure: params must be a hash reference> --
the second argument was not a hashref.  Call C<configure($class, \%args)>, not
C<configure($class, %args)>.

=item * C<Object::Configure: configure: config_dirs must be an array reference> --
C<config_dirs> was a string or other non-arrayref.  Wrap a single directory in
brackets: C<config_dirs =E<gt> ['/etc/myapp']>.

=item * C<Object::Configure: configure: cache must be an object with get() and set() methods> --
C<cache> was not a blessed object, or lacks C<get> or C<set>.

=item * C<Object::Configure: cache get failed: ERROR> /
C<Object::Configure: cache set failed: ERROR> --
warnings: the cache itself died.  The file is parsed as if there were no
cache, so a cache outage slows C<configure()> down but never breaks it.

=back

=head3 API SPECIFICATION

=head4 Input

    {
        class => {
            type        => 'string',
            optional    => 0,
            matches     => qr/\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/,
            description => 'Fully-qualified Perl class name',
        },
        params => {
            type        => 'hashref',
            optional    => 1,
            description => 'Caller-supplied values (lowest priority); undef means {}',
        },
    }

=head4 Keys of params

    {
                config_file => {
                    type        => 'string',
                    optional    => 1,
                    description => 'Primary config file path',
                },
                config_dirs => {
                    type        => 'arrayref',
                    optional    => 1,
                    description => 'Extra directories to search for config files',
                },
                logger => {
                    type        => [qw(undef string arrayref hashref object)],
                    optional    => 1,
                    description => 'Logger spec -- see CONFIGURATION/Logging',
                },
                carp_on_warn => {
                    type        => 'boolean',
                    optional    => 1,
                    default     => 0,
                    description => 'Use Carp::carp for logger warnings',
                },
                croak_on_error => {
                    type        => 'boolean',
                    optional    => 1,
                    description => 'Use Carp::croak for logger errors',
                },
                cache => {
                    type        => 'object',
                    can         => [ qw(get set) ],
                    optional    => 1,
                    description => 'Cache for parsed config files (e.g. CHI)',
                },
    }

=head4 Output

    type        => 'hashref',
    description => 'Merged configuration hashref, ready to bless',
    schema => {
        logger => {
            type        => [qw(object string)],
            description => 'Log::Abstraction instance or the string "NULL"',
        },
        _config_file => {
            type        => 'string',
            optional    => 1,
            description => 'Path of the primary config file that was loaded',
        },
        _config_files => {
            type        => 'arrayref',
            optional    => 1,
            description => 'All config file paths that were loaded, in load order',
        },
        _config_sections => {
            type        => 'arrayref',
            optional    => 1,
            description => 'Section each file in _config_files was read with',
        },
    }

=cut

sub configure {
	my $class  = $_[0];
	my $params = $_[1] // {};	# caller's defaults; config file values override them
	my $caller_logger;	# stash for a concrete caller logger (see below)

	croak(__PACKAGE__, ': configure: what class do you want to configure?')
		if !defined($class) || $class eq '';

	# SECURITY: validate $class is a syntactically valid Perl package name before
	# it propagates into env_prefix, croak messages, and %_chain_cache keys.
	# Exploit mechanism: a class name containing \n, ;, or shell metacharacters
	# can poison log lines, carp output, and env-variable lookups if not rejected here.
	# Under Perl taint mode (-T) an unvalidated external value would also fail the
	# taint check inside Config::Abstraction when used as an env_prefix substring.
	croak(__PACKAGE__, ': configure: invalid class name (must be a valid Perl package name): ', $class)
		unless $class =~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/;

	# A common slip is configure($class, %args); fail with a clear message rather
	# than the opaque "Can't use string as a HASH ref" from the loop below.
	croak(__PACKAGE__, ': configure: params must be a hash reference')
		unless ref($params) eq 'HASH';

	# A plain string here used to die deep inside the search with Perl's
	# "Can't use string as an ARRAY ref".  Checked before the coderef stash
	# below, which would otherwise hide a coderef config_dirs from this test.
	croak(__PACKAGE__, ': configure: config_dirs must be an array reference')
		if defined($params->{'config_dirs'}) && ref($params->{'config_dirs'}) ne 'ARRAY';

	# The cache is used only through get() and set(), as CHI, Cache::Cache and
	# Cache::Memcached all provide; anything else would only fail later, deep
	# inside the file loop.  It is stashed below like any other object, so it
	# is also passed on to the object being configured.
	my $cache = $params->{'cache'};
	croak(__PACKAGE__, ': configure: cache must be an object with get() and set() methods')
		if defined($cache) && !(blessed($cache) && $cache->can('get') && $cache->can('set'));

	# Work on a shallow copy: the stashing below deletes keys, and on the
	# config-file path those keys were never put back into the caller's hash,
	# so a caller re-using its args hash silently lost coderefs and loggers.
	$params = { %{$params} };

	# Config::Abstraction, Log::Abstraction, and Return::Set all use eval internally
	# Protect the caller's $@ from being clobbered by our internal eval blocks.
	# The -r/-f probes below set $! on every miss; keep the caller's $! too.
	local $@;
	local $!;

	# Config::Abstraction treats unknown scalar values as config file paths and will
	# attempt to read them, corrupting coderefs and object references.
	# Stash them here and restore after merging so callers never need this pattern.
	my %stashed_values;
	foreach my $key (keys %$params) {
		next if $key eq 'logger';	# logger has its own path through _build_logger
		my $value = $params->{$key};
		if(ref($value) eq 'CODE' || blessed($value)) {
			$stashed_values{$key} = delete $params->{$key};
		}
	}

	# A concrete logger choice ('NULL', an arrayref, an object, a coderef) cannot be
	# merged with config, so it is set aside and always wins.  Previously only
	# arrayrefs were, and a site file such as ~/.conf/local.yaml could replace a
	# caller's explicit 'NULL'.  A hashref is options, and merges like any config.
	if(defined($params->{'logger'}) && ref($params->{'logger'}) ne 'HASH') {
		$caller_logger = delete $params->{'logger'};
	}

	my $original_class = $class;
	$class =~ s/::/__/g;

	my $config_file = $params->{'config_file'};
	my $config_dirs = $params->{'config_dirs'};

	# SECURITY (S1 - path traversal): reject config_file paths containing ".." segments
	# before they reach Config::Abstraction.  The pen-test suite confirmed C::A parses
	# /etc/passwd as a colon-delimited conf file, injecting every user account as a
	# config key.  The ".." guard blocks the traversal vector; direct absolute paths to
	# system files remain the caller's responsibility (document: config_file must be
	# developer-controlled, never raw user input).
	if(defined($config_file) && _is_path_traversal($config_file)) {
		croak("$original_class: config_file contains path traversal sequences: $config_file");
	}

	# _get_inheritance_chain returns [UNIVERSAL, ..., Base, Child] (base-first).
	# The discovery loop below walks it child-first (so a file shared by two
	# classes goes to the more specific one) and unshifts, which puts the
	# list back in base-first order without a sort:
	#   Premise 1: walking child-first and unshifting each hit leaves the hits
	#              in chain order, base first.
	#   Premise 2: the primary file belongs to the class itself, the last
	#              class in the chain, and is pushed after every ancestor.
	#   Conclusion: the list is already in load order.  (The old sort by chain
	#              index gave the same order; its "// 999" fallback could never
	#              fire, because every class in the list comes from the chain.)
	my @inheritance_chain = _get_inheritance_chain($original_class);

	my @config_files_to_load = ();
	my %tracked_files        = ();  # de-duplicates ancestor hits only
	my $primary_file;		# the path actually read for config_file, if any

	if($config_file) {
		# Fail early with a locale-correct OS error string.  -r only checks mode
		# bits on a file that exists and sets no errno, so the message used to
		# show whatever stale $! happened to hold.  Name the cause ourselves:
		# -e sets ENOENT for a missing file; an existing one is EACCES.
		# An empty config_dirs searches nowhere, so it counts as none: without
		# this, config_dirs => [] silently loaded nothing instead of croaking
		if(!($config_dirs && @{$config_dirs}) && !-r $config_file) {
			$! = POSIX::EACCES() if -e $config_file;
			croak("$original_class: ", $config_file, ": $!");
		}

		foreach my $ancestor_class (reverse @inheritance_chain) {
			my $ancestor_config_file = _find_class_config_file(
				$ancestor_class,
				$config_file,
				$config_dirs
			);

			# Primary file is added separately at the end (highest priority)
			next if $ancestor_config_file && $ancestor_config_file eq $config_file;

			# -r is not redundant with the -r test inside _find_class_config_file:
			# that result is cached, and the file may have gone since
			if($ancestor_config_file && -r $ancestor_config_file && !$tracked_files{$ancestor_config_file}) {
				unshift @config_files_to_load, { file => $ancestor_config_file, class => $ancestor_class };
				# The class's own file stands in as the primary (e.g. config_file
				# found only via config_dirs); a readable config_file below overrides it
				$primary_file = $ancestor_config_file if $ancestor_class eq $original_class;
				$tracked_files{$ancestor_config_file} = 1;
				$_config_file_stats{$ancestor_config_file} = stat($ancestor_config_file)
					if -f $ancestor_config_file;
			}
		}

		# Premise 1: the loop above skips any path equal to $config_file.
		# Premise 2: %tracked_files is only written inside that loop.
		# Conclusion: $config_file is never in %tracked_files, so only
		#             readability needs testing here.
		if(-r $config_file) {
			push @config_files_to_load, { file => $config_file, class => $original_class };
			$primary_file = $config_file;
			$_config_file_stats{$config_file} = stat($config_file)
				if -f $config_file;
		}

		if(!scalar(@config_files_to_load)) {
			foreach my $dir (@{$config_dirs}) {
				my $candidate = File::Spec->catfile($dir, $config_file);
				if(-r $candidate) {
					push @config_files_to_load, { file => $candidate, class => $original_class };
					$primary_file = $candidate;
					# Track it so hot reload notices edits; without this a file found
					# only through config_dirs was never watched
					$_config_file_stats{$candidate} = stat($candidate) if -f $candidate;
					last;	# stop at first readable hit; later dirs are lower priority
				}
			}
		}
	}

	if(@config_files_to_load) {
		# Already base-first: see the note above the discovery loop
		my $merged_params = { %$params };

		foreach my $config_info (@config_files_to_load) {
			my $cfg_file    = $config_info->{file};
			my $cfg_class   = $config_info->{class};

			# Refuse an oversized file before any parser sees it
			if(my $size = _config_too_large($cfg_file)) {
				croak("$original_class: $cfg_file: config file is too large ($size bytes; the limit is $MAX_CONFIG_FILE_SIZE bytes)");
			}
			my $section_name = $cfg_class;
			$section_name =~ s/::/__/g;

			# Opt-in cache: a valid entry replaces the whole parse below
			my $cache_key;
			if($cache) {
				$cache_key = _cache_key($cfg_file, $section_name);
				if(my $hit = _cache_fetch($cache, $cache_key)) {
					$merged_params = _deep_merge($merged_params, $hit);
					next;
				}
			}

			# Load only the specific file; do not re-pass config_dirs to avoid
			# re-scanning directories and picking up the wrong file for this class.
			my $config = Config::Abstraction->new(
				config_file => $cfg_file,
				env_prefix  => "${section_name}__"
			);

			if(!$config) {
				carp("Warning: Can't load configuration from $cfg_file: $@") if $@;
			} elsif(my $this_config = _section_settings($config, $section_name, {})) {
				# Only successful reads are cached; a failure is retried next time
				_cache_store($cache, $cache_key, $config, $this_config) if $cache;
				$merged_params = _deep_merge($merged_params, $this_config);
			} else {
				# The file was found but nothing could read it (typically the parser
				# for its format is not installed).  Merging the non-hash result used
				# to replace every setting, and then crash; warn and keep going.
				carp("Warning: Can't load configuration from $cfg_file: no settings could be read (is a parser for this format installed?)");
			}
		}

		$params = $merged_params;
	} elsif(my $config = Config::Abstraction->new(env_prefix => "${class}__")) {
		# No config file: honour environment variables across the full ancestor chain.
		my $merged_config = {};

		# Iterate base-first so that each more-specific class overrides the more
		# general one: UNIVERSAL -> GrandParent -> Parent.  The class itself is
		# left out, saving one Config::Abstraction->new() per call (each one
		# searches every default config directory):
		#   Premise 1: the class is always the last element of the chain, and
		#              $config above is the parser that loop step would build.
		#   Premise 2: its section is merged again below, over everything the
		#              loop produced, by the same parser.
		#   Conclusion: merging it in the loop as well changes nothing.
		foreach my $ancestor_class (@inheritance_chain[0 .. $#inheritance_chain - 1]) {
			my $section_name = $ancestor_class;
			$section_name =~ s/::/__/g;

			my $ancestor_env_config = Config::Abstraction->new(env_prefix => "${section_name}__");
			if($ancestor_env_config) {
				if(my $ancestor_config = _section_settings($ancestor_env_config, $section_name, {})) {
					$merged_config = _deep_merge($merged_config, $ancestor_config);
				}
			}
		}

		# Keep the caller's values if nothing usable came back
		$params = _section_settings($config, $class, $params) // $params;

		$params = _deep_merge($merged_config, $params);

		# SECURITY (S1 extension - config_path traversal + taint):
		# config_path arrives from Config::Abstraction, which reads %ENV.  Under
		# taint mode (-T) the value is tainted; any syscall with a tainted argument
		# is fatal.  Apply the same traversal guard as config_file (above)
		# before any filesystem probe, so the two guards stay in sync.
		# Exploit: ClassName__config_path=../../etc/shadow causes the hot-reload watcher
		# to stat() and track an arbitrary system file, leaking mtime changes via SIGUSR1.
		if($params->{config_path}) {
			croak(__PACKAGE__, ': config_path contains path traversal sequences: ',
				$params->{config_path})
				if _is_path_traversal($params->{config_path});
			$_config_file_stats{ $params->{config_path} } = stat($params->{config_path})
				if -f $params->{config_path};
		}
	}

	# croak_on_error was previously computed and then thrown away.  It is now
	# forwarded, but only when set, so loggers keep Log::Abstraction's default
	# (do not croak) unless the caller or a config file asks otherwise.
	my $croak_on_error = $params->{'croak_on_error'};
	# Passed as-is: absent and undef both mean "off", and _build_logger
	# already turns undef into 0, so a second default here would be redundant
	my $carp_on_warn = $params->{'carp_on_warn'};

	# A concrete caller logger always wins.  Otherwise use the merged spec: the
	# caller's hashref options overlaid by any logger: section from config files.
	my $logger_spec = defined($caller_logger) ? $caller_logger : $params->{'logger'};
	$params->{'logger'} = _build_logger($logger_spec, $carp_on_warn, $croak_on_error);

	# Record the path that was really read (which for a config_dirs hit is the
	# full path, not the bare name given), and nothing at all if no file was
	# loaded, so instantiate() does not register objects for a missing file
	$params->{_config_file} = $primary_file
		if defined($primary_file) && !exists($params->{_config_file});
	# _config_sections runs parallel to _config_files: the section each file was
	# read with, so a hot reload can re-merge every file exactly as here.  Both
	# are set together, or not at all, so the two lists always line up.
	if(@config_files_to_load && !exists($params->{_config_files})) {
		$params->{_config_files}    = [ map { $_->{file} } @config_files_to_load ];
		$params->{_config_sections} = [ map { $_->{class} =~ s/::/__/gr } @config_files_to_load ];
	}

	# Re-attach stashed coderefs/objects.  An empty slice assignment changes
	# nothing, so no "if %stashed_values" guard is needed.
	@{$params}{ keys %stashed_values } = values %stashed_values;

	return Return::Set::set_return($params, { 'type' => 'hashref' });
}

=head2 instantiate(%params)

Configure and instantiate a third-party class without modifying the class itself.

C<instantiate> is a convenience wrapper: it calls C<configure>, passes the merged
hashref to C<$class-E<gt>new(...)>, and optionally registers the result for hot reload.
Use it when you need runtime configuration for a class whose source you cannot change.

=head3 Arguments

Takes a flat hash (not a hashref).  Recognized keys:

=over 4

=item * C<class> (Required, string)

The fully-qualified class name to instantiate (e.g., C<'LWP::UserAgent'>).  The class
must already be loaded and must have a C<new> method that accepts a hashref.

=item * All other keys

Passed through to C<configure()> as C<\%params>.  See L</configure($class, \%params)>
for the full list.

=back

=head3 Returns

A blessed object of type C<$class>, or whatever C<$class-E<gt>new(...)>
returned if it was not a blessed reference (for example C<undef> from a
constructor that signals failure that way).  Such a value is returned as-is
and is never registered for hot reload.

B<Note:> The returned object's hash will contain a C<class> key holding the class name.
This is intentional -- it is left in the hash as a debugging aid so you can always
see which class an object came from.  Do not depend on its absence.

=head3 Side Effects

=over 4

=item * Calls C<configure($class, \%params)> -- see its side effects.

=item * Calls C<$class-E<gt>new(\%merged_params)>.

=item * If the config produced a C<_config_file> and C<new()> returned a blessed
object, calls C<register_object($class, $obj)> so the object participates in hot
reload.

=back

=head3 Error messages

Same as C<configure()>.  In addition:

=over 4

=item * C<Usage: Params::Get-E<gt>Object::Configure::instantiate(class =E<gt> $val)> --
C<instantiate()> was called with no arguments at all.  This message comes from
L<Params::Get>.  (With other arguments but no C<class>, the C<configure()>
message about the missing class is given instead.)

=item * Any exception thrown by C<$class-E<gt>new(...)> propagates unchanged.

=back

=head3 Usage Example

    use Object::Configure;

    my $ua = Object::Configure::instantiate(
        class       => 'LWP::UserAgent',
        config_file => 'lwp.yml',
        config_dirs => ['/etc/myapp'],
        timeout     => 30,
    );

=head3 API SPECIFICATION

=head4 Input

    {
        class => {
            type        => 'string',
            optional    => 0,
            description => 'Fully-qualified class name; must respond to new(hashref)',
        },
    }

All other keys are passed to C<configure()>; see L</Keys of $params>.

=head4 Output

    type        => 'object',
    description => 'Blessed instance of $class, with class key present in hash; '
                 . 'otherwise the non-blessed value new() returned, unregistered',
    notes       => 'class key intentionally left in hash as a debugging aid',

=cut

sub instantiate
{
	# The third-party constructor may set $! as a side effect; keep the caller's
	local $!;

	my $params = Params::Get::get_params('class', @_);

	# 'class' is read into $class then left in $params,
	# 'class' propagates into configure() as a spurious config key and
	# ends up in the blessed object's hash, allowing the caller to see
	# that has come from what, helping debugging
	my $class = $params->{'class'};
	$params = configure($class, $params);

	my $obj = $class->new($params);

	# A constructor may signal failure by returning undef (or return an
	# unblessed ref); hand that back rather than dying in register_object()
	# with an internal usage message that hides the real failure
	register_object($class, $obj) if $params->{_config_file} && blessed($obj);

	return $obj;
}

=head1 HOT RELOAD FEATURES

=head2 enable_hot_reload(%opts)

Fork a background watcher that sends SIGUSR1 to the parent whenever a tracked
configuration file changes on disk.  Objects registered via C<register_object()>
then have their configuration reloaded automatically.

B<UNIX only.>  On Windows this function is a silent no-op (SIGUSR1 does not exist): it
forks nothing and returns empty.

=head3 Arguments

Takes a flat hash.  All keys are optional.

=over 4

=item * C<interval> (integer E<gt>= 1, default: 10)

Seconds between file-modification checks.  Lower values detect changes faster
but use more CPU.  Fractional values are truncated to whole seconds in the
watcher, and anything that ends up below 1 (including zero and negative values)
is silently replaced with the default.

=item * C<callback> (coderef, optional)

Called in the parent process after each config reload.  Useful for
logging or flushing caches.  If it dies, the error is reported with C<carp>
(C<Object::Configure: hot reload callback failed: ...>) rather than propagated,
because it runs inside a signal handler.

=back

=head3 Returns

The PID of the watcher child process (integer E<gt> 0), or C<undef>/empty if hot
reload was already active (idempotent: a second call returns immediately without
forking again).

=head3 Side Effects

=over 4

=item * Installs Object::Configure's C<SIGUSR1> handler, if
C<register_object()> has not already done so (see
L</register_object($class, $obj)>), so the watcher's signals are always
handled.

=item * Forks a child process.

=item * The child polls C<%_config_file_stats> and sends C<SIGUSR1> to the
parent when a file's modification time, size or inode changes, or the file
appears or disappears.

=item * The child exits by itself within one C<interval> if the parent dies
without stopping it (for example through C<POSIX::_exit> or C<SIGKILL>), so
it never signals whatever process adopts it.

=item * The child is ended at once by C<SIGTERM> or C<SIGINT> (their default
action, set before either can reach it), so C<disable_hot_reload()> does not
wait, and none of the parent's C<END> blocks or destructors run in it.

=item * Stores C<{pid =E<gt> $pid, callback =E<gt> $cb}> in C<%_config_watchers>.

=back

=head3 Error messages

=over 4

=item * C<Failed to fork config watcher: OS-ERROR> -- C<fork()> returned C<undef>.
Check system resource limits (C<ulimit -u>).

=item * C<Object::Configure::enable_hot_reload: callback must be a code reference> --
C<callback> was given but is not a coderef.  It is checked here because it would
otherwise only fail later, inside the C<SIGUSR1> handler.

=back

=head3 Usage Example

    Object::Configure::enable_hot_reload(
        interval => 5,
        callback => sub { warn "Config reloaded at " . localtime . "\n" },
    );

    while (1) { sleep 1 }  # watcher runs in the background

=head3 API SPECIFICATION

=head4 Input

    {
        interval => {
            type        => 'integer',
            optional    => 1,
            default     => 10,
            min         => 1,
            description => 'Poll interval in seconds',
        },
        callback => {
            type        => 'coderef',
            optional    => 1,
            description => 'Called in parent after each reload',
        },
    }

=head4 Output

    type        => 'integer',
    optional    => 1,
    min         => 2,
    description => 'PID of the watcher child; undef/empty if hot reload was '
                 . 'already active, or on Windows',

=cut

sub enable_hot_reload {
	my %params = @_;

	# SECURITY (S4): use defined-or (//) not truth-or (||) so that interval=>0
	# is not silently replaced.  Then guard: a zero or negative interval would make
	# the child busy-loop, consuming 100% CPU (internal DoS vector).
	my $interval = $params{interval} // $DEFAULT_INTERVAL;
	$interval    = $DEFAULT_INTERVAL unless $interval > 0;
	my $callback = $params{callback};

	# The callback is invoked from the SIGUSR1 handler; a non-coderef would only
	# fail there, asynchronously and far from the mistake, so reject it now.
	croak(__PACKAGE__, '::enable_hot_reload: callback must be a code reference')
		if defined($callback) && ref($callback) ne 'CODE';

	# Windows has no SIGUSR1, so a watcher could never notify us: the POD promises
	# a no-op there rather than a pseudo-process polling forever.
	# A second call while already watching must not fork another watcher.
	return if $^O eq $OS_WINDOWS || %_config_watchers;

	# The watcher's only way to report a change is SIGUSR1.  Without our
	# handler, Perl's default action for SIGUSR1 ends the process, so a
	# program that enabled hot reload before registering any object was
	# killed by its first config edit.  Install the handler first:
	#   Premise 1: the watcher sends nothing until after the fork below.
	#   Premise 2: the handler is in $SIG{USR1} before the fork.
	#   Conclusion: every signal the watcher sends is handled.
	_install_usr1_handler();

	# Handle fork failure ourselves so the documented croak message is used
	no autodie qw(fork);

	# Captured before the fork: the child cannot learn it reliably later
	my $parent_pid = $$;

	# Hold back SIGTERM and SIGINT until the child has set them to their
	# default action (see _run_config_watcher); the parent's mask is put
	# back straight after the fork
	my $saved_mask = POSIX::SigSet->new();
	POSIX::sigprocmask(POSIX::SIG_BLOCK(), _stop_signals(), $saved_mask);

	my $pid = fork();
	my $fork_error = $!;	# before sigprocmask can change it
	POSIX::sigprocmask(POSIX::SIG_SETMASK(), $saved_mask) if $pid || !defined($pid);

	if($pid) {
		$_config_watchers{pid}      = $pid;
		$_config_watchers{callback} = $callback;
		return $pid;
	} elsif(defined $pid) {
		# Child: run forever, signal parent on change.  _exit, not exit: the child
		# is a copy of the parent, and exit() would run the parent's END blocks and
		# DESTROY methods here too (closing shared DB handles, removing temp files).
		_run_config_watcher($interval, $callback, $parent_pid);
		POSIX::_exit(0);
	} else {
		croak("Failed to fork config watcher: $fork_error");
	}
}

=head2 disable_hot_reload()

Stop the background watcher and clear hot-reload state.

Safe to call when hot reload is not active (no-op).  After this call,
configuration files are no longer monitored and C<%_config_watchers> is empty.

=head3 Arguments

None.

=head3 Returns

Nothing (void).

=head3 Side Effects

=over 4

=item * Sends SIGTERM to the watcher child.

=item * Polls for up to C<$KILL_TIMEOUT> seconds (default: 5); escalates to SIGKILL
if the child has not exited by then.  (The watcher ends at once on SIGTERM, so
this only happens if something has interfered with it.)

=item * Leaves C<$?> unchanged, although it waits for the child: when this runs
at program end, C<$?> is the program's exit status.

=item * Calls C<waitpid> to reap the child.

=item * Clears C<%_config_watchers>.

=back

B<Blocking>: this function may take up to five seconds if the watcher ignores SIGTERM.

=head3 API SPECIFICATION

=head4 Input

    {}   # no arguments

=head4 Output

    type => 'void'

=cut

sub disable_hot_reload {
	# The watcher may already have exited, so a failed kill() is expected
	# and must not stop %_config_watchers from being cleared
	no autodie qw(kill);

	# waitpid() below sets $? to the watcher's wait status.  At program end
	# (this runs from END) $? is the exit status Perl is about to use, so
	# without this a program that ended normally exited with 15 (SIGTERM) or
	# 9 (SIGKILL), whichever stopped the watcher.
	local $?;

	# kill(), waitpid() and select() set $!.  On Linux the poll loop leaves
	# it alone, but on Haiku the watcher's SIGCHLD interrupts select() and
	# leaves EINTR in the caller's $!.
	local $!;

	## MUTANT_SKIP_BEGIN
	if(my $pid = $_config_watchers{pid}) {
		# SECURITY (S3 - PID safety):
		#   $pid > 1  excludes PID 0 (sends SIGTERM to whole process group - DoS)
		#             and PID 1 (init - catastrophic as root).
		#   $pid != $$ prevents self-signaling if %_config_watchers is corrupted.
		# Exploit mechanism: if global state is poisoned with pid=0 or pid=1,
		# kill('TERM', 0) signals every process in the group; kill('TERM', 1) kills
		# init as root.  Both are now rejected at the comparison level.
		if($pid =~ /\A[0-9]+\z/ && $pid > 1 && $pid != $$) {
			kill('TERM', $pid);

			# Poll up to KILL_TIMEOUT seconds; escalate to SIGKILL if SIGTERM is ignored.
			# SIGKILL cannot be caught or deferred so the subsequent waitpid is always safe.
			# One test per pass: stop as soon as the child is reaped (waitpid
			# returns its pid) or gone (-1), or the deadline has passed.  The old
			# do/while asked "still running and time left?" twice per pass.
			my $deadline = time() + $KILL_TIMEOUT;
			my $kid;
			# (De Morgan: "until reaped or out of time" is "while running and time left")
			while(($kid = waitpid($pid, WNOHANG)) == 0 && time() < $deadline) {
				# "+ 0": before Perl 5.20 select() does not read a tied
				# (Readonly) timeout, sees undef and blocks for ever
				select undef, undef, undef, $POLL_SLEEP + 0;
			}

			# Premise: the loop only ends with $kid == 0 when the deadline passed.
			# Conclusion: the child ignored SIGTERM, so SIGKILL it and reap it.
			if($kid == 0) {
				kill('KILL', $pid);
				waitpid($pid, 0);
			}
		}
	}

	# Cleared even when the pid is missing, 0 or rejected above: leftover state
	# would make enable_hot_reload() believe a watcher is running and never start one
	%_config_watchers = ();
	## MUTANT_SKIP_END

	return;
}

=head2 reload_config()

Immediately reload configuration from disk for every registered object.

Normally called automatically by the SIGUSR1 handler.  You may call it manually
to force a reload (e.g., in tests or on a custom signal).

=head3 Arguments

None.

=head3 Returns

An integer E<gt>= 0: the count of objects whose configuration was successfully
reloaded.  Objects with no config file, or whose file could not be parsed, are
not counted.

=head3 Side Effects

=over 4

=item * Re-reads every file an object was configured from (C<universal.yml>,
ancestor files and its own files) and merges them base-first, as
C<configure()> did, so an edit to any of them takes effect.  A file that has
been deleted is skipped: a key only it set keeps its last value, and a key it
shared with another file takes that file's value.

=item * Each file is parsed once per reload, however many objects use it.
The parsers are kept between reloads and refreshed with
L<Config::Abstraction>'s C<reload()> (0.44 and later); with an older
Config::Abstraction a new parser is built each time.  Parsers no live
registered object uses are discarded at the end of each reload.

=item * An object without C<_config_sections> (built by hand rather than by
C<configure()>) re-reads only its most specific file, with its own section.

=item * Updates non-private keys (those not starting with C<_>) in-place on
each live object.

=item * Logs C<Configuration reloaded for CLASS> through the object's logger,
best effort: if the logger dies, the reload still counts as a success.

=item * Prunes dead weak references from C<%_object_registry>.

=item * Emits a C<carp> warning (not a croak) if reload fails for any individual
object; other objects are still processed.

=back

=head3 Error messages

All are warnings; none stops the remaining objects being reloaded, and an
object that cannot be reloaded is not counted.

=over 4

=item * C<Warning: Can't load configuration from FILE: DETAIL> --
a kept parser's C<reload()> failed (Config::Abstraction keeps the previous
settings and reports why).  That file adds nothing to this reload, and is
parsed afresh next time.

=item * C<Failed to reload config for object: ERROR> --
re-reading an object's file died (for example, the parser threw).  ERROR is the
exception text.

=item * C<Object::Configure: _reload_object_config: refusing path with traversal sequences: PATH> --
the object's C<_config_files>, C<_config_file> or C<config_file> key contains a
C<..> segment, for example because the object was tampered with.  The file is
not read.

=item * C<Object::Configure: _reload_object_config: FILE: config file is too large (SIZE bytes; the limit is 16384 bytes)> --
the object's config file has grown past 16K since it was loaded.  It is not
read and the object keeps its current settings.  See
L</Config file size limit>.

=back

=head3 API SPECIFICATION

=head4 Input

    {}   # no arguments

=head4 Output

    type        => 'integer',
    description => 'Count of objects successfully reloaded',
    condition   => 'value >= 0',

=cut

sub reload_config {
	# Re-reading files sets $! on misses; this runs from a signal handler, so
	# it must not change $! under whatever code the signal interrupted
	local $!;
	my $reloaded_count = 0;

	# Files refreshed during this pass: each one is re-read once, however
	# many registered objects use it
	my %pass;

	foreach my $class_key (keys %_object_registry) {
		my $objects = $_object_registry{$class_key};

		@$objects = grep { defined $$_ } @$objects;	# prune garbage-collected weak refs (check referent, not the ref-to-scalar itself)

		foreach my $obj_ref (@$objects) {
			if(my $obj = $$obj_ref) {
				# Protect the caller's $@ from being clobbered by our internal eval blocks.
				local $@;
				eval {
					# Only count objects that actually had a config file to re-read,
					# so the return value matches its documented meaning
					$reloaded_count++ if _reload_object_config($obj, \%pass);
				};
				if($@) {
					carp("Failed to reload config for object: $@");
				}
			}
		}

		delete $_object_registry{$class_key} unless @$objects;
	}

	# A parser that no live object asked for in this pass is no longer needed
	delete @_config_sources{ grep { !$pass{$_} } keys %_config_sources };

	return $reloaded_count;
}

=head2 register_object($class, $obj)

Register a blessed object so it receives configuration updates when files change.

B<Push semantics>: each call I<appends> a new entry to the registry for C<$class>.
It does not replace a previous entry.  Multiple objects of the same class are all
tracked and all reloaded.

=head3 Arguments

=over 4

=item * C<$class> (Required, string)

The class name used to organise the registry.  Typically C<ref($self)> or the
calling package name.

=item * C<$obj> (Required, blessed reference)

The object to register.  B<Must be a blessed reference.>  Passing an unblessed
hashref or any other unblessed value causes an immediate C<croak>.

=back

=head3 Returns

Nothing (void).

=head3 Side Effects

=over 4

=item * Pushes a weak reference to C<$obj> onto C<$_object_registry{$class}>.

=item * Removes references to objects that no longer exist from that list
whenever it has doubled in size since the last clean-up (and has at least 64
entries).  This keeps the registry bounded in programs that register many
short-lived objects and rarely or never receive C<SIGUSR1>, at an amortised
cost of O(1) per call.  Live objects are never removed.

=item * If Object::Configure's handler is not installed yet (by an earlier
call, or by C<enable_hot_reload()>): saves the current C<$SIG{USR1}>
and installs Object::Configure's handler.  On UNIX, the handler calls
C<reload_config()> and the hot-reload callback, then daisy chains to the
prior handler (coderef or sub name), which is always called, even when the
reload or callback fails.  See L</Sharing SIGUSR1 with other code (daisy chaining)>.
It also creates a guard whose C<DESTROY> (run at program end, or by
C<restore_signal_handlers()>) puts the prior handler back if ours is still
installed.  On Windows, signal installation is skipped but
C<$_original_usr1_handler> is still set.

=back

=head3 Error messages

=over 4

=item * C<Object::Configure::register_object: Usage ($class, $obj)> --
either C<$class> or C<$obj> was C<undef>.

=item * C<Object::Configure::register_object: $obj must be a blessed reference> --
C<$obj> was defined but not blessed.  This guard prevents DoS via registry flooding
(reloading thousands of unblessed entries on every SIGUSR1).

=back

The C<SIGUSR1> handler installed here may also warn (it never dies, since an
exception there would surface at whatever code the signal interrupted):

=over 4

=item * C<Object::Configure: hot reload failed: ERROR> --
C<reload_config()> itself died.  The callback and the previous handler are
still called.

=item * C<Object::Configure: hot reload callback failed: ERROR> --
the C<callback> given to C<enable_hot_reload()> died.  The reload itself has
already happened and the previous handler is still called.

=item * C<Object::Configure: Cannot chain to non-code USR1 handler: HANDLER> --
C<$SIG{USR1}> held a string other than C<DEFAULT> or C<IGNORE> that does not
name a defined sub (unqualified names are looked up in C<main::>, as Perl
does).  Nothing is called.  Define the sub, or install a coderef.

=back

=head3 Usage Example

    package My::Module;
    use Object::Configure;

    sub new {
        my ($class, %args) = @_;
        my $params = Object::Configure::configure($class, \%args);
        my $self   = bless $params, $class;
        Object::Configure::register_object($class, $self)
            if $self->{_config_file};
        return $self;
    }

=head3 API SPECIFICATION

=head4 Input

    {
        class => {
            type        => 'string',
            optional    => 0,
            description => 'Class name for registry key',
        },
        obj => {
            type        => 'object',
            optional    => 0,
            description => 'Blessed object to register; unblessed refs are rejected',
        },
    }

=head4 Output

    type => 'void'

=cut

sub register_object
{
	my ($class, $obj) = @_;

	croak(__PACKAGE__, '::register_object: Usage ($class, $obj)')
		unless defined($class) && defined($obj);

	# SECURITY: enforce the API contract (POD: "$obj must be a blessed reference").
	# Accepting unblessed refs silently would allow DoS via registry flooding: an
	# adversary or buggy caller can push thousands of unblessed entries; reload_config()
	# iterates every entry on every SIGUSR1, degrading throughput proportionally.
	croak(__PACKAGE__, '::register_object: $obj must be a blessed reference')
		unless blessed($obj);

	my $obj_ref = \$obj;
	weaken($$obj_ref);
	my $list = ($_object_registry{$class} //= []);
	push @{$list}, $obj_ref;

	# Without this, a program that registers short-lived objects (one per
	# request, say) and never receives SIGUSR1 kept a dead entry for every
	# object it ever made: reload_config() was the only clean-up.  Pruning
	# when the list doubles costs O(1) amortised per call.
	if(@{$list} >= ($_registry_prune_at{$class} // $REGISTRY_PRUNE_MIN)) {
		@{$list} = grep { defined $$_ } @{$list};
		my $next = 2 * @{$list};
		$_registry_prune_at{$class} = ($next > $REGISTRY_PRUNE_MIN) ? $next : $REGISTRY_PRUNE_MIN;
	}

	_install_usr1_handler();

	return;
}

=head2 restore_signal_handlers()

Turn hot reload off: stop the watcher, if one is running, then restore
C<$SIG{USR1}> to the handler that was in place before Object::Configure
installed its own, and clear C<$_original_usr1_handler>.  The watcher is
stopped first because its next signal would otherwise reach the restored
handler, and if that is C<DEFAULT>, end the program.

This explicit call restores unconditionally, even if other code has since
installed a handler of its own.  The automatic restore at program end is
more careful: it only puts the previous handler back if Object::Configure's
handler is still installed.  See
L</Sharing SIGUSR1 with other code (daisy chaining)>.

Safe to call even when Object::Configure never installed a handler (no-op).
On Windows this function has no effect (SIGUSR1 does not exist there).

=head3 Arguments

None.

=head3 Returns

Nothing (void).

=head3 Side Effects

=over 4

=item * Stops the watcher if one is running, exactly as
C<disable_hot_reload()> does (so it may wait up to five seconds).

=item * Sets C<$SIG{USR1}> back to its saved value (UNIX only).

=item * Sets C<$_original_usr1_handler> to C<undef>.

=item * Releases the installation guard (its C<DESTROY> then has nothing
left to do).

=back

=head3 API SPECIFICATION

=head4 Input

    {}   # no arguments

=head4 Output

    type => 'void'

=cut

sub restore_signal_handlers
{
	# Without our handler, the watcher's next SIGUSR1 would meet the saved
	# one, and Perl's default action for SIGUSR1 ends the process.  So the
	# watcher goes first; with nothing running this does nothing.
	disable_hot_reload() if %_config_watchers;

	if(defined $_original_usr1_handler) {
		$SIG{USR1} = $_original_usr1_handler unless $^O eq $OS_WINDOWS;
		$_original_usr1_handler = undef;
	}

	# $SIG{USR1} is no longer ours, so the guard's DESTROY has nothing to do
	undef $_usr1_guard;

	return;
}

=head2 get_signal_handler_info()

Return a snapshot of the current signal-handler and hot-reload state.
This is a debugging aid; normal application code does not need to call it.

=head3 Arguments

None.

=head3 Returns

A hashref with these keys:

=over 4

=item * C<original_usr1> -- the C<$SIG{USR1}> value that existed before
Object::Configure installed its handler, or C<undef> if no handler was saved yet.

=item * C<current_usr1> -- the currently installed C<$SIG{USR1}> handler (coderef,
C<'DEFAULT'>, C<'IGNORE'>, or C<undef>).

=item * C<hot_reload_active> -- C<1> if Object::Configure's C<SIGUSR1> handler
is installed (C<$_original_usr1_handler> is defined), C<''> otherwise.  Always
C<''> on Windows, which has no C<SIGUSR1>.

=item * C<watcher_pid> -- the PID of the background watcher child, or C<undef>
if C<enable_hot_reload()> has not been called (or the watcher has been stopped).

=back

=head3 Usage Example

    use Object::Configure;
    use Data::Dumper;

    # register_object() installs the SIGUSR1 handler; enable_hot_reload()
    # starts the watcher.  Both are needed for every field below to be set.
    Object::Configure::register_object(ref($obj), $obj);
    Object::Configure::enable_hot_reload();
    print Dumper(Object::Configure::get_signal_handler_info());
    # {
    #   original_usr1    => 'DEFAULT',
    #   current_usr1     => sub { ... },
    #   hot_reload_active => 1,
    #   watcher_pid       => 12345,
    # }

=head3 API SPECIFICATION

=head4 Input

    {}   # no arguments

=head4 Output

    type        => 'hashref',
    description => 'Snapshot of signal-handler and watcher state',
    schema => {
        original_usr1     => { type => 'string',  optional => 1 },   # or a coderef
        current_usr1      => { type => 'string',  optional => 1 },   # or a coderef
        hot_reload_active => { type => 'boolean'                },
        watcher_pid       => { type => 'integer', optional => 1 },
    }

=cut

sub get_signal_handler_info {
	return {
		original_usr1    => $_original_usr1_handler,
		current_usr1     => $SIG{USR1},
		# Windows has no SIGUSR1: the previous handler is saved but nothing
		# is installed, so hot reload is never active there.
		hot_reload_active => ($^O ne $OS_WINDOWS) && defined($_original_usr1_handler),
		watcher_pid      => $_config_watchers{pid},
	};
}

# ----------------------------------------------------------------------------
# Private helpers
# All routines below are implementation details; callers must not rely on them.
# ----------------------------------------------------------------------------

# Purpose:   Install Object::Configure's SIGUSR1 handler, once.
# Entry:     None.  Called by register_object() and enable_hot_reload().
# Exit:      Returns 1 if this call installed it, else nothing/0 (already
#            installed, or Windows, where only the previous handler is saved).
# Side:      Saves $SIG{USR1} in $_original_usr1_handler, sets $SIG{USR1}
#            and creates the _Usr1Chain guard.
sub _install_usr1_handler {
	# Install SIGUSR1 handler exactly once.  We save the previous handler so
	# we can chain to it (another module may have installed one) and restore it
	# on shutdown.  On Windows SIGUSR1 does not exist so we skip the signal work
	# but still save $_original_usr1_handler so restore_signal_handlers is safe.
	return if defined $_original_usr1_handler;

	$_original_usr1_handler = $SIG{USR1} || $SIG_DEFAULT;

	return 0 if($^O eq $OS_WINDOWS);

	# Daisy chain: our work runs first, then the handler that was there
	# before us.  Neither our reload nor the callback may stop the chain:
	#   Premise 1: anything that dies inside the handler is caught here.
	#   Premise 2: the previous handler is called after both evals.
	#   Conclusion: the previous handler always runs, once per signal.
	my $previous = $_original_usr1_handler;
	my $handler = sub {
		{
			local $@;
			eval { reload_config(); 1 }
				or carp(__PACKAGE__, ': hot reload failed: ', $@);
		}
		# A dying callback must not escape the signal handler: it would
		# surface at whatever statement the program happened to be running
		if(my $cb = $_config_watchers{callback}) {
			local $@;
			eval { $cb->(); 1 }
				or carp(__PACKAGE__, ': hot reload callback failed: ', $@);
		}

		# The package variable is read at signal time (so the chain target
		# can be inspected and changed); once it is cleared by a restore,
		# the handler saved at install time is still honoured, so a
		# handler that other code installed on top of ours keeps working
		_chain_usr1_handler($_original_usr1_handler // $previous, @_);
	};

	$SIG{USR1} = $handler;

	# Created after $SIG{USR1} is set: assigning it frees any older guard,
	# whose DESTROY then sees that its own handler is no longer live and
	# leaves ours in place
	$_usr1_guard = Object::Configure::_Usr1Chain->new($handler, $previous);

	return 1;
}

# Purpose:   The signals that stop the watcher, as a POSIX::SigSet.
# Entry:     None.
# Exit:      Returns a new SigSet holding SIGTERM and SIGINT.
# Side:      None.
sub _stop_signals {
	return POSIX::SigSet->new(POSIX::SIGTERM(), POSIX::SIGINT());
}

# Purpose:   Call the SIGUSR1 handler that was installed before ours.
# Entry:     $previous is what $SIG{USR1} held then: a coderef, 'DEFAULT',
#            'IGNORE', or a sub name ('main::handler', or 'handler', which
#            Perl, like us, looks up in package main).  @args is what Perl
#            passed to our handler (the signal name).
# Exit:      Returns whatever the previous handler returns, else nothing.
#            Exceptions from the previous handler propagate, exactly as they
#            would have had Object::Configure never been loaded.
# Side:      Warns "Cannot chain to non-code USR1 handler" for a name that
#            does not resolve to a defined sub.
sub _chain_usr1_handler {
	my ($previous, @args) = @_;

	# reftype, not ref: a blessed coderef is still callable
	return $previous->(@args) if (reftype($previous) // '') eq 'CODE';

	# DEFAULT for USR1 would terminate, but we have already handled the
	# signal; IGNORE means discard.  Either way, nothing more to do.
	return if !defined($previous) || $previous eq $SIG_DEFAULT || $previous eq $SIG_IGNORE;

	my $name = ($previous =~ /::/) ? $previous : "main::$previous";
	my $code = do { no strict 'refs'; defined(&{$name}) ? \&{$name} : undef };  ## no critic (ProhibitNoStrict)
	return $code->(@args) if $code;

	carp(__PACKAGE__, ": Cannot chain to non-code USR1 handler: $previous");
	return;
}

# Purpose:   Consolidate all logger-creation paths into one place.
#            Called from configure() and _reconfigure_logger() to eliminate
#            the duplication that existed between the two.
# Entry:     $spec may be: undef (want default), the string 'NULL' (no logging),
#            an ARRAY ref (log-capture array), a HASH ref (options for Log::Abstraction),
#            a pre-built Log::Abstraction instance (pass through), or any other
#            scalar (treated as a logger name / file path).
#            $carp_on_warn is a boolean controlling Carp::carp integration.
#            $croak_on_error is optional; when defined it is passed to
#            Log::Abstraction, when undef Log::Abstraction's default applies.
# Exit:      Returns a Log::Abstraction instance, or the string 'NULL'.
#            A pre-built logger is returned untouched (the options are not applied).
# Side:      May allocate a new Log::Abstraction object.
sub _build_logger {
	my ($spec, $carp_on_warn, $croak_on_error) = @_;

	# Options common to every newly built logger; keys in a hashref spec win
	my %opts = (carp_on_warn => $carp_on_warn // 0);
	$opts{croak_on_error} = $croak_on_error if defined $croak_on_error;

	return Log::Abstraction->new(\%opts)
		unless defined $spec;

	return $LOGGER_NULL
		if !ref($spec) && $spec eq $LOGGER_NULL;

	return $spec
		if blessed($spec) && $spec->isa('Log::Abstraction');

	if(ref($spec) eq 'ARRAY') {
		return Log::Abstraction->new({ %opts, array => $spec });
	}

	if(ref($spec) eq 'HASH') {
		return Log::Abstraction->new({ %opts, %$spec });
	}

	# Scalar: a logger name, file path, or other string identifier passed to L::A
	return Log::Abstraction->new({ %opts, logger => $spec });
}

# Purpose:   Build the ancestor chain needed for config-file discovery and env merging.
#            Uses the class's own MRO (DFS or C3) via mro::get_linear_isa, which is
#            more correct than a hardcoded DFS walk and handles diamond inheritance.
#            UNIVERSAL is added explicitly because mro::get_linear_isa does not include
#            it unless it appears in @ISA, yet Object::Configure supports universal.yml.
# Entry:     $class is a fully-qualified class name that has already been loaded.
# Exit:      Returns a list in base-first order: (UNIVERSAL, ..., GrandParent, Parent, Class).
#            Result is memoized in %_chain_cache; mro::get_linear_isa is not re-invoked
#            for classes already seen in this process.  The cache is valid for the process
#            lifetime because @ISA is stable after module load in normal Perl programs.
#            Algorithmic cost: O(N) first call; O(1) amortised on subsequent calls.
sub _get_inheritance_chain {
	my ($class) = @_;

	# Cache hit: return a copy of the stored list (caller may modify the returned list).
	return @{ $_chain_cache{$class} } if $_chain_cache{$class};

	my @mro = @{ mro::get_linear_isa($class) };

	# mro::get_linear_isa returns child-first; reverse to get base-first.
	# UNIVERSAL is implicit in Perl's type system but not always in the MRO list,
	# so append it when absent to ensure universal.yml is picked up.
	# List::Util::any is XS and short-circuits on first match -- faster than grep.
	push @mro, 'UNIVERSAL' unless any { $_ eq 'UNIVERSAL' } @mro;

	my @chain = reverse @mro;
	$_chain_cache{$class} = \@chain;   # store arrayref; return list copy below
	return @chain;
}

# Purpose:   Find a config file for a specific ancestor class using the same
#            naming convention as the primary config file (directory + extension).
# Entry:     $class is a fully-qualified class name.
#            $base_config_file is the primary config file path (provides dir and ext).
#            $config_dirs is an optional arrayref of additional search directories.
#            Does NOT modify elements of $config_dirs (trailing-slash removal uses a copy).
# Exit:      Returns a readable file path, or undef if nothing found.
#            Result (including undef for "not found") is memoized in %_find_cache, keyed
#            by (class, base_config_file, config_dirs-elements) joined with NUL bytes.
#            Subsequent calls with identical arguments skip all filesystem probes.
#            Algorithmic cost: O(extensions) syscalls first call; O(1) amortised.
sub _find_class_config_file {
	my ($class, $base_config_file, $config_dirs) = @_;

	# Build a NUL-separated cache key. NUL cannot appear in Linux file paths (the
	# pen-test suite confirms this: Perl's -r warns and returns undef for NUL paths).
	# Premise 1: configure(), the only public caller, croaks unless
	#            config_dirs is undef or an arrayref.
	# Premise 2: undef and [] both mean "no extra directories".
	# Conclusion: dereferencing $config_dirs // [] is safe, and undef and []
	#            share one cache entry.
	my @dirs = @{ $config_dirs // [] };

	my $cache_key = join("\0", $class, $base_config_file, @dirs);
	return $_find_cache{$cache_key} if exists $_find_cache{$cache_key};

	my $class_file = lc($class);
	$class_file =~ s/::/-/g;

	my ($base_vol, $base_dir_part, $base_name_ext) = File::Spec->splitpath($base_config_file);
	my (undef, $base_ext) = $base_name_ext =~ /^(.*?)(\.[^.]+)?$/;
	$base_ext //= '';
	my $base_dir = File::Spec->catpath($base_vol, $base_dir_part, '');

	# The primary file's directory is searched first, then each config_dirs entry.
	my @search_dirs = ($base_dir, @dirs);

	# First readable regular file wins; List::Util::first stops probing at the hit.
	my $found = first { -r $_ && -f $_ }
		map { _config_candidates($_, $class_file, $base_ext) } @search_dirs;

	# Cache stores undef for "not found"; callers must use exists, not defined.
	return ($_find_cache{$cache_key} = $found);
}

# Purpose:   List the paths at which one directory may hold a class's config file,
#            most-preferred first.  Shared by the primary-directory and config_dirs
#            searches in _find_class_config_file so the two cannot drift apart.
# Entry:     $dir is a directory, or '' meaning "relative to the current directory"
#            (what splitpath gives for a bare config_file such as 'app.yml').
#            $class_file is the class name in file form (e.g. 'my-base-class').
#            $ext is the primary file's extension, possibly ''.
# Exit:      Returns a list of distinct paths: $ext first, then @CONFIG_EXTENSIONS.
#            For $dir eq '' the paths are bare file names.  This matters:
#            File::Spec->catfile('', 'x.yml') is '/x.yml', which searched the root
#            directory, and a bare name keeps the primary file comparable with
#            the config_file string the caller passed in.
# Side:      None (no filesystem access).
sub _config_candidates {
	my ($dir, $class_file, $ext) = @_;

	my %seen;	# $ext may itself be .yml etc; skip the duplicate probe
	my @names = grep { !$seen{$_}++ } map { "${class_file}$_" } ($ext, @CONFIG_EXTENSIONS);

	return ($dir eq '') ? @names : map { File::Spec->catfile($dir, $_) } @names;
}

# Purpose:   Run as the forked watcher child.  Polls %_config_file_stats and
#            sends SIGUSR1 to the parent when any file changes.
# Entry:     $interval >= 1 (seconds). $callback is unused in the child (it runs
#            in the parent's SIGUSR1 handler).
# Exit:      Never returns; terminates via SIGTERM/SIGINT handlers.
# Side:      Modifies %_config_file_stats entries in the child's address space only.
sub _run_config_watcher {
	my ($interval, $callback, $parent_pid) = @_;

	# The process to notify.  enable_hot_reload() passes it ($$ before the
	# fork), because by the time the child runs the parent may already have
	# gone, and getppid() would then name init or a subreaper instead.
	$parent_pid //= getppid();

	# If the parent has gone, signalling it fails; don't die noisily in the child
	no autodie qw(kill);

	# SECURITY (S5): re-validate $interval in the child process.
	# If the parent's fork() fires before enable_hot_reload() applies its own guard
	# (race) or state is corrupted between fork and here, sleep(0) or sleep(-1) would
	# cause a busy-loop that saturates the CPU.  int() also prevents floating-point
	# values like 0.001 from reaching the kernel as a near-zero sleep.
	$interval = int($interval // $DEFAULT_INTERVAL);
	$interval = $DEFAULT_INTERVAL unless $interval > 0;

	# Let the kernel end the watcher on SIGTERM and SIGINT (their default
	# action), so the parent's END blocks and destructors never run here.
	# This used to be a Perl handler calling _exit, but Perl runs those only
	# between statements: a SIGTERM that arrived just before sleep() was not
	# handled until the sleep ended, so disable_hot_reload() waited its full
	# five seconds and then used SIGKILL (about one stop in ten).  A default
	# action takes effect at once, even in the middle of a system call.
	local $SIG{TERM} = $SIG_DEFAULT;
	local $SIG{INT}  = $SIG_DEFAULT;

	# enable_hot_reload() blocks both around the fork, so that neither can
	# reach the child before the lines above; deliver any that are pending
	POSIX::sigprocmask(POSIX::SIG_UNBLOCK(), _stop_signals()) unless $^O eq $OS_WINDOWS;

	while(1) {
		sleep($interval);

		# Once the parent has gone, getppid() changes (to init or a
		# subreaper).  Stop then: without this an orphaned watcher ran
		# forever, kept any pipe it inherited open (so whatever waits on
		# that pipe, such as a test harness, never finished), and sent its
		# next SIGUSR1 to whatever process had adopted it.
		POSIX::_exit(0) if getppid() != $parent_pid;

		my $changes_detected = 0;

		foreach my $config_file (keys %_config_file_stats) {
			# A missing file is recorded as undef rather than dropped from the
			# watch list, so a file that an editor deletes and re-creates is
			# still noticed when it comes back
			my $current_stat = -f $config_file ? stat($config_file) : undef;

			if(_file_changed($_config_file_stats{$config_file}, $current_stat)) {
				$_config_file_stats{$config_file} = $current_stat;
				$changes_detected = 1;
			}
		}

		if($changes_detected && $^O ne $OS_WINDOWS) {
			kill('USR1', $parent_pid);
		}
	}
}

# Purpose:   Decide whether a watched file differs from its last snapshot.
#            Split out of _run_config_watcher (which never returns) so the
#            comparison can be unit-tested without forking.
# Entry:     $old and $new are File::stat objects, or undef for "file absent".
# Exit:      Returns 1 if the file appeared, vanished, or any field in
#            @WATCHED_STAT_FIELDS differs; 0 otherwise (including absent->absent).
# Side:      None.
sub _file_changed {
	my ($old, $new) = @_;

	# Both present: compare fields.  Otherwise it changed iff exactly one is present.
	my $changed = ($old && $new)
		? any { $old->$_ != $new->$_ } @WATCHED_STAT_FIELDS
		: !$old != !$new;

	return $changed ? 1 : 0;
}

# Purpose:   Reload a single object's configuration from disk and update its fields.
#            Private properties (prefix '_') are intentionally skipped to avoid
#            clobbering internal bookkeeping set at construction time.
# Entry:     $obj must be a blessed reference with a {_config_file} or {_config_files} key.
# Exit:      Returns 1 if a config file was re-read and applied, false otherwise
#            (not blessed, no file, traversal refused, or unparsable file).
#            reload_config() uses this to count real reloads.
# Side:      Reads from disk. Calls $obj->_on_config_reload if the method exists.
sub _reload_object_config {
	my ($obj, $pass) = @_;

	return unless blessed($obj);

	my $original_class = ref($obj);
	(my $class = $original_class) =~ s/::/__/g;

	my $sources = _reload_sources($obj, $class);

	# SECURITY (S1 - path traversal): an attacker who modifies $obj->{_config_file}
	# (e.g., via a deserialization gadget or a malicious config merge) can redirect
	# hot-reload to read arbitrary system files.  Reject paths with ".." segments here
	# so that even a corrupted object cannot force a traversal read.  One bad path
	# refuses the whole reload: the object has been tampered with.
	# Must come BEFORE the -f check so traversal paths for non-existent files are also rejected.
	if(my $bad = first { _is_path_traversal($_->[0]) } @{$sources}) {
		carp(__PACKAGE__, ': _reload_object_config: refusing path with traversal sequences: ',
			$bad->[0]);
		return;
	}

	# A file deleted since it was loaded is skipped; its values stay on the object
	my @present = grep { -f $_->[0] } @{$sources};
	return unless @present;

	# This runs from a signal handler, so an oversized file is reported, not
	# fatal; the object keeps its current settings
	foreach my $source (@present) {
		if(my $size = _config_too_large($source->[0])) {
			carp(__PACKAGE__, ": _reload_object_config: $source->[0]: config file is too large ($size bytes; the limit is $MAX_CONFIG_FILE_SIZE bytes)");
			return 0;
		}
	}

	# Re-merge base-first, as configure() did, so edits to an ancestor's file or
	# universal.yml take effect too.  A file that cannot be read adds nothing.
	my $new_params;
	foreach my $source (@present) {
		my $settings = _source_settings(@{$source}, $pass) or next;
		$new_params = _deep_merge($new_params, $settings);
	}

	# A non-hash result means nothing could be read: leave the object alone
	return 0 unless $new_params;

	foreach my $key (keys %$new_params) {
		next if $key =~ /^_/;

		my $val = $new_params->{$key};

		# Only the exact 'logger' key is a logger spec ('logger.file' is a
		# plain value).  An undef logger is stored as-is.
		#   Premise 1: _build_logger returns 'NULL' unchanged for 'NULL'.
		#   Premise 2: it builds a default logger for undef, which is not
		#              what an explicit "logger: ~" in the file asks for.
		#   Conclusion: only undef needs its own branch; 'NULL' does not.
		if($key ne 'logger') {
			$obj->{$key} = $val;
		} elsif(defined $val) {
			_reconfigure_logger($obj, $key, $val);
		} else {
			$obj->{$key} = undef;
		}
	}

	$obj->_on_config_reload($new_params) if $obj->can('_on_config_reload');

	# Best effort: the new settings are already in place, so a broken log
	# sink must not turn a successful reload into a reported failure.
	# blessed() first: the logger may be the string 'NULL', and calling
	# ->can on a string would look up a package of that name.
	if(blessed($obj->{logger}) && $obj->{logger}->can('info')) {
		local $@;
		eval { $obj->{logger}->info("Configuration reloaded for $original_class"); 1 };
	}

	# Every failure returned 0 above, so reaching here means success
	return 1;
}

# Purpose:   List the files a hot reload re-reads for one object, each with
#            the section it is read with.
# Entry:     $obj is a blessed hashref; $class is its class in section form.
# Exit:      Returns an arrayref of [FILE, SECTION] pairs, base-first; empty
#            when the object names no file.
#            With _config_sections from configure() (same length as
#            _config_files), every file is re-read with its own section.
#            Without it (an object built by hand, or before 0.27), only the
#            most specific file is re-read, with the object's own section.
# Side:      None.
sub _reload_sources {
	my ($obj, $class) = @_;

	my ($files, $sections) = @{$obj}{qw(_config_files _config_sections)};

	# ref() eq 'ARRAY' already implies a true value, so no separate truth test
	if(ref($files) eq 'ARRAY' && @{$files}) {
		if(ref($sections) eq 'ARRAY' && @{$sections} == @{$files}) {
			return [ grep { $_->[0] } map { [ $files->[$_], $sections->[$_] ] } 0 .. $#{$files} ];
		}
		return $files->[-1] ? [ [ $files->[-1], $class ] ] : [];
	}

	my $file = $obj->{_config_file} || $obj->{config_file};
	return $file ? [ [ $file, $class ] ] : [];
}

# Purpose:   Read one file's settings for one section during a hot reload.
# Entry:     $file exists; $section is the section name (My__Class).
#            $pass is the hashref reload_config() shares between all objects
#            in one pass, or undef for a one-off call.
# Exit:      Returns the settings hashref, or undef if nothing usable was read.
# Side:      With $pass: keeps the parser in %_config_sources and refreshes it
#            at most once per pass (reload() on Config::Abstraction >= 0.44,
#            otherwise a new parser), so N objects sharing a file read it once.
#            Without $pass: always a new parser, and %_config_sources is not
#            touched.  A die from Config::Abstraction->new propagates (the
#            caller reports it); a failed reload() is reported here.
sub _source_settings {
	my ($file, $section, $pass) = @_;

	my $config;
	if($pass) {
		my $key = join("\0", $file, $section);
		$config = $_config_sources{$key};
		if(!$pass->{$key}++) {
			$config = _refresh_source($config, $file, $section);
			if($config) {
				$_config_sources{$key} = $config;
			} else {
				delete $_config_sources{$key};
			}
		}
	} else {
		$config = _refresh_source(undef, $file, $section);
	}

	return $config ? _section_settings($config, $section, {}) : undef;
}

# Purpose:   Bring a parser up to date with its file.
# Entry:     $config is the parser kept from an earlier pass, or undef.
# Exit:      Returns an up-to-date Config::Abstraction object, or undef.
#            An existing parser is refreshed in place with reload() when
#            Config::Abstraction has it; otherwise a new parser is built.
#            reload() keeps the old settings and dies if the file is now
#            broken: that is reported, and undef returned, so the file adds
#            nothing to this reload and is parsed afresh next time.
# Side:      Reads $file; may carp.
sub _refresh_source {
	my ($config, $file, $section) = @_;

	if($config && $_config_abstraction_can_reload) {
		local $@;
		return $config if eval { $config->reload(); 1 };
		carp("Warning: Can't load configuration from $file: $@");
		return;
	}

	return Config::Abstraction->new(
		config_file => $file,
		env_prefix  => "${section}__"
	);
}

# Purpose:   The one path-traversal test, shared by every guard.
# Entry:     $path is a defined string.
# Exit:      True if $path could reach a parent directory on this platform.
#            $^O is read at call time (not load time) so the Windows rules
#            can be tested on any platform by localising $^O.
# Side:      None.
sub _is_path_traversal {
	my ($path) = @_;

	return $path =~ ($^O eq $OS_WINDOWS ? $RE_PATH_TRAVERSAL_WIN32 : $RE_PATH_TRAVERSAL);
}

# Purpose:   Identify a file's current contents cheaply, for the cache.
# Entry:     $path is a file name (it may not exist).
# Exit:      Returns "DEV:INODE:SIZE:MTIME" (MTIME to sub-second precision
#            where the filesystem keeps it), or 'absent'.
# Side:      One stat() call.
sub _file_signature {
	my ($path) = @_;

	my @st = defined($path) ? Time::HiRes::stat($path) : ();

	return @st ? join(':', @st[0, 1, 7, 9]) : 'absent';
}

# Purpose:   Build the cache key for one config file read with one section.
# Entry:     $file is the path configure() is about to parse; $section is the
#            section name (My__Class), which is also the env_prefix stem.
# Exit:      Returns a 40-character hex SHA-1 of every input that can change
#            what Config::Abstraction returns for that file: both module
#            versions, the current directory and $0 (they decide which extra
#            base.*, local.* and script-named files are read), the file's
#            signature, every SECTION__* environment variable (any case), the variables
#            in @CACHE_ENV_VARS, the encryption key file's signature, and the
#            --SECTION__key=value arguments in @ARGV, in order.  Hashing keeps
#            keys short and keeps secrets (such as an encryption key) out of
#            the cache's key space.
# Side:      Reads %ENV, @ARGV and the filesystem; changes nothing.
sub _cache_key {
	my ($file, $section) = @_;

	my $prefix   = "${section}__";
	my $key_file = $ENV{"${prefix}ENCRYPTION_KEY_FILE"} // $ENV{'ENCRYPTION_KEY_FILE'};

	my @parts = (
		$CACHE_FORMAT, $VERSION, $Config::Abstraction::VERSION,
		Cwd::getcwd(), $0, $file, $section, _file_signature($file),
		# Case-insensitive, as Config::Abstraction matches them.  On Windows
		# %ENV reports every name in upper case, so a case-sensitive match
		# found none, and a changed variable left a stale entry in use.
		(map { "$_=$ENV{$_}" } sort grep { /\A\Q$prefix\E/i } keys %ENV),
		(map { "$_=" . ($ENV{$_} // '') } @CACHE_ENV_VARS),
		_file_signature($key_file),
		(grep { /\A--\Q$prefix\E[^=]*=/ } @ARGV),
	);

	return Digest::SHA::sha1_hex(join("\0", map { $_ // '' } @parts));
}

# Purpose:   Return a cached section's settings, if the entry is still valid.
# Entry:     $cache is the caller's get/set object; $key from _cache_key().
# Exit:      Returns a private copy of the settings hashref, or undef for a
#            miss, a malformed or older-format entry, or an entry for which
#            any file the original load read has changed since.
# Side:      Calls $cache->get.  A cache that dies is reported, not fatal:
#            configure() then parses the file as if there were no cache.
sub _cache_fetch {
	my ($cache, $key) = @_;

	my $entry;
	{
		local $@;
		if(!eval { $entry = $cache->get($key); 1 }) {
			carp(__PACKAGE__, ': cache get failed: ', $@);
			return;
		}
	}

	return unless ref($entry) eq 'HASH'
		&& ($entry->{format} // 0) == $CACHE_FORMAT
		&& ref($entry->{settings}) eq 'HASH'
		&& ref($entry->{files}) eq 'ARRAY';

	# The key covers the primary file; these are the other files that load
	# read (base.*, local.* and the like), each with its signature then
	return if any { _file_signature($_->[0]) ne $_->[1] } @{ $entry->{files} };

	# A copy: the merged result is handed to the caller's object, and must not
	# share structure with an entry that some caches return by reference
	return Storable::dclone($entry->{settings});
}

# Purpose:   Save a successfully read section to the cache.
# Entry:     $cache and $key as for _cache_fetch(); $config is the parser that
#            produced $settings.
# Exit:      Returns nothing.
# Side:      Calls $cache->set with a copy of $settings and the signature of
#            every file the parser read (Config::Abstraction::found(), 0.44 and
#            later; with an older one only the primary file, which the key
#            already covers, is checked).  A cache that dies is reported.
sub _cache_store {
	my ($cache, $key, $config, $settings) = @_;

	my @found = $config->can('found') ? @{ $config->found() // [] } : ();
	my $entry = {
		format   => $CACHE_FORMAT,
		settings => Storable::dclone($settings),
		files    => [ map { [ $_, _file_signature($_) ] } @found ],
	};

	local $@;
	eval { $cache->set($key, $entry); 1 }
		or carp(__PACKAGE__, ': cache set failed: ', $@);

	return;
}

# Purpose:   Enforce $MAX_CONFIG_FILE_SIZE before a config file is parsed.
# Entry:     $file is a path that exists (it has already passed -r or -f).
# Exit:      Returns the file's size in bytes if it exceeds the limit, else 0.
#            Character devices and directories report a small or zero size
#            (-s on /dev/urandom is 0) and so are not refused here.
# Side:      One stat() call; may set $! (callers localise it).
sub _config_too_large {
	my ($file) = @_;

	my $size = -s $file;

	return (defined($size) && $size > $MAX_CONFIG_FILE_SIZE) ? $size : 0;
}

# Purpose:   Ask Config::Abstraction for one section's settings, and insist on a
#            hashref.  Shared by every configure()/reload path so none of them
#            can merge a bad result: with no parser for a file's format,
#            Config::Abstraction 0.43 returns '' and _deep_merge, which returns a
#            non-hash overlay unchanged, would replace every setting with it.
# Entry:     $config is a Config::Abstraction object; $section is the class name
#            in section form (My__Class); $defaults is a hashref (may be {}).
# Exit:      Returns the settings hashref, or undef for any non-hash result.
# Side:      None beyond Config::Abstraction's own (it may read %ENV).
sub _section_settings {
	my ($config, $section, $defaults) = @_;

	my $settings = $config->merge_defaults(
		defaults => $defaults,
		section  => $section,
		merge    => 1,
		deep     => 1
	);

	return (ref($settings) eq 'HASH') ? $settings : undef;
}

# Purpose:   Replace the logger on an already-constructed object with one
#            built from a new config value (typically a YAML hashref).
#            Delegates to _build_logger so logger-creation logic lives in one place.
# Entry:     $obj is a blessed hashref. $key is the hash key to update (usually 'logger').
#            $logger_config is the new spec from the config file.
# Exit:      Returns nothing; updates $obj->{$key} in-place.
# Side:      May allocate a new Log::Abstraction instance.
sub _reconfigure_logger
{
	my ($obj, $key, $logger_config) = @_;
	my $carp_on_warn = $obj->{carp_on_warn} || 0;
	$obj->{$key} = _build_logger($logger_config, $carp_on_warn, $obj->{croak_on_error});
	return;
}

# Purpose:   Right-precedence deep merge of two hash references.
#            Scalar/arrayref values in $overlay replace those in $base entirely;
#            nested hashrefs are merged recursively.
# Entry:     Both args should be hashrefs (or undef/non-ref, handled gracefully).
# Exit:      Returns a new hashref; neither input is modified.
sub _deep_merge {
	my ($base, $overlay) = @_;

	return $overlay unless ref($base)    eq 'HASH';
	return $overlay unless ref($overlay) eq 'HASH';

	my $result = { %$base };

	foreach my $key (keys %$overlay) {
		if(ref($overlay->{$key}) eq 'HASH' && ref($result->{$key}) eq 'HASH') {
			$result->{$key} = _deep_merge($result->{$key}, $overlay->{$key});
		} else {
			$result->{$key} = $overlay->{$key};
		}
	}

	return $result;
}

# Clean up the watcher child and restore signal state on interpreter exit.
# With a guard, the restore happens in its DESTROY, which leaves alone a
# handler that other code installed on top of ours.  Without one (Windows,
# or state set up by hand) fall back to the explicit restore.
END {
	disable_hot_reload();
	if($_usr1_guard) {
		undef $_usr1_guard;
		$_original_usr1_handler = undef;
	} else {
		restore_signal_handlers();
	}
}

# Guard for our SIGUSR1 handler.  It exists exactly while the handler is
# installed; its DESTROY undoes the installation.
package Object::Configure::_Usr1Chain {  ## no critic (ProhibitMultiplePackages)
	# Entry: $handler is the coderef just put in $SIG{USR1}; $previous is
	#        what was there before it.
	sub new {
		my ($class, $handler, $previous) = @_;
		return bless { handler => $handler, previous => $previous }, $class;
	}

	# Put the previous handler back, but only if ours is still live.
	#   Premise 1: if $SIG{USR1} is no longer our coderef, other code replaced
	#              it after us, and may be chaining to us.
	#   Premise 2: overwriting that would silently cut its handler off.
	#   Conclusion: restore only when $SIG{USR1} is exactly our handler.
	# Runs at END and during global destruction, so it must not disturb $@,
	# $! or $? (the program's exit status).
	sub DESTROY {
		my ($self) = @_;

		local ($@, $!, $?);
		my $live = $SIG{USR1};
		if(ref($live) eq 'CODE' && ref($self->{handler}) eq 'CODE' && $live == $self->{handler}) {
			$SIG{USR1} = $self->{previous};
		}
		return;
	}
}

=head1 SEE ALSO

=over 4

=item * L<Config::Abstraction>

=item * L<Log::Abstraction>

=item * L<Test Dashboard|https://nigelhorne.github.io/Object-Configure/coverage/>

=back

=head1 LIMITATIONS

=over 4

=item * B<Global singleton state.> C<%_object_registry>, C<%_config_watchers>, and
C<%_config_file_stats> are package globals.  Two independent subsystems in the same
process share one hot-reload registry and one SIGUSR1 handler.  There is no
instance-level isolation.  A proper fix would wrap state in an object and allow
multiple independent C<Object::Configure> instances, but that would break the
existing constructor-call API (C<configure($class, \%params)>).

=item * B<Hot reload is UNIX-only.> SIGUSR1 does not exist on Windows.
All signal-related paths are guarded with C<$^O ne 'MSWin32'>, so the module
loads on Windows but silently skips hot-reload registration.

=item * B<configure() is a God function.> At about 280 lines it handles arg validation,
config-file discovery, MRO walking, multi-file merging, caching, env-var merging,
logger creation, and hot-reload bookkeeping.  Future versions should decompose this into
smaller, independently testable units.

=item * B<_deep_merge reimplements CPAN.> L<Hash::Merge::Simple> or L<Hash::Merge>
provide tested, feature-complete deep merge.  The internal C<_deep_merge> is 15
lines and correct for the current use, but does not handle arrayrefs (they are
replaced wholesale, not merged).  If array-merge semantics are ever needed, switch
to a CPAN module.

=item * B<No encapsulation enforcement.> Private helpers (C<_build_logger>,
C<_get_inheritance_chain>, etc.) are accessible to any caller.  L<Sub::Private>
(enforce mode) would make accidental external use a compile-time error.  It is not
added here to avoid a smoker dependency on a less-common module.

=item * B<configure() signature is positional, instantiate() is named.>  The two
public constructors have inconsistent calling conventions.  Normalising them to named
args would require a deprecation cycle.

=item * B<mro::get_linear_isa and UNIVERSAL.>  Perl's C<mro::get_linear_isa> does
not include C<UNIVERSAL> in its output unless C<UNIVERSAL> appears explicitly in
C<@ISA>.  This module appends C<UNIVERSAL> manually so that C<universal.yml> is
always discovered.  If a future Perl version changes this behaviour the guard
(C<any { $_ eq 'UNIVERSAL' }>) remains correct.

=item * B<Hot reload does not re-apply caller values or environment-only
settings.>  It re-merges the object's config files (each still honours its
environment variables), but the values passed to C<configure()> and settings
that came only from environment variables, with no file, are not
re-evaluated.

=item * B<Hot reload keeps one parser per file in memory.>  For as long as a
registered object uses a file, its parsed contents stay in memory, so that
later reloads can refresh it in place.

=item * B<The config file cache cannot see new files.>  A C<cache> entry is
checked against every file its load read, but not against files that did not
exist then.  See L</Caching parsed config files>.

=item * B<Keys removed from a config file stay on the object.>  Reload only adds
and overwrites keys; it never deletes a key that has disappeared from the file.

=item * B<The watcher sees only files known when it was forked.>
C<%_config_file_stats> is copied into the child by C<fork()>.  Files first loaded
by a C<configure()> call made after C<enable_hot_reload()> are not watched until
you call C<disable_hot_reload()> and C<enable_hot_reload()> again.

=item * B<Change detection is stat-based.>  The watcher compares mtime, size and
inode.  An edit that keeps all three the same (same size, within the same
second, rewritten in place) is not detected.  Content hashing would close this
gap at the cost of reading every file on every poll.

=item * B<File formats depend on optional parsers.>  L<Config::Abstraction>
loads the parser for each format only if it is installed.  Without one, a file
in that format is skipped with a warning (see L</configure($class, \%params)>);
nothing crashes, but its settings are not applied.  Install L<YAML::XS> for
YAML files.  (With L<Config::Abstraction> 0.43, C<.json> files are also misread
when L<YAML::XS> is missing.)

=item * B<Messages are English only.>  Error and warning texts are fixed strings;
there is no i18n layer.  Callers matching on them should match the stable prefix
(for example C<path traversal> or C<must be a hash reference>).

=back

=head1 DESIGN NOTES

Several checks were removed because earlier code already guarantees their
outcome.  Each rests on a short argument, repeated next to the code:

=over 4

=item * B<No sort of the files to load.>  If the class's ancestors are found
child-first and each one is put at the I<front> of the list, then the list is
base-first.  The primary file belongs to the class itself and is added last.
So the list is already in load order.

=item * B<The primary file is never checked for duplicates.>  If the search
for ancestor files skips any path equal to C<config_file>, then C<config_file>
can never already be in the list.  So only its readability is tested.

=item * B<config_dirs is not re-checked by the private helpers.>  If
C<configure()> refuses anything but C<undef> or an arrayref, then the
helpers can treat C<config_dirs // []> as a list without testing its type.

=item * B<On reload, only an undef logger is special.>  The logger builder
already returns C<'NULL'> unchanged, so only C<undef> needs its own branch.

=back

These are checked one partition at a time by F<t/logic.t>.

=head1 SUPPORT

Please report bugs and feature requests at:

=over 4

=item * RT (CPAN bug tracker): L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=Object-Configure>

or by e-mail: C<bug-object-configure at rt.cpan.org>

=item * GitHub issues: L<https://github.com/nigelhorne/Object-Configure/issues>

=back

You will be notified automatically of progress on your report.

    perldoc Object::Configure

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 FORMAL SPECIFICATION

You do not need this section to use the module.  It describes each public
function precisely, in a notation based on Z, for people who want to check
the implementation or write tests against it.

How to read it:

=over 4

=item * C<Pre-condition> must be true when the function is called;
C<Post-condition> is then true when it returns.

=item * C<x@pre> is the value of C<x> before the call; C<x@post> (or plain
C<x> in a post-condition) is its value after.

=item * C<(+)> is the merge described in L</Nested settings are merged; lists
are replaced>: the right-hand side wins.

=item * C<#s> is the number of elements in C<s>; C<dom> and C<ran> are the
keys and the values of a mapping.

=back

=head2 configure

    configure: Class x Params -> ConfigHash

    Given:
    - C: set of all class names
    - P: set of all parameter hashes
    - F: set of all file paths
    - H: set of all configuration hashes

    State:
    - ConfigFiles: F -> H (maps file paths to configuration content)
    - EnvVars: String -> String (environment variables)
    - InheritanceChain: C -> seq C (ordered sequence of ancestor classes)

    Pre-condition:
    forall class in C, params in P:
        class != empty
        (params.config_file != empty =>
            (exists dir in params.config_dirs: readable(dir/params.config_file))
            OR readable(params.config_file))

    Post-condition:
    forall result in H:
        result = params
                 (+) (merge f in InheritanceConfigFiles(class): ConfigFiles(f))
                 (+) (merge v in RelevantEnvVars(class): v)
        result.logger in Log::Abstraction
        (forall k in dom params:
            (params(k) in CodeRef OR blessed(params(k))) => result(k) = params(k))

    where (+) denotes hash merge with right-precedence, and
          InheritanceConfigFiles(class) is ordered
              universal.yml, ancestors base-first, primary config_file
          (so the order of priority, lowest first, is: params, UNIVERSAL,
          ancestors, the primary file, environment variables)

    With params.cache = c (an object with get and set):
        for each file f read with section s:
            let k = SHA1(Inputs(f, s))
            Settings(f, s) = copy(c.get(k).settings)
                                 if c.get(k) is a valid entry and
                                    forall (g, sig) in c.get(k).files:
                                        signature(g) = sig
                           = parse(f, s), then c.set(k, entry)   otherwise
        so result is the same as without c, unless a file that did not
        exist when k was stored has appeared since (see LIMITATIONS).

=head2 instantiate

    instantiate: Params -> Object

    Given:
    - P: set of all parameter hashes
    - C: set of all class names
    - O: set of all objects

    Pre-condition:
    forall params in P:
        params.class in C
        params.class.can('new')

    Post-condition:
    forall result in O:
        exists config in H:
            config = configure(params.class, params)
            result = params.class.new(config)
            (config._config_file != empty AND blessed(result) != empty =>
                result in _object_registry(params.class))
            (blessed(result) = empty =>
                result NOT in _object_registry(params.class))

=head2 enable_hot_reload

    enable_hot_reload: Interval x Callback -> PID

    Given:
    - I: set of positive integers (intervals in seconds)
    - CB: set of code references
    - PID: set of process identifiers

    State:
    - _config_watchers: {pid: PID, callback: CB}
    - _config_file_stats: F -> Stat

    Pre-condition:
    forall interval in I, callback in CB union {empty}:
        interval >= 1
        _config_watchers = empty
        OS != 'MSWin32'

    Post-condition:
    forall result in PID:
        result > 0
        _config_watchers.pid = result
        _config_watchers.callback = callback
        $SIG{USR1} = reload_config_handler
          -- installed as by register_object() if it was not already
        (forall t in Time:
            (t mod interval = 0) =>
                (exists f in dom _config_file_stats:
                    (mtime(f), size(f), inode(f)) !=
                        (mtime, size, ino)(_config_file_stats(f))
                    OR exists(f) != exists@fork(f) =>
                        send_signal(SIGUSR1, parent_process)))
        (parent_process = $$@pre, fixed at the fork; once
         getppid() != parent_process the watcher exits, so
         no signal is ever sent to any other process)

    On Windows: result = empty and the state is unchanged.
    If _config_watchers != empty@pre: result = empty and the state is
    unchanged (idempotent).

=head2 disable_hot_reload

    disable_hot_reload: () -> ()

    State:
    - _config_watchers: {pid: PID, callback: CB}

    Pre-condition:
    true

    Post-condition:
    _config_watchers = empty
    (forall p in PID:
        p = _config_watchers.pid@pre =>
            NOT alive(p))

=head2 reload_config

    reload_config: () -> N

    State:
    - _object_registry: C -> seq ObjectRef
    - ConfigFiles: F -> H

    Pre-condition:
    true

    Post-condition:
    forall result in N:
        result = |{obj in flatten(ran _object_registry) |
                   obj != empty
                   Merged(obj) != empty}|
        (forall obj in flatten(ran _object_registry):
            obj != empty AND Merged(obj) != empty =>
                (forall k in dom Merged(obj):
                    k NOT in PrivateKeys =>
                        obj(k)@post = Merged(obj)(k)))
        dom _config_sources@post =
            {(f, s) | exists obj live: (f, s) in Sources(obj), f exists}

    where PrivateKeys = {k | k starts with '_'}
          Sources(obj) = zip(obj._config_files, obj._config_sections)
                         if both present and of equal length,
                         else <(last(obj._config_files) or obj._config_file,
                                 section(class(obj)))>
          Merged(obj)  = (+) over (f, s) in Sources(obj), f exists, base-first:
                             Section(ConfigFiles(f), s)
          and each (f, s) is read at most once per call

=head2 register_object

    register_object: C x O -> ()

    Given:
    - C: set of class names
    - O: set of blessed objects
    - OR: C -> seq WeakRef(O) (object registry)

    State:
    - _object_registry: OR
    - _original_usr1_handler: SignalHandler union {empty}
    - $SIG{USR1}: SignalHandler

    Pre-condition:
    forall class in C, obj in O:
        class != empty
        obj != empty
        blessed(obj) != empty

    Post-condition:
    forall class in C, obj in O:
        exists ref in _object_registry(class):
            weak(ref) = obj
        (forall live o registered under class: o in ran _object_registry(class))
        #_object_registry(class) <= max(64, 2 * #live(class)) + 1
          -- dead entries are pruned when the list doubles (amortised O(1))
        (_original_usr1_handler = empty@pre =>
            (_original_usr1_handler@post = $SIG{USR1}@pre
             $SIG{USR1}@post = reload_config_handler))

    Daisy chain (each delivery of SIGUSR1 to reload_config_handler h):
        let p = _original_usr1_handler (or, once cleared, $SIG{USR1}@install)
        h(sig) = reload_config(); callback(); call(p, sig)
        where call(p, sig) = p(sig)             if p in CodeRef
                           = (main::p)(sig)     if p names a defined sub
                           = skip               if p in {DEFAULT, IGNORE}
                           = warn               otherwise
        and failures in reload_config() and callback() are caught, so
        call(p, sig) happens exactly once per delivery.

    Teardown (guard DESTROY, at END):
        $SIG{USR1}@pre = h  =>  $SIG{USR1}@post = $SIG{USR1}@install
        $SIG{USR1}@pre != h =>  $SIG{USR1}@post = $SIG{USR1}@pre

=head2 restore_signal_handlers

    restore_signal_handlers: () -> ()

    State:
    - _original_usr1_handler: SignalHandler union {empty}
    - $SIG{USR1}: SignalHandler

    Pre-condition:
    true

    Post-condition:
    _config_watchers@post = empty
    (forall p: p = _config_watchers.pid@pre => NOT alive(p))
    $SIG{USR1}@post = _original_usr1_handler@pre
    _original_usr1_handler@post = empty

=head2 get_signal_handler_info

    get_signal_handler_info: () -> InfoHash

    Given:
    - IH: set of all info hashes

    State:
    - _original_usr1_handler: SignalHandler union {empty}
    - $SIG{USR1}: SignalHandler union {empty}
    - _config_watchers: {pid: PID, callback: CB}

    Pre-condition:
    true

    Post-condition:
    forall result in IH:
        result.original_usr1 = _original_usr1_handler
        result.current_usr1 = $SIG{USR1}
        result.hot_reload_active = (_original_usr1_handler != empty
                                    and $^O != 'MSWin32')
        result.watcher_pid = _config_watchers.pid

=head1 STATE DIAGRAM

Object::Configure keeps one set of hot-reload state for the whole process.
It depends on two things: whether Object::Configure's C<SIGUSR1> handler is
installed (the "handler"), and whether the background process started by
C<enable_hot_reload()> is running (the "watcher").  The watcher only runs
while the handler is installed, so there are three states, plus a
short-lived RELOADING state while a signal is being handled.  Use
C<get_signal_handler_info()> to see the current state.

                     register_object() (first call)
     +--------------+ ----------------------------> +--------------+
     | S0 IDLE      |                               | S1 HANDLER   |
     | no handler   | <---------------------------- | no watcher   |
     | no watcher   |   restore_signal_handlers()   |              |
     +--------------+                               +--------------+
        |        ^                                     |   ^     |
        |        |                             enable_ |   |     | SIGUSR1
        |        | restore_signal_handlers()   hot_    |   |     | (sent by
        |        | (stops the watcher too)     reload()|   |     | kill)
        |        |                                     v   |     v
        |        |                                  +--------------+
        |        +--------------------------------- | S2 WATCHING  |
        +-----------------------------------------> | handler and  |
          enable_hot_reload() (installs the         | watcher      |
          handler, then forks the watcher)          +--------------+
                                                       |   ^  disable_hot_reload()
                    a config file changes:             |   |  goes back to S1
                    the watcher sends SIGUSR1          v   |
                                                  +--------------+
                                                  | R RELOADING  |  handler returns:
                                                  | (in handler) |  back to S1 or S2
                                                  +--------------+

=head2 Transitions

    FROM     TRIGGER                          TO       ACTIONS / SIDE EFFECTS
    -------  -------------------------------  -------  --------------------------------
    S0       register_object(), first call    S1       saves $SIG{USR1}; installs the
                                                       handler; creates the guard;
                                                       adds a weak reference to the
                                                       registry
    S1, S2   register_object()                same     adds a weak reference; removes
                                                       dead ones when the class's list
                                                       has doubled
    S0       enable_hot_reload()              S2       installs the handler as above
                                                       (no object needed), then forks
                                                       the watcher
    S1       enable_hot_reload()              S2       forks the watcher
    S2       enable_hot_reload()              S2       nothing (already watching)
    S2       disable_hot_reload()             S1       SIGTERM to the watcher; SIGKILL
                                                       after 5 seconds; waits for it
    S0, S1   disable_hot_reload()             same     nothing
    S1       restore_signal_handlers()        S0       puts the saved handler back in
                                                       $SIG{USR1}; releases the guard
    S2       restore_signal_handlers()        S0       stops the watcher (as
                                                       disable_hot_reload()), then as
                                                       from S1
    S1, S2   SIGUSR1 (watcher or kill)        R        see RELOADING below
    R        handler finishes                 S1/S2    back to the state it came from
    S1, S2   other code assigns $SIG{USR1}    same*    *our handler is no longer live:
                                                       reloads stop unless that code
                                                       calls ours, and the watcher's
                                                       signals go to that code (if it
                                                       sets 'DEFAULT', a signal ends
                                                       the program); at program end
                                                       its handler is kept
    any      reload_config(), called directly same     step 1 of RELOADING only: every
                                                       registered object is re-read;
                                                       the callback and the previous
                                                       handler are not called
    any      configure() reads a file         same     the file is remembered; a
                                                       watcher started LATER checks it
    S2       the program dies without END     (end)    the watcher notices within one
             (e.g. POSIX::_exit, SIGKILL)              interval and exits by itself
    any      program END                      (end)    watcher stopped as by
                                                       disable_hot_reload(); then the
                                                       saved handler is put back, but
                                                       only if ours is still installed

On Windows there is no C<SIGUSR1>, so the process stays in S0:
C<register_object()> only saves C<$SIG{USR1}> (so that
C<restore_signal_handlers()> is safe), C<enable_hot_reload()> returns without
starting a watcher, and C<get_signal_handler_info()> reports
C<hot_reload_active> as false.

RELOADING runs these steps, in this order, once per signal:

=over 4

=item 1. C<reload_config()>: re-read every registered object's files and
update the object's settings.  A failure is reported with C<carp>.

=item 2. The C<callback> given to C<enable_hot_reload()>, if any.  A
failure is reported with C<carp>.

=item 3. The handler that was in C<$SIG{USR1}> before Object::Configure's,
if it is code or the name of a sub.  This step always runs.

=back

=head2 Life cycle of a registered object

    [ made by configure() + bless, or by instantiate() ]
          |
          | register_object()   (instantiate() calls it for you when
          v                      a config file was loaded)
    +------------------+   reload_config()   +--------------------------+
    | REGISTERED       | ------------------> | UPDATED IN PLACE         |
    | weak reference   | <------------------ | keys not starting with _ |
    | in the registry  |      (returns)      | set from its files       |
    +------------------+                     +--------------------------+
          |
          | the program drops its last reference to the object
          v
    +------------------+   next reload_config(), or a register_object()
    | FREED            |   for the same class once its list has doubled
    | dead reference   | ---------------------------------------------> removed
    +------------------+

=head1 LICENCE AND COPYRIGHT

Copyright 2025-2026 Nigel Horne.

Usage is subject to GPL2 licence terms.
If you use it, please let me know.

=cut

1;
