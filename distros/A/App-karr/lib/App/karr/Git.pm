# ABSTRACT: Git operations for karr sync (native via Git::Native + libgit2, with a git-CLI transport fallback)

package App::karr::Git;
our $VERSION = '0.700';
use strict;
use warnings;
use Path::Tiny qw( path );
use Try::Tiny;
use IPC::Open3 qw( open3 );
use POSIX qw( WNOHANG );
use Scalar::Util qw( blessed );
use Time::HiRes ();
use Git::Libgit2 qw(
    GIT_ELOCKED
    GIT_OPT_SET_SERVER_CONNECT_TIMEOUT
    GIT_OPT_SET_SERVER_TIMEOUT
);
use Git::Libgit2::FFI ();
use App::karr::Error qw( clean_error strip_userinfo );
use App::karr::Home qw( home_dir );
use App::karr::Encoding qw(
    BOARD_ENCODING_VERSION
    to_octets from_octets yaml_dump yaml_load json_decode repair_mojibake
);
use App::karr::ActivityLog;
use App::karr::Config;
use Git::Native;
use Git::Native::Signature;
use Git::Native::Credential;
use App::karr::Task;


sub new {
    my ( $class, %args ) = @_;
    return bless {
        dir => $args{dir} // '.',
    }, $class;
}


sub dir {
    my ($self) = @_;
    return path( $self->{dir} );
}


# The libgit2 exception text from the most recent remote operation that failed
# (fetch/push/pull). Native operations have no shell exit code, so callers
# report this instead of $?. When the git-CLI transport fallback ran (see
# _cli_transport below), this instead carries the real git-CLI stderr.
#
# Handed out without the userinfo of any URL in it (k342): every reader prints
# or stores it, and a pull's "unable to access 'https://user:TOKEN@host/'" is
# the same secret a push's is. git cuts the userinfo at the first "@", so a
# password with a raw one in it left its tail behind. Stripped here, on the
# way out, so no record site can forget it; the classifiers inside this file
# read the raw $self->{_last_error} and are unchanged.
sub last_error {
    my ($self) = @_;
    return strip_userinfo( $self->{_last_error} );
}


# Ref writes and deletes performed in this process. App::karr::SyncGuard reads
# it on the die path -- where no push has succeeded by definition -- to tell
# "the command died before writing anything" (nothing to push, stay quiet)
# apart from "local refs changed and never reached the remote" (say so).
#
# Deliberately a package scalar rather than per-object state. The guard reads
# the count from DESTROY during global destruction, and perl tears that phase
# down in two passes: sv_clean_objs() destroys every blessed object first, then
# sv_clean_all() frees everything else. So when DESTROY runs, another object may
# already be gone while a plain non-object SV like this one is still intact.
# Reading the count off $git made the quiet/loud decision a coin flip -- over 60
# identical runs of one failing command $git was still there 52 times and
# already reaped 8, so 13% of plain usage errors printed sync advice for a
# board that had never been written to (#34).
our $WRITES = 0;

sub pending_writes {
    return $WRITES;
}


# ----- Native repository handle (lazy) -----

# libgit2 is reached through FFI::Platypus, and both its type parser and
# FFI::CheckLib's library-search tables are package-level state. Perl frees
# that state during global destruction in no defined order, and re-entering it
# there does not fail cleanly: FFI::CheckLib re-runs its search against
# already-undefined globals and FFI::Platypus::TypeParser::Version1::parse
# recurses without bound, allocating around 700 MB/s until the machine is out
# of memory (#34 -- observed at 53 GB RSS on a 62 GB box, killable only from
# outside).
#
# karr is built to be driven by unattended agents, so that failure mode is not
# survivable. _repo and is_repo are the gate: every native operation reachable
# from a teardown path goes through them, and every caller already treats a
# false _repo as "no usable repository", so the runaway degrades into an
# ordinary failure with last_error set. (validate_helper_ref calls libgit2
# directly, but nothing destroys helper refs during teardown.)
sub _in_global_destruction {
    return ${^GLOBAL_PHASE} eq 'DESTRUCT' ? 1 : 0;
}

sub _repo {
    my ($self) = @_;
    if ( _in_global_destruction() ) {
        $self->{_last_error} =
            'refused: libgit2 is not re-entrant during global destruction';
        return undef;
    }
    return $self->{_repo} if $self->{_repo};
    return undef unless $self->is_repo;
    $self->{_repo} = Git::Native->open_ext( $self->dir->stringify );
    _apply_native_transport_timeouts();
    $self->_apply_ca_bundle;
    return $self->{_repo};
}

# The Windows and macOS binaries carry a CA bundle (build-binary.sh), because
# their libgit2 finds no CA store there and HTTPS would otherwise work only
# through the git CLI fallback. A store the user names -- for OpenSSL in the
# environment, or for git in its environment or config -- wins: the bundle is
# not set, and the CLI route takes HTTPS with that store. The setting is global
# to libgit2, so once per process.
my $CA_BUNDLE_APPLIED;

sub _apply_ca_bundle {
    my ($self) = @_;
    $self->_set_ca_bundle unless $CA_BUNDLE_APPLIED++;
    return;
}

sub _set_ca_bundle {
    my ($self) = @_;
    return unless $^O eq 'MSWin32' || $^O eq 'darwin';
    return if grep { defined && length } @ENV{qw( SSL_CERT_FILE SSL_CERT_DIR )};
    # Only a packed binary has the file on @INC; a perl install stays untouched.
    my ($bundle) = grep { -f } map { "$_/karr-cacert.pem" } grep { !ref } @INC;
    return unless defined $bundle;
    return if $self->_git_names_ca_store;

    # A refusal (-1) or a Git::Libgit2 without the call leaves HTTPS where it
    # was: the CLI fallback takes it.
    eval {
        Git::Libgit2::FFI::git_libgit2_opts_str_str(
            Git::Libgit2::GIT_OPT_SET_SSL_CERT_LOCATIONS(), $bundle, undef );
    };
    return;
}

# Whether git has a CA store of its own configured: GIT_SSL_CAINFO,
# GIT_SSL_CAPATH, or http.sslCAInfo / http.sslCAPath, the http.<url>.* forms
# included. Asked of git itself, which knows every file it reads; without git
# there is nothing configured for it.
sub _git_names_ca_store {
    my ($self) = @_;
    return 1 if grep { defined && length } @ENV{qw( GIT_SSL_CAINFO GIT_SSL_CAPATH )};
    my $run = $self->_run_git( 'config', '--get-regexp',
        '^http\\.(.*\\.)?sslca(info|path)$' );
    return $run->{failure} eq '' && $run->{status} == 0 ? 1 : 0;
}

# KARR_TRANSPORT_TIMEOUT used to bound _cli_transport and nothing else, and the
# CLI only ever runs after the native transport has returned -- so it bounded
# the one path that could not hang while leaving the one that could unbounded.
# A peer that completes the TCP handshake and then never speaks kept every karr
# command in a blocking read inside libgit2 forever (#170; measured at 300 s
# with no end in sight, the process asleep at ~1.8% CPU). No callback fires in
# that state, so nothing on the Perl side can interrupt it -- a Perl signal
# handler is not delivered while the interpreter sits in a C call.
#
# libgit2 1.8 grew two globals for exactly this. They are milliseconds, and 0
# means no limit, which is what KARR_TRANSPORT_TIMEOUT=0 already meant, so one
# knob now governs both transports. As a bound this is weaker than the CLI's:
# there the timeout is the whole run's wall clock, here it is one read or
# write, so nothing that finishes under the CLI rule can fail under this one.
#
# git_libgit2_opts mutates process-global libgit2 state, not the repository
# (the same story Git::Native->set_config_search_path tells about
# GIT_OPT_SET_SEARCH_PATH), hence a package-level latch rather than per-object
# state. It is keyed on the value so a caller that changes the environment
# mid-process -- tests do -- is not answered from a stale global.
#
# Every transport libgit2 speaks honours these, ssh:// included -- from 1.9.3
# up. Below that the ssh reads went through a libssh2 loop that retried past
# the socket timeout, so a peer that accepted the connection and then went
# quiet hung the native path with no deadline in sight (measured: still
# blocked after 75 s -- #174). karr answers that through the dependency rather
# than through a version test here: cpanfile requires an Alien::Libgit2 whose
# pkg-config floor is 1.9.3, so the broken half is not a library karr runs on.
# Measured on 1.9.3 against a silent listener: a native ssh:// ref listing
# comes back at the configured timeout (1.5 s -> 1.51 s).
my $NATIVE_TRANSPORT_TIMEOUT;

sub _apply_native_transport_timeouts {
    my $seconds = _transport_timeout();
    return if defined $NATIVE_TRANSPORT_TIMEOUT
        && $NATIVE_TRANSPORT_TIMEOUT == $seconds;
    return _set_native_transport_timeouts($seconds);
}

# The same write without the latch check, for the one caller whose budget is
# not the transport's: remote_has_board lowers the globals to the probe's share
# for one call and puts them back through _apply_native_transport_timeouts
# afterwards. The latch is updated here so the restore is a no-op when the two
# values coincide.
sub _set_native_transport_timeouts {
    my ($seconds) = @_;

    # A sub-millisecond budget must not round down to 0 -- that is libgit2's
    # "no limit", the exact opposite of what was asked for.
    my $ms = int( $seconds * 1000 );
    $ms = 1 if $seconds > 0 && $ms < 1;

    # Both options were appended to libgit2's option enum in 1.8. An older
    # library answers -1 ("invalid option") and does nothing, leaving the
    # native transport as unbounded as it was before. cpanfile's floor is
    # 1.9.3, well above that, and it holds even where the system library is
    # older -- Debian bookworm's 1.5.1, which karr's own CI installs, is
    # rejected by Alien::Libgit2's pkg-config check and replaced by a source
    # build. So this is only reachable by forcing an older library in on
    # purpose, and a warning would not be worth it there either: it would fire
    # for purely local work, where no socket is involved and nothing can hang,
    # and the CLI fallback still bounds the one path that reaches a network.
    Git::Libgit2::FFI::git_libgit2_opts_int( $_, $ms )
        for GIT_OPT_SET_SERVER_CONNECT_TIMEOUT, GIT_OPT_SET_SERVER_TIMEOUT;

    $NATIVE_TRANSPORT_TIMEOUT = $seconds;
    return;
}

sub signature_identity {
    my ($self) = @_;
    return (
        name  => $self->git_user_name  || 'karr',
        email => $self->git_user_email || 'karr@localhost',
    );
}


# The identity is read from git config once per process. The timestamp is not,
# and that is the point: libgit2 stamps a signature at the moment the
# git_signature is allocated, so a signature cached for the life of the process
# made every commit it ever wrote carry the time of the first one. In a
# short-lived CLI run that is invisible; in a long-running driver
# (karr-foundation draining boards for hours) every ref it wrote was
# backdated to process start.
#
# App::karr::Lock reads exactly this timestamp back -- via commit_time below --
# to decide whether a lock is stale, so a cached one would have made every lock
# taken by a long-running agent look expired the instant it was written (#45).
sub _signature {
    my ($self) = @_;
    unless ( $self->{_sig_identity} ) {
        $self->_repo or return;
        $self->{_sig_identity} = { $self->signature_identity };
    }
    return Git::Native::Signature->new(
        %{ $self->{_sig_identity} },
        when   => time,
        offset => 0,
    );
}

# Committer time of the commit a ref points at, as a Unix epoch. Takes the OID
# rather than the ref name so the caller can judge the age of the same revision
# it is about to guard a compare-and-swap against: reading the ref a second time
# here would let it move in between, and a lock steal decided on one revision
# but applied to another silently evicts a live holder.
sub commit_time {
    my ( $self, $oid ) = @_;
    return undef unless defined $oid && length $oid;
    my $repo = $self->_repo or return undef;
    return try { $repo->commit($oid)->time } catch { undef };
}


# ----- Repo discovery -----

sub is_repo {
    my ($self) = @_;
    return 0 if _in_global_destruction();
    my $ok = try {
        # open_ext walks up to find a .git; throws on miss.
        Git::Native->open_ext( $self->dir->stringify );
        1;
    } catch { $self->{_last_error} = _error_text($_); 0 };
    return $ok;
}


sub repo_root {
    my ($self) = @_;
    my $repo = $self->_repo or return undef;
    # workdir is undef for bare repos; in that case fall back to gitdir.
    my $root = $repo->workdir // $repo->gitdir;
    $root =~ s{/+\z}{};
    return path($root);
}


# ----- Working-tree file status -----

# libgit2's status flags. A path git carries in the index or HEAD reports
# anything *except* these two: GIT_STATUS_WT_NEW is "untracked" and
# GIT_STATUS_IGNORED is "untracked and matched by a .gitignore rule". An
# unmodified tracked file reports GIT_STATUS_CURRENT (0), and ignore rules do
# not apply to tracked files.
use constant GIT_STATUS_WT_NEW  => 0x0080;
use constant GIT_STATUS_IGNORED => 0x4000;

# Resolve $path to a string relative to the WORK TREE ROOT -- repo_root, never
# ->dir. That is the form status_for_path (is_tracked), the index
# (is_tracked_under) and a git-CLI pathspec all want: root-relative with /
# separators, exactly as `git ls-files` prints them. The two happen to be the
# same string whenever ->dir is the root, which is all BoardDiscovery ever
# builds, so a consumer that resolves from ->dir instead looks correct until
# something constructs this class on a subdirectory (#113). Every route below
# therefore resolves from the root: libgit2 does so by itself, and _run_git is
# pinned to it.
#
# The root itself is `.`, which is a pathspec git understands but NOT a path
# the index can hold -- entries are stored as `tasks/a.md`, never `./tasks/a.md`
# (#114). A consumer that asks the index has to spell that case out.
#
# Both ends go through the containing directory -- the path itself may not
# exist yet -- so a symlinked work tree does not make every path look like it
# escapes. Undef when the repo has no work tree, or $path resolves outside it.
sub _relative_to_root {
    my ( $self, $path ) = @_;
    my $root = $self->repo_root or return undef;
    $path = path($path)->absolute;
    my $parent = try { $path->parent->realpath } catch { undef } or return undef;
    my $base   = try { $root->realpath }        catch { $root };
    my $rel    = $parent->child( $path->basename )->relative($base)->stringify;
    return undef if $rel =~ m{\A\.\.(?:/|\z)};   # outside the work tree
    return $rel;
}

sub is_tracked {
    my ( $self, $file ) = @_;
    my $repo = $self->_repo or return 0;
    my $rel  = $self->_relative_to_root($file);
    return 0 unless defined $rel;

    # Throws GIT_ENOTFOUND for a path git has never heard of and that is not on
    # disk either; that is simply "not tracked".
    my $status = try { $repo->status_for_path($rel) } catch { undef };
    return 0 unless defined $status;
    return $status & ( GIT_STATUS_WT_NEW | GIT_STATUS_IGNORED ) ? 0 : 1;
}


sub is_tracked_under {
    my ( $self, $path ) = @_;
    my $rel = $self->_relative_to_root($path);
    return 0 unless defined $rel;

    # Answers against the index and against $path as a prefix, neither of
    # which is_tracked above can do. libgit2's status_for_path takes one file
    # and, being a working-tree comparison, cannot see a path git tracks but
    # that is currently missing from disk -- rm'd, not yet committed (#104).
    # The index carries the entry either way, and Git::Native::Index asks it as
    # a path question: the exact entry first, then "$rel/" as a prefix, so a
    # directory answers for everything below it without `tasks` being answered
    # by a tracked `tasksfoo.txt` (#107).
    #
    # Every ->index re-reads the index file from disk rather than handing back
    # a cached one, which is what makes this safe in a checkout several agents
    # are staging and committing in.
    #
    # `.` -- the work tree root -- is the one thing the index cannot be asked
    # as a path: no entry is stored with a leading `./`, so neither the exact
    # path nor the `./` prefix can ever match and the answer came back 0 for a
    # repository full of tracked files (#114). At the root the question is
    # simply whether the index holds anything at all, which is what the CLI's
    # `ls-files -- .` answers there too.
    my $native = try {
        my $repo  = $self->_repo or return undef;
        my $index = $repo->index;
        return $index->entrycount ? 1 : 0 if $rel eq '.';
        $index->is_tracked_under($rel) ? 1 : 0;
    } catch { $self->{_last_error} = _error_text($_); undef };
    return $native if defined $native;

    # Reached only when libgit2 could not answer -- an index it refuses to
    # read, or a Git::Native older than the `index` accessor. `git ls-files`
    # reads the same index and matches a bare directory name as a prefix over
    # everything under it, so it answers the same question for a file or a
    # directory alike -- and $rel is a root-relative pathspec, which is why
    # _run_git resolves it from the work tree root rather than from ->dir.
    # Without a `git` on PATH there is nothing left to ask, and an unanswered
    # question is reported as "not tracked" -- the same
    # not-tracked-as-far-as-we-can-tell that is_tracked returns for a
    # repository it cannot open.
    my $run = $self->_run_git( 'ls-files', '-z', '--', $rel );
    return 0 unless $run->{failure} eq '' && ( $run->{status} >> 8 ) == 0;
    return length $run->{out} ? 1 : 0;
}


# ----- User identity (read via native config, not via CLI) -----

sub _config_string {
    my ( $self, $key ) = @_;
    my $repo = $self->_repo or return '';
    my $val = try { $repo->config_string($key) } catch { undef };
    return defined $val ? from_octets($val) : '';
}

sub git_user_email {
    my ($self) = @_;
    return $self->_config_string('user.email');
}


sub git_user_name {
    my ($self) = @_;
    return $self->_config_string('user.name');
}


sub git_user_identity {
    my ($self) = @_;
    my $name = $self->git_user_name;
    my $email = $self->git_user_email;
    return "$name <$email>" if $name && $email;
    return $email || $name || '';
}


# ----- This clone's own settings, in git config (k333) -----
#
# Some state belongs to one clone and to no board: whether this clone may
# write the board at all (App::karr::CloneState), and why its last push
# failed. The board config is shared by every clone, so it is the wrong place;
# the repository's git config is the clone's own.
#
# Read, written and removed through libgit2: Git::Native::Config->delete
# removes a key (refreshing the cached config first); a multivar key, which
# libgit2 refuses to delete, falls back to `git config --unset-all`.

sub git_config_get {
    my ( $self, $key ) = @_;
    my $repo = $self->_repo or return undef;
    my $val = try { $repo->config_string($key) } catch { undef };
    return defined $val ? from_octets($val) : undef;
}


sub git_config_set {
    my ( $self, $key, $value ) = @_;
    my $repo = $self->_repo or return 0;
    return try {
        $repo->config->set_string( $key, to_octets($value) );
        1;
    } catch {
        $self->{_last_error} = "could not set $key in git config: " . clean_error($_);
        0;
    };
}


sub git_config_unset {
    my ( $self, $key ) = @_;
    my $repo = $self->_repo or return 0;
    # delete answers 1 for a key that is not set; it throws for a multivar key,
    # which only the CLI can remove.
    return 1 if try { $repo->config->delete($key) } catch { 0 };

    my $run  = $self->_run_git( 'config', '--local', '--unset-all', $key );
    my $code = $run->{status} >> 8;
    # 5: the key was not set at that level, which is this call's goal state.
    return 1 if $run->{failure} eq '' && ( $code == 0 || $code == 5 );
    my $why = $run->{err};
    $why =~ s/\s+\z//;
    $self->{_last_error} = "could not unset $key in git config"
      . ( length $why ? ": $why" : '' );
    return 0;
}


# ----- Ref name validation -----

sub normalize_ref_name {
    my ( $self, $ref ) = @_;
    defined $ref or die "Ref name is required\n";
    $ref =~ s{^/+}{};
    return $ref =~ m{^refs/} ? $ref : "refs/$ref";
}


# Namespaces a helper ref may be read from but not written to.
#
# refs/karr-foundation/ as a whole stays reachable on purpose: this fleet
# design's own document lives at refs/karr-foundation/spec/fleet-execution.md
# and was put there with `karr set-refs`, so blocking the namespace outright
# would break the very artifact it was chosen for. The two subtrees
# karr-foundation writes itself are different. App::karr::Foundation::ChainStore
# keeps a schema, a DAG invariant and compare-and-swap updates there, while
# `karr set-refs` writes last-writer-wins and joins its arguments with a single
# space -- so a hand-written step would either clobber one another tick had just
# claimed, or land as a payload that no longer parses as a step, and the runner
# would then treat the wreck as the plan. The stale-precheck guard protects
# against an out-of-date chain, not against a malformed one.
#
# The question mailbox (App::karr::Foundation::Questions) joins them, and the
# argument for it is the second half of the same one rather than the first. A
# person answering a question by hand is an *intended* writer here -- that is
# the whole design -- but `karr set-refs` is not the hand they would use: the
# payload it can produce is its arguments joined by a space, and a question or
# an answer is a YAML mapping, so every hand-written one would land as a ref
# the mailbox skips with a warning while the person who wrote it believes the
# question is answered. `karr-foundation answer <id>` is the door built for
# that, it validates the answer against the options it was offered, and it is
# create-only so two answers cannot silently become one.
#
# Reading stays open, because reading cannot corrupt anything and looking at a
# step, a run log or a question with `karr get-refs` is exactly how you debug a
# chain.
use constant HELPER_READ_ONLY => (
    'refs/karr-foundation/chain/',
    'refs/karr-foundation/log/',
    'refs/karr-foundation/questions/',
);

sub validate_helper_ref {
    my ( $self, $ref, %opt ) = @_;
    my $full_ref = $self->normalize_ref_name($ref);

    my @blocked = (
        'refs/heads/',
        'refs/tags/',
        'refs/remotes/',
        'refs/bisect/',
        'refs/replace/',
        'refs/karr/',
        # Pick locks (App::karr::Lock) and the deletion tombstones a push
        # publishes from (TOMBSTONE_ROOT). Locks were moved out of refs/karr/
        # so that no refspec could publish them (#93); `karr set-refs` names a
        # ref and pushes it, so leaving it able to reach that namespace would
        # put the same hole back one command over.
        'refs/karr-local/',
        # The remote-tracking mirror (MIRROR_ROOT) and the parking lot for the
        # local side of a conflict (CONFLICT_ROOT) -- spelled out rather than
        # named, because both constants are declared further down the file and
        # `use constant` is only visible from its textual point on.
        #
        # The mirror is the third door of the same hole (#199): every pull
        # decides what a ref means by comparing it against the mirror, so a
        # hand-written entry there does not corrupt a payload, it makes the
        # reconciliation reach the wrong one of its four conclusions -- a card
        # comes out as "the remote deleted this" and is removed locally, or as
        # "unpushed local work" and is forced over the remote's newer version
        # (#154). Nothing legitimate writes it: App::karr::Git owns it end to
        # end. The conflict parking lot is only read back by a person, but it
        # is no one else's to write either, and a fabricated entry there is a
        # card that looks like it was displaced by a conflict that never
        # happened.
        'refs/karr-remote/',
        'refs/karr-conflict/',
    );

    for my $prefix (@blocked) {
        die "Ref '$full_ref' is in a protected namespace\n"
            if index( $full_ref, $prefix ) == 0;
    }
    die "Ref '$full_ref' is in a protected namespace\n"
        if $full_ref eq 'refs/stash' || index( $full_ref, 'refs/stash/' ) == 0;

    if ( $opt{for_write} ) {
        for my $prefix (HELPER_READ_ONLY) {
            die "Ref '$full_ref' is written by karr-foundation itself and "
                . "cannot be set by hand (get-refs can still read it)\n"
                if index( $full_ref, $prefix ) == 0;
        }
    }

    # Native validity check via Git::Native.
    die "Ref '$full_ref' is not a valid git ref name\n"
        unless Git::Native->reference_name_is_valid($full_ref);

    return $full_ref;
}


# ----- Ref CRUD (the hotspot — was 4 fork/exec per write_ref) -----

# How long a contended ref write is re-attempted before karr gives up, and the
# backoff between attempts. On a quiet host contention is measured in the time
# it takes libgit2 to take refs/<name>.lock, write and rename -- microseconds.
# On a loaded one a writer holding the lock, or sitting between read and swap,
# can be descheduled for tens of milliseconds, so a budget counted in attempts
# ran out in well under a second while the ref was never wedged (a dozen
# writers on a host with a load average near 30 left ten of them dead).
#
# The budget is therefore time: attempts back off exponentially from 1 ms up
# to 100 ms, with jitter -- the randomisation is the point, a fixed delay makes
# every loser wake up together and collide again -- and the loop gives up once
# $CAS_DEADLINE seconds have passed. Short sleeps early keep the quiet case
# fast; the long cap stops a pile-up of losers from hammering the lock file.
#
# Still bounded on purpose. karr is driven by unattended agents, and a write
# loop that can spin forever on a genuinely wedged ref is worse than one that
# fails, in seconds, with something the agent can report.
use constant CAS_BACKOFF_START  => 0.001;   # seconds, doubled every attempt
use constant CAS_BACKOFF_CAP    => 0.100;   # ...but never longer than this
our $CAS_DEADLINE = 5;                      # seconds; tests shorten it

# Run $attempt until it commits to an answer, with backoff in between.
#
# $attempt returns the empty list to mean "another writer got in first, read
# again and retry"; any other return value is the final answer and comes back
# to the caller untouched (in list context as the list it returned). Anything
# it dies with propagates immediately -- a real failure is not retried.
#
# Every compare-and-swap caller goes through here, so the rules for what counts
# as contention live in exactly one place (see _is_contended_ref_error).
sub retry_contended {
    my ( $self, $what, $attempt ) = @_;
    my $deadline = Time::HiRes::time() + $CAS_DEADLINE;
    my $try      = 0;
    while (1) {
        my @answer = $attempt->( ++$try );
        return wantarray ? @answer : $answer[0] if @answer;
        last unless _cas_backoff( $try, $deadline );
    }
    die "karr: gave up updating $what after $try attempts over $CAS_DEADLINE"
      . " seconds -- too many agents are writing the board at once. "
      . "Try again.\n";
}


# Sleep before the next attempt; false, without sleeping, when the deadline
# has passed. Half the step is fixed, half is random, and the sleep never runs
# past the deadline.
sub _cas_backoff {
    my ( $try, $deadline ) = @_;
    my $left = $deadline - Time::HiRes::time();
    return 0 if $left <= 0;
    my $step = CAS_BACKOFF_START * 2**( $try > 7 ? 7 : $try - 1 );
    $step = CAS_BACKOFF_CAP if $step > CAS_BACKOFF_CAP;
    $step = $step / 2 + rand( $step / 2 );
    Time::HiRes::sleep( $step > $left ? $left : $step );
    return 1;
}

# A ref write fails for two very different reasons once more than one agent is
# on the board, and telling them apart is the whole fix for #44 and #46:
#
#   GIT_EMODIFIED  the ref moved out from under the OID we guarded against
#   GIT_ENOTFOUND  ...or was deleted, which is the same thing when we expected
#                  a specific old value
#   GIT_ELOCKED    another process holds refs/<name>.lock right now
#
# All three are transient: read again and retry. Everything else is real.
#
# GIT_ELOCKED is the one that actually decides whether this works. It is the
# common outcome under contention -- libgit2 takes a lock file per ref -- and
# Git::Native::Error has no predicate for it, so it has to be compared against
# the code. A loop that retries only is_not_matched still loses most writes:
# 16 contenders on one counter left 4 processes dead and 4 increments missing.
sub _is_contended_ref_error {
    my ( $err, $guarded ) = @_;
    return 0 unless blessed($err) && $err->isa('Git::Native::Error');
    return 1 if $err->code == GIT_ELOCKED;
    return 1 if $err->is_not_matched;
    return 1 if $guarded && $err->is_not_found;
    return 0;
}

# libgit2 exceptions are Throwable::Error, so stringifying one prints the
# message followed by a stack trace full of module paths and line numbers.
# That used to reach the user verbatim when an ordinary concurrent ref write
# aborted a command mid-body (#46). App::karr::Error::clean_error is the one
# reduction to a single line of prose -- this used to carry its own copy of it
# -- and the trailing newline stops perl appending " at ... line N." on top.
sub _ref_error {
    my ( $verb, $ref, $err ) = @_;
    return "karr: could not $verb $ref: " . clean_error($err) . "\n";
}

# The parentless commit every board ref points at. Built once per write, not
# once per attempt: the content does not change while we are losing races for
# the ref, and rebuilding it would leave a dangling object behind each time.
sub _commit_for_content {
    my ( $self, $repo, $content ) = @_;
    my $blob_oid = $repo->blob_create_frombuffer( to_octets($content) );
    my $tb       = $repo->tree_builder;
    $tb->insert(name => 'data', oid => $blob_oid, mode => 0100644);
    my $tree_oid = $tb->write;

    my $sig = $self->_signature;
    return $repo->commit_create(
        tree       => $tree_oid,
        parents    => [],
        message    => 'karr ref update',
        author     => $sig,
        committer  => $sig,
    );
}

# Ref blobs are the octet edge of the board (see App::karr::Encoding): callers
# above this line hand over and receive character strings, and
# _commit_for_content / read_ref_with_oid are the only two places that convert.
#
# Unconditional last-writer-wins, which is what most callers want. It still
# retries, because losing the race for refs/<name>.lock is not a failed write,
# it is a write that has not been attempted yet -- letting that escape killed
# 9 of 12 contenders outright (#46).
sub write_ref {
    my ( $self, $ref, $content ) = @_;
    my $repo = $self->_repo or return;
    return $self->_write_ref_oid( $ref, $self->_commit_for_content( $repo, $content ) );
}


# The ref-moving half of write_ref, split out for replace_board_refs, which
# has to build every commit in a restore before it moves the first ref.
sub _write_ref_oid {
    my ( $self, $ref, $commit_oid ) = @_;
    my $repo = $self->_repo or return;

    return $self->retry_contended( "ref $ref", sub {
        my $before = $self->_journal_wants($ref) ? $self->_ref_oid($ref) : undef;
        my $wrote = try {
            $repo->reference_create( $ref, $commit_oid, force => 1 );
            1;
        } catch {
            my $err = $_;
            return 0 if _is_contended_ref_error( $err, 0 );
            die _ref_error( 'write', $ref, $err );
        };
        return () unless $wrote;
        $WRITES++;
        $self->_journal( $ref, $before, _oid_hex($commit_oid) );
        return 1;
    } );
}

# Compare-and-swap sibling of write_ref: the write lands only if the ref still
# holds $expected_old, where undef means "the ref must not exist at all".
#
# Returns 1 when the write landed and 0 when someone else got there first --
# the caller is expected to be inside retry_contended, re-read whatever it
# decided on, and try again. A real failure dies with a karr-level message.
#
# $WRITES counts writes that actually landed. SyncGuard reads it to decide
# whether local refs still need pushing, so a lost race must not bump it.
sub write_ref_cas {
    my ( $self, $ref, $content, $expected_old ) = @_;
    my $repo = $self->_repo
        or die "karr: could not write $ref: "
             . ( $self->last_error // 'no usable git repository' ) . "\n";

    return $self->_cas_ref_oid( $ref,
        $self->_commit_for_content( $repo, $content ), $expected_old );
}

# The guarded half of write_ref_cas, split out for the one caller that already
# has the commit it wants the ref to point at: _adopt_next_id_ref, which moves
# the counter onto the remote's own object rather than a copy of its content.
# Same answers as write_ref_cas -- 1 landed, 0 someone else got there first,
# die on a real failure -- and the same rule about $WRITES: a lost race must
# not bump it, because SyncGuard reads it to decide whether to push.
sub _cas_ref_oid {
    my ( $self, $ref, $commit_oid, $expected_old ) = @_;
    my $repo = $self->_repo
        or die "karr: could not write $ref: "
             . ( $self->last_error // 'no usable git repository' ) . "\n";

    my $wrote = try {
        $repo->reference_create( $ref, $commit_oid,
            expected_old => $expected_old );
        1;
    } catch {
        my $err = $_;
        return 0 if _is_contended_ref_error( $err, defined $expected_old );
        die _ref_error( 'write', $ref, $err );
    };
    return 0 unless $wrote;
    $WRITES++;
    $self->_journal( $ref, $expected_old, _oid_hex($commit_oid) );
    return 1;
}


# Compare-and-swap sibling of delete_ref, and the mirror image of
# write_ref_cas: the ref is removed only if it still holds $expected_old.
#
# libgit2 has two removals and karr only ever reached the unguarded one.
# git_reference_remove(repo, name) -- what delete_ref uses -- takes a name and
# no expected-old OID, so a delete can never be guarded: whatever the caller
# checked may have changed by the time the ref goes. git_reference_delete()
# takes a looked-up reference instead and refuses with GIT_EMODIFIED when the
# ref on disk no longer matches the one that was looked up, which is exactly
# the guarantee the claim guards need (#94).
#
# Both halves are needed. The explicit OID comparison covers the window
# between the caller's read and the lookup here; libgit2's own check covers
# the window between that lookup and the removal. Neither alone is a CAS.
#
# Returns 1 when the delete landed and 0 when the ref had moved or gone -- the
# same contract write_ref_cas answers with, so a caller inside retry_contended
# re-reads what it decided on and tries again. Contention that has not
# committed to an answer yet (another process holding refs/<name>.lock) is
# reported as 0 as well, for the same reason: read again and retry. A real
# failure dies with a karr-level message.
sub delete_ref_cas {
    my ( $self, $ref, $expected_old ) = @_;
    defined $expected_old
        or die "karr: could not delete $ref: no expected revision given\n";
    my $repo = $self->_repo
        or die "karr: could not delete $ref: "
             . ( $self->last_error // 'no usable git repository' ) . "\n";

    # A miss is "somebody got there first", not an error, and asking first
    # keeps libgit2 from building a full Throwable stack trace for it.
    return 0 unless $repo->reference_exists($ref);

    my $reference = try { $repo->reference($ref) } catch { undef };
    return 0 unless $reference;
    my $target = try { $reference->target } catch { undef };
    return 0 unless $target && $target->hex eq $expected_old;

    # The OID is already in hand here; see _note_pending_delete.
    $self->_note_pending_delete( $ref, $expected_old );

    my $deleted = try {
        $reference->delete;
        1;
    } catch {
        my $err = $_;
        return 0 if _is_contended_ref_error( $err, 1 );
        die _ref_error( 'delete', $ref, $err );
    };
    return 0 unless $deleted;
    $WRITES++;
    $self->_journal( $ref, $expected_old, undef );
    return 1;
}


# Two answers from one read: the OID the ref points at (undef when the ref is
# absent) and the content of that exact commit. Compare-and-swap callers need
# both together -- deciding on content fetched independently of the OID would
# guard the write against the wrong revision.
sub read_ref_with_oid {
    my ( $self, $ref ) = @_;
    my $repo = $self->_repo or return ( undef, '' );

    # Ask whether the ref is there before looking it up. Letting Git::Native
    # throw for a miss would build a full Throwable stack trace, and this runs
    # once per task load.
    return ( undef, '' ) unless $repo->reference_exists($ref);
    my $oid = try { $repo->reference($ref)->target } catch { undef };
    return ( undef, '' ) unless $oid;

    return ( $oid->hex, $self->_content_at_oid( $repo, $oid ) );
}

# The payload of one karr ref commit, addressed by OID instead of by ref name.
# Split out of read_ref_with_oid so reconciliation can read what a mirror
# commit says without going through a ref that may have moved since the plan
# was made (#172). Takes an OID object or a hex string.
sub _content_at_oid {
    my ( $self, $repo, $oid, %opt ) = @_;
    my $content = try {
        my $commit = $repo->commit($oid);
        my $tree   = $commit->tree;
        my $entry  = $tree->entry_by_name('data');
        return '' unless $entry;
        return $repo->blob( $entry->{oid} )->content;
    } catch { '' };
    my $chars = from_octets($content);
    # A log join must see every line boundary, and must not re-encode a
    # malformed blob that from_octets passed through unchanged.
    return defined $chars && to_octets($chars) eq $content ? $chars : ''
        if $opt{exact};
    # Match historical CLI behaviour: cat-file's trailing newline was chomped.
    chomp $chars if defined $chars;
    return $chars;
}


sub read_ref {
    my ( $self, $ref ) = @_;
    return ( $self->read_ref_with_oid($ref) )[1];
}


sub ref_exists {
    my ( $self, $ref ) = @_;
    my $repo = $self->_repo or return 0;
    return $repo->reference_exists($ref) ? 1 : 0;
}


# Returns 1 when this call removed the ref and 0 when there was nothing to
# remove. It used to swallow the exception and answer 1 regardless (#51), which
# made a delete that did nothing look like a delete that worked, and bumped
# $WRITES either way. That counter is what SyncGuard reads to decide whether
# local refs still need pushing, so it may only ever count writes that landed.
#
# A delete that was attempted and refused dies, as every other ref mutation in
# this class does. It used to answer 0 for that too -- the same 0 as "was never
# there" -- and break_lock read that 0 as "gone", so `karr unlock` reported
# "Broke lock on task N" over a lock that was still standing (#119). unlock is
# the escape hatch for a holder that never came back; a false success there
# leaves the card locked for everyone with nobody left to look.
#
# 0 therefore means "the ref is not on this board", never "we could not tell".
# The one seam is an unopenable repository, which is not a refusal to delete
# but the whole class degrading to no-ops -- during global destruction _repo is
# false by design and nothing native may run or throw (#63).
#
# Contention retries on the same terms as write_ref: losing the race for
# refs/<name>.lock is not a failed delete, it is one that has not been
# attempted yet.
sub delete_ref {
    my ( $self, $ref ) = @_;
    my $repo = $self->_repo or return 0;

    return $self->retry_contended( "ref $ref", sub {
        # Asking first keeps "nothing to delete" -- a no-op, not a write --
        # apart from the failure below, which libgit2 reports the same way.
        return 0 unless $repo->reference_exists($ref);
        my $before = $self->_journal_wants($ref) ? $self->_ref_oid($ref) : undef;

        # Before the ref goes, not after: a crash in between leaves a
        # tombstone for a ref that is still there, which the push skips,
        # rather than a deletion no push will ever publish (#178).
        $self->_note_pending_delete($ref);

        my $deleted = try {
            $repo->reference_delete($ref);
            1;
        } catch {
            my $err = $_;
            return 0 if _is_contended_ref_error( $err, 0 );
            die _ref_error( 'delete', $ref, $err );
        };
        return () unless $deleted;
        $WRITES++;
        $self->_journal( $ref, $before, undef );
        return 1;
    } );
}


# ----- Remote / network ops: native via Git::Native::Remote -----

# The push refspec. Forced, because write_ref builds every board commit with
# `parents => []`: no board ref update is ever a fast-forward, so a non-forced
# refspec can never apply one. push has always been forced; pull was not, and
# libgit2 declines a non-ff fetch update without raising an error, so pull
# returned success while leaving the ref stale -- and the next push then
# force-wrote that stale ref over the other agent's work (#40). Both
# directions are forced now; see _fetch_refspec for the pull side.
#
# The semantics this settles on are last-writer-wins, which is what the
# parentless-commit design already implied everywhere else. Doing better
# would need compare-and-swap on the ref (git_reference_create_matching,
# unbound in Git::Libgit2 -- see ticket #81) plus per-ref rejection reporting
# from libgit2's update_tips/push_update_reference callbacks (not installed
# by Git::Native -- ticket #80). Neither is reachable from karr today.
use constant BOARD_REFSPEC => '+refs/karr/*:refs/karr/*';

use constant BOARD_ROOT => 'refs/karr/';

# The board's identity (#95): stamped once at board birth, compared on every
# pull before any reconciliation -- see _check_board_identity. Declared with
# the other namespace constants because use constant is only visible from its
# textual point on, and _check_board_identity needs it.
use constant BOARD_ID_REF => 'refs/karr/meta/board-id';

# The id counter, declared up here with the other namespace constants for the
# same reason BOARD_ID_REF is: use constant is only visible from its textual
# point on, and the reconciliation below has to name this ref to keep it from
# being walked backwards (#172). The allocator that owns it lives further down.
use constant NEXT_ID_REF => 'refs/karr/meta/next-id';

# Remote-tracking mirror: refs/karr-remote/<remote>/<X> holds the remote's
# refs/karr/<X> as of the last successful fetch or push from this clone.
#
# It exists because "the remote does not have this ref" is two different
# situations and the ref alone cannot tell them apart: the remote deleted a
# task (prune is right -- #49), or the ref is local work that has not been
# pushed yet (prune destroys it). karr promises exactly the latter after a
# failed push -- "Saved in this clone, not on the remote. ... Run 'karr sync'
# to retry." -- so pruning on that signal alone broke the promise the sync
# guard and the END flush (#37) exist to keep.
#
# The mirror makes the four cases decidable. See _reconcile_with_mirror.
use constant MIRROR_ROOT => 'refs/karr-remote';

# Where a fetch lands: refs/karr-local/fetched/<remote>/<X> is the remote's
# refs/karr/<X> as the last fetch found it, and nothing more than that.
#
# The mirror above is a statement about this clone -- "the remote state this
# board has been reconciled against" -- and a fetch cannot make it: between the
# fetch and the end of the reconciliation the process can die, and a transport
# can report a failure for a fetch whose refs have already landed (a CLI
# fallback killed at the timeout). While the fetch wrote the mirror itself,
# either one left a mirror claiming a remote state the board had never been
# brought in line with, and the next pull read every stale local ref as
# "unpushed local work" and pushed it over the remote's newer card (k324). So
# the fetch gets a namespace of its own, and the mirror moves one ref at a
# time, each only once the board holds what it says. Whatever a pull that
# stopped leaves here is overwritten by the next fetch and trusted by nobody
# in between. Under refs/karr-local/ because it is local bookkeeping: never
# pushed, and out of reach of `karr set-refs`.
use constant FETCH_ROOT => 'refs/karr-local/fetched';

# Where the local side of a genuine conflict is parked before the remote
# version replaces it. Outside refs/karr/, so it never reaches the remote and
# never shows up on the board.
use constant CONFLICT_ROOT => 'refs/karr-conflict';

# Deleted board refs, remembered until a push has told the remote about them.
# refs/karr-local/ is the namespace nothing pushes or fetches, so a tombstone
# is local bookkeeping the way a pick lock is -- and it points at the commit
# the deleted ref pointed at, which keeps that card reachable for a hand
# recovery until the deletion is published.
#
# This is the record a push publishes deletions from, and it exists because
# the two obvious alternatives both destroy cards under concurrency (#178):
# pruning treats every remote ref the pusher does not have as deleted, and a
# mirror-minus-local diff cannot tell a card this clone deleted from one
# another process fetched a moment ago and has not adopted into the board yet.
# A ref that was deliberately deleted here is the only thing that writes one.
use constant TOMBSTONE_ROOT => 'refs/karr-local/deleted';

# ----- The fleet-coordination namespace (#190) -----
#
# karr-foundation's shared half: the chain of planned steps, the run logs, the
# question mailbox to come, and the fleet's own design document
# (App::karr::Foundation::ChainStore, #189). It is coordination state -- every
# machine and every person has to see the same picture -- so it syncs, and it
# syncs through the same mirror the board does, for the same reason: without
# one, "the remote does not have this ref" cannot be told apart from "this
# clone has not pushed it yet", and a namespace whose ref names are minted as
# it runs meets both cases constantly.
#
# What it deliberately does NOT take from the board:
#
#   * No wholesale-wipe guard (#82). An empty chain whose logs have aged out is
#     the normal end state of a fleet run, not a catastrophe, so a guard here
#     would fire on the ordinary case -- and the only way past it is a --prune
#     that arms the board's wipe as well. A guard that has to be typed routinely
#     is a guard that stops being read.
#   * No identity of its own (#95). The namespace lives in the hub repository,
#     whose board is stamped and checked on the same `karr sync`, in front of
#     this half, against the same remote. A swapped or re-created origin is
#     refused there before anything here runs. A second stamp would be a second
#     thing to migrate and would answer no question the first one leaves open.
#   * No conflict parking (refs/karr-conflict/). The remote still wins where
#     both sides moved a ref, and the warning still says so, but the displaced
#     version is not kept: a parked card is something a person reads back, a
#     parked chain step is a plan nobody re-runs -- the planner writes a new one.
#
# What it does take, unchanged, is the deletion path (#178): tombstones plus
# explicit delete refspecs, never a pruning push. Retention really deletes refs
# (App::karr::Foundation::ChainStore/prune_logs), so a namespace with no way to
# publish a deletion would re-adopt every pruned run on the next pull, forever;
# and a pruning push would take another machine's run log -- just written, never
# seen here -- off the remote, which is #178 one namespace over and with more
# writers.
use constant FOUNDATION_ROOT => 'refs/karr-foundation/';

# Both under refs/karr-local/, the namespace nothing pushes or fetches and the
# one namespace `karr set-refs` cannot reach (validate_helper_ref). The board's
# equivalents sit under refs/karr-remote/ for historical reasons; a mirror and a
# tombstone are local bookkeeping, so the new ones are put where that is true by
# construction.
use constant FOUNDATION_MIRROR_ROOT => 'refs/karr-local/foundation-remote';

# The fleet namespace's FETCH_ROOT, for the same reason.
use constant FOUNDATION_FETCH_ROOT => 'refs/karr-local/foundation-fetched';

use constant FOUNDATION_TOMBSTONE_ROOT => 'refs/karr-local/foundation-deleted';

# Ref root => tombstone root, for every namespace whose deletions are published
# to the remote rather than pruned onto it. Pick locks and the tombstones
# themselves are not in here on purpose: they never leave this clone.
my @TOMBSTONED = (
    [ BOARD_ROOT,      TOMBSTONE_ROOT ],
    [ FOUNDATION_ROOT, FOUNDATION_TOMBSTONE_ROOT ],
);

# What _adopt_next_id_ref answers when the local counter was already the
# further one: applied, in the sense that the two sides have converged on it,
# but not by taking the remote's version -- which is the difference the
# conflict report has to know about.
use constant KEPT_LOCAL => 'kept-local';

# ----- What this process wrote (k322) -----
#
# A board push is guarded: every ref it sends carries what the remote has to
# hold for the update to land (see push). When that expectation fails, another
# clone published in the window between this command's pull and its push, and
# the command's own writes were made against a board that is no longer the
# board. They must not be published, and they must not linger here either: a
# card written under an id another clone has since taken, or an activity log
# entry for a move that never reached the board, would go out with the next
# push of anything else.
#
# So App::karr::Role::SyncLifecycle opens a journal once its pull is through,
# every board ref write and delete below records what the ref held before this
# process first touched it and what it holds now, and on a stale push the
# journal is taken back -- each ref returned to what it held before, but only
# where it still holds this process's last write. Another process of the same
# clone that wrote the ref since owns it now, and its write stands.
#
# Only refs/karr/*: the pick lock, the tombstones and the mirrors are this
# clone's bookkeeping, never pushed. And never the id counter, which only moves
# forward -- an id this command allocated is burnt rather than handed out
# twice (#172).

sub _oid_hex {
    my ($oid) = @_;
    return undef unless defined $oid;
    return blessed($oid) ? $oid->hex : $oid;
}

# The OID $ref points at, or undef when it is absent.
sub _ref_oid {
    my ( $self, $ref ) = @_;
    my $repo = $self->_repo or return undef;
    return undef unless $repo->reference_exists($ref);
    return try {
        my $t = $repo->reference($ref)->target;
        $t ? $t->hex : undef;
    } catch { undef };
}

# A pull's own writes are the remote's state arriving, not the command's: the
# counter a pull adopts or raises (_adopt_next_id_ref, _raise_next_id_to_floor)
# goes through the tracked CAS like any write, and a take-back that included
# the counter (a denied push) would otherwise walk an adopted counter back
# below the remote's (#172). So pull keeps the journal paused while it runs.
sub _journal_wants {
    my ( $self, $ref ) = @_;
    my $journal = $self->{_journal} or return 0;
    return 0 if $self->{_journal_paused};
    return 0 unless index( $ref, $self->{_journal_root} // BOARD_ROOT ) == 0;
    return exists $journal->{$ref} ? 0 : 1;
}

sub _journal {
    my ( $self, $ref, $before, $after ) = @_;
    my $journal = $self->{_journal} or return;
    return if $self->{_journal_paused};
    return unless index( $ref, $self->{_journal_root} // BOARD_ROOT ) == 0;
    if ( exists $journal->{$ref} ) {
        $journal->{$ref}[1] = $after;
    }
    else {
        $journal->{$ref} = [ $before, $after ];
    }
    return;
}

sub start_journal {
    my ( $self, %opt ) = @_;
    $self->{_journal}      = {};
    $self->{_journal_root} = $opt{root};
    return;
}


sub journal_refs {
    my ($self) = @_;
    my $journal = $self->{_journal} || {};
    return grep { !_same_oid( @{ $journal->{$_} } ) } sort keys %$journal;
}


sub stale_own_writes {
    my ($self) = @_;
    my %stale = map { $_ => 1 } @{ $self->push_stale };
    return grep { $stale{$_} && $_ ne NEXT_ID_REF } $self->journal_refs;
}


sub take_back_journal {
    my ( $self, %opt ) = @_;
    my $journal = delete $self->{_journal} or return { back => [], left => [] };
    delete $self->{_journal_root};

    # What there is to take back: every ref this object changed, the id
    # counter only when asked to. A counter that is not asked for is kept on
    # purpose, not left behind, and is in neither list.
    my @mine = grep {
        !( $_ eq NEXT_ID_REF && !$opt{next_id} ) && !_same_oid( @{ $journal->{$_} } )
    } sort keys %$journal;

    # A repository that cannot be opened takes nothing back, and says so: all
    # of it is still there.
    my $repo = $self->_repo or return { back => [], left => \@mine };

    my ( @back, @left );
    for my $ref (@mine) {
        my ( $before, $ours ) = @{ $journal->{$ref} };

        # Another process has written the ref since, and its write stands --
        # but this object's write is not taken back, and the caller has to
        # know: in a clone that cannot publish, it is still here.
        my $done = _same_oid( $self->_ref_oid($ref), $ours ) && try {
            if ( defined $before ) {
                $repo->reference_create( $ref, $before, expected_old => $ours );
            }
            else {
                # Created by this process: gone again, but only while it still
                # holds what this process put there (libgit2 refuses the delete
                # with GIT_EMODIFIED otherwise).
                $repo->reference($ref)->delete;
            }
            1;
        } catch { 0 };
        unless ($done) {
            CORE::push @left, $ref;
            next;
        }

        # A deletion taken back is no deletion to publish.
        if ( !defined $ours and my $tomb = $self->_tombstone_name($ref) ) {
            $self->_delete_ref_untracked($tomb);
        }
        CORE::push @back, $ref;
    }
    return { back => \@back, left => \@left };
}


sub _mirror_prefix {
    my ( $self, $remote, $root ) = @_;
    return ( $root // MIRROR_ROOT ) . "/$remote/";
}

sub _fetch_prefix {
    my ( $self, $remote, $root ) = @_;
    return ( $root // FETCH_ROOT ) . "/$remote/";
}

# Fetch never writes into the live board, and not into the mirror either: the
# remote state lands under FETCH_ROOT, and karr decides per ref what that
# means. Forced and pruning is safe here for the same reason -- that namespace
# is supposed to be an exact copy of the remote, nothing of ours lives in it.
sub _fetch_refspec {
    my ( $self, $remote ) = @_;
    return '+refs/karr/*:' . $self->_fetch_prefix($remote) . '*';
}

sub has_remote {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return 0;
    return $repo->has_remote($remote);
}


# The probe behind the automatic fetch in
# App::karr::Role::BoardDiscovery/require_local_board (#173): does the remote
# hold a board at all? It has to answer that without fetching, because the
# caller's other outcome is a refusal, and it has to answer within a bounded
# time, because it runs unasked in front of `karr list`.
#
# Native first, CLI as the fallback -- the same order every other transport
# here takes. It was the CLI and only the CLI until #203, on the grounds that
# libssh2 retried past libgit2's socket timeout and an ssh:// probe therefore
# had no deadline at all (#174, measured); the 1.9.3 floor cpanfile pins closed
# that, and the argument went with it. What the CLI is still needed for is the
# reason the rest of this class keeps it: libgit2 reads no ~/.ssh/config, so a
# Host alias, the IdentityFile, User or Port under it, and a ProxyCommand all
# exist only for the CLI. libssh2 takes a remote written as `board:karr.git`
# for the literal host `board` and stops at the name lookup (measured), so
# there the fallback is not a second opinion but the only route. git config's
# own url.*.insteadOf is not part of that list: libgit2 applies the rewrite
# itself, as 1.9.3 does here.
#
# The budget (_probe_timeout: KARR_TRANSPORT_TIMEOUT capped at 10 s) is split
# rather than spent twice. The native attempt gets half of it, the CLI gets
# whatever is left of the deadline when the native one returns -- so a remote
# that is silent rather than absent, the case where both attempts run all the
# way to their limit, still costs the cap once. A native attempt that ended the
# budget by itself leaves nothing to fall back with, and the probe reports the
# deadline instead of forking. With KARR_NO_CLI_FALLBACK there is no second
# attempt to hold anything back for, so the native one gets the whole budget:
# the switch means "native only" here, the way it does everywhere else in this
# class, rather than the "do not ask at all" it used to mean when the CLI was
# the only route.
#
# Nothing here may prompt: this call is not one the user made, so a passphrase
# prompt appearing in the middle of `karr list --json` would be a surprise
# that only the deadline ends. On the CLI side GIT_TERMINAL_PROMPT=0 (set by
# _run_git) covers git's own credential prompts; BatchMode covers ssh's, which
# git never sees. It is appended to the user's own GIT_SSH_COMMAND rather than
# replacing it, so a configured wrapper still runs -- and ssh takes the first
# value it is given for an option, so an explicit BatchMode of theirs still
# wins. The native side runs no ssh binary at all: _default_credentials_cb
# hands libgit2 an agent, a key file with an explicit (empty) passphrase, or
# nothing, and never an interactive credential -- so a passphrase-protected
# key with no agent behind it fails the connection rather than asking anyone.
sub remote_has_board {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    return 0 unless $self->has_remote($remote);

    my $budget   = _probe_timeout();
    my $share    = $ENV{KARR_NO_CLI_FALLBACK} ? $budget : $budget / 2;
    my $deadline = Time::HiRes::time() + $budget;

    # Set for both attempts: the CLI reaches ssh through this variable, and a
    # libgit2 built against the exec ssh transport rather than libssh2 would
    # reach it through the same one.
    local $ENV{GIT_SSH_COMMAND} =
        ( $ENV{GIT_SSH_COMMAND} || 'ssh' ) . ' -o BatchMode=yes';

    my ( $names, $native_why );
    if ( my $repo = $self->_repo ) {
        # _repo has just applied the transport budget; the probe's is smaller.
        _set_native_transport_timeouts($share);
        try {
            $names = $repo->remote($remote)
                ->list_refs( credentials => _default_credentials_cb() );
        } catch {
            $native_why = clean_error($_);
        };
        _apply_native_transport_timeouts();
    }

    # list_refs answers with the remote's own ref names, HEAD included and no
    # refspec mapping applied, so the board is a prefix match. An answer with
    # no board ref in it is an answer: the remote has none.
    return ( grep { index( $_, BOARD_ROOT ) == 0 } @$names ) ? 1 : 0
        if $names;

    my $why  = $native_why;
    my $left = $deadline - Time::HiRes::time();
    if ( $ENV{KARR_NO_CLI_FALLBACK} ) {
        # Native only: whatever it said is the whole answer.
    }
    elsif ( $left <= 0 ) {
        $why = "no answer within ${budget}s";
    }
    else {
        my $run = $self->_run_git( { timeout => $left },
            'ls-remote', '--quiet', $remote, BOARD_ROOT . '*' );

        if ( $run->{ok} && !$run->{status} ) {
            # An answer with no ref in it is an answer: the remote has no board.
            return $run->{out} =~ /\S/ ? 1 : 0;
        }

        # git's first line is the one that says what went wrong ("ssh: connect
        # to host ...", "fatal: '/x' does not appear to be a git repository");
        # the rest is the standard advice underneath it, and this becomes one
        # line in front of a refusal that has four of its own.
        my $detail = $run->{err} // '';
        $detail =~ s/\s+\z//;
        $detail = ( split /\n/, $detail )[0] // '';
        # No git to run leaves the native attempt as the only thing that
        # happened, so its reason is carried along. The timeout names the whole
        # probe's deadline rather than the slice this attempt was given: what
        # the caller waited through is both attempts together.
        my $start = "could not run git: $detail"
            . ( defined $native_why ? " (native: $native_why)" : '' );
        $why =
              $run->{failure} eq 'start'   ? $start
            : $run->{failure} eq 'timeout' ? "no answer within ${budget}s"
            : length $detail               ? $detail
            :                                "git ls-remote exited " . ( $run->{status} >> 8 );
    }

    $self->{_last_error} = $why // 'the remote could not be asked';
    return undef;
}


# Default credentials callback: SSH-agent → ~/.ssh/id_ed25519 → ~/.ssh/id_rsa
# → default → fail. Matches CLI `git`'s implicit auth chain.
sub _default_credentials_cb {
    my @tried;
    return sub {
        my (%args) = @_;
        my $user  = $args{username_from_url} || 'git';
        my $types = $args{allowed_types}    || 0;

        # GIT_CREDENTIAL_SSH_KEY = 1<<1 = 2
        if ( $types & 2 ) {
            return Git::Native::Credential->ssh_agent( username => $user )
                unless $tried[0]++;
            # No home directory, no key files to offer: the chain goes on to
            # the default credential below (k326; PowerShell and cmd set
            # USERPROFILE and no HOME, which App::karr::Home knows about).
            my $home = home_dir();
            for my $k ( defined $home ? qw( id_ed25519 id_rsa ) : () ) {
                my $priv = "$home/.ssh/$k";
                next unless -r $priv;
                next if $tried[1]{$k}++;
                return Git::Native::Credential->ssh_key(
                    username    => $user,
                    private_key => $priv,
                    public_key  => "$priv.pub",
                    passphrase  => '',
                );
            }
        }
        # GIT_CREDENTIAL_DEFAULT = 1<<3 = 8
        if ( ( $types & 8 ) && !$tried[2]++ ) {
            return Git::Native::Credential->default;
        }
        return undef;   # PASSTHROUGH — give up
    };
}

sub fetch {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return 0;
    return 1 unless $repo->has_remote($remote);
    # The Result's ->updated names the refs a fetch actually moved. karr
    # deliberately does not use it: reconciliation has to consider the refs the
    # fetch did *not* move as well (unpushed local work is exactly that), so it
    # reads the ref OIDs itself -- and the CLI transport has no such list to
    # hand back, so consuming it would make the two transports differ again,
    # which is what #41 was. ->rejected is always empty on fetch.
    return $self->_fetch_refspecs( $remote, [] );   # configured refspecs
}


# Per-ref rejections from the most recent push, as
# [ { ref => $name, reason => $text }, ... ]. Empty when the last push
# succeeded, and empty when it failed as a whole (no connection, killed
# transport) rather than ref by ref -- a rejection is the server's final
# answer, so App::karr::Role::SyncLifecycle uses this to stop retrying it.
sub push_rejections {
    my ($self) = @_;
    return $self->{_push_rejections} || [];
}


# Reasons the receiving side gives for "another push got to this ref first",
# as opposed to "I refuse this ref". The wording is all karr gets, so both
# transports' phrasings are named here:
#
#   a reference with that name already exists
#       libgit2's local transport -- a bare repo reached by a path or by
#       file://, which is what the tests and the reproducers use. It looks the
#       destination ref up, finds nothing, and creates it *without* force, so
#       a ref another push created in between fails the create, whatever
#       the refspec asks for.
#
#   failed to update ref
#       git-receive-pack, which is what every real ssh/https/git:// remote
#       runs, reported over either transport (libgit2's smart protocol, or
#       `git push --porcelain`). It is receive-pack's status for a ref
#       transaction that would not commit: the old value the pusher was
#       advertised no longer matches, or the ref it wanted to create now
#       exists. The detail goes to the sideband as "cannot lock ref 'X':
#       reference already exists" and never into the status line, so this
#       bare wording is what arrives.
#
#   cannot lock ref / failed to lock
#       the same thing, where the detail does survive.
#
# This race is not a quirk of the local transport (#181): 8 parallel creates
# in one clone left 3 of 10 runs with a failed create against a path remote,
# and 4 to 5 of 8 creates failing in *every* run against a `git daemon` --
# a real receive-pack, whose ref transaction is atomic, so one contended ref
# takes the whole push down with it.
#
# Deliberately an allowlist. Everything else -- "pre-receive hook declined",
# "protected ref", "non-fast-forward" -- stays what #84 made it: the server's
# final answer, not retried. "failed to update ref" also covers ref-store
# failures that will never come right (a directory/file conflict, a full
# disk); those cost the caller its remaining attempts and then fail with the
# ordinary "push failed" verdict, which is the cheaper way to be wrong.
sub _is_contended_push_reason {
    my ($reason) = @_;
    return 0 unless defined $reason && length $reason;
    return 1 if $reason =~ /reference with that name already exists/i;
    return 1 if $reason =~ /reference already exists/i;
    return 1 if $reason =~ /failed to update ref/i;
    return 1 if $reason =~ /cannot lock ref/i;
    return 1 if $reason =~ /failed to lock/i;
    return 0;
}

sub push_contention {
    my ($self) = @_;
    my $rejected = $self->push_rejections;
    return 0 unless @$rejected;
    for my $entry (@$rejected) {
        return 0 unless _is_contended_push_reason( $entry->{reason} );
    }
    return 1;
}


# Why a push failed, from what the transport said (k333). Two of the five
# answers a push can get are told apart here, from the transport's own words:
#
#   denied       the remote was reached, or the transport asked for
#                credentials, and this clone may not write: no credentials, a
#                key the remote does not accept or that is read-only, a token
#                without write access, a local repository whose files this
#                user cannot write. Pushing again changes none of that.
#   unreachable  the remote was not reached at all: the name did not resolve,
#                the connection was refused or timed out. The only failure a
#                second attempt can cure.
#
# Everything else is 'other'. Rejected and stale are not decided from text:
# they are what the per-ref outcome said (push_rejections, push_stale).
#
# Ordered, first match wins, and the specific before the general: GitHub
# answers a token without write access with "Write access to repository not
# granted" *and* a 403, and the first says more. Denied comes before
# unreachable because every failed ssh push ends in the same "Could not read
# from remote repository. Please make sure you have the correct access rights"
# -- which is why that sentence is in neither list.
#
# Measured, not guessed, where a reproduction was possible: libgit2 1.9 and
# git 2.47 against a bare repository the user cannot write, a smart-HTTP
# remote answering 401 and one answering 403, a closed port, an unresolvable
# name over https and ssh. The hosting sites' wordings (GitHub, GitLab) are
# the ones they print; a read-only local remote says "unable to create
# temporary object directory" on git 2.47 and "insufficient permission" on the
# gits before the quarantine directory.
#
# Three things are kept out of "denied", because each would make a clone
# read-only that can write (k333 review):
#
# A rate limit. A 403 or a 429 the remote sends because this clone asked too
# often says nothing about its write access, so it is 'other' -- and is asked
# before every denial rule, the 403 one included. Measured against a local
# HTTP stand-in: git 2.47 prints "remote: Too Many Requests" and "The
# requested URL returned error: 429", or for a 403 the body ("remote: You have
# exceeded a secondary rate limit.") above "returned error: 403"; libgit2 says
# "unexpected http status code: 429" -- and for the 403 only "unexpected http
# status code: 403", the body dropped, so on the native route alone a
# rate-limit 403 cannot be told from any other. The CLI, which every https push
# reaches first or falls back to, can. Where it does not -- KARR_NO_CLI_FALLBACK,
# no git binary -- that bare native 403 is 'other' too (k345), with a reason
# that names the 403 and says it is ambiguous; only an authentication error
# beside it (GIT_EAUTH, or denial wording in the text) makes it denied. The
# CLI's "returned error: 403" stays denied: the CLI prints the rate-limit body,
# and the rate-limit rule has had its look first.
#
# A per-ref refusal. When the remote lists refs as refused for a reason of
# their own -- "pre-receive hook declined", a protected ref -- the push reached
# the remote and its answer is per ref: rejected, whatever the hook printed
# around it. Measured: a hook printing "remote: error: Permission denied: hook
# refuses refs/karr/x" comes with "[remote rejected] (pre-receive hook
# declined)", and so does a hook script the remote cannot read ("remote:
# /bin/sh: 0: cannot open .../pre-receive: Permission denied") and one whose
# interpreter is missing ("fatal: cannot exec 'hooks/pre-receive': No such
# file or directory"). The read-only local remote lists every ref as refused
# too, but for no reason of its own -- "unpacker error" when objects/ is
# unwritable, "atomic transaction failed" (with --atomic) or "failed to update
# ref" (without) when refs/ is -- which is what _push_reason_is_collateral
# recognises; those leave the verdict to the text. Over libgit2's local
# transport the same remote lists its refs as refused with the file error
# itself as the reason -- "failed to create locked file
# '/srv/o.git/refs/karr/x.lock': Permission denied", or "failed to make
# directory '/srv/o.git/refs/karr': Permission denied" when the directory is
# missing too -- an error about the remote's files, not an answer about the
# ref (_push_reason_is_remote_files, k343), so those leave the verdict to the
# text as well. That is asked only of a native push that landed no ref at all
# (_accept_push_result): libgit2 pushes ref by ref, and a remote that took
# some of them was written by this clone, so the refs it refused are a
# rejection. (A hook the remote ignores because it is not executable fails
# nothing: git 2.47 prints a hint and the push lands.)
#
# A file permission error about something else. "Permission denied",
# "Read-only file system", "insufficient permission", "unable to create
# temporary object directory" are the remote's files only when the line says
# so (_names_remote_files): the remote's own words ("remote: ..." and "remote
# unpack failed: ..."), or a line naming the remote's repository path when the
# remote is a local one, and never a line about a hook -- libgit2's "failed
# to create temporary file '/srv/o.git/objects/pack/pack_git2_...': Permission
# denied", git's "remote: error: cannot lock ref 'refs/karr/x': Unable to
# create '/srv/o.git/./refs/karr/x.lock': Permission denied". This clone's own
# repository is not the remote's: a read-only .git makes the native guarded
# push's fetch fail with libgit2's "failed open - '/home/u/a/.git/FETCH_HEAD'
# is locked: Permission denied", and the CLI's fetch with "cannot open
# '.git/FETCH_HEAD': Permission denied" -- 'other', because the remote never
# said no. (The CLI push itself lands from a read-only clone.)
my @PUSH_DENIED = (
    [ qr/marked as read only/i                    => 'the SSH key is read-only' ],
    [ qr/Write access to repository not granted/i => 'the credentials have no write access' ],
    [ qr/Permission to \S+ denied/i               => 'the credentials have no write access' ],
    [ qr/not allowed to push/i                    => 'the credentials have no write access' ],
    [ qr/could not read (?:Username|Password)|terminal prompts disabled|remote authentication required/i
        => 'no credentials for HTTPS' ],
    [ qr/Permission denied \(|failed to authenticate SSH session|SSH credentials/i
        => 'no SSH key the remote accepts' ],
    [ qr/Authentication failed|authentication required|authentication replays|HTTP Basic: Access denied/i
        => 'authentication failed' ],
    [ qr/returned error: 403/i                    => 'the remote answered 403 Forbidden' ],
);

# libgit2's 403, which carries no body to tell a denial from a rate limit
# (see above): 'other', unless something else in the error says denied.
my $PUSH_NATIVE_403 = qr/status code: 403\b/i;
use constant PUSH_NATIVE_403_REASON =>
    'the remote answered 403 Forbidden -- no write access or a rate limit, the native transport cannot tell which';

# Matched line by line, and only on a line about the remote's files.
my $PUSH_DENIED_FILES =
    qr/insufficient permission|unable to create temporary object directory|Read-only file system|: Permission denied/i;
use constant PUSH_DENIED_FILES_REASON => "this user cannot write the remote repository's files";

my $PUSH_RATE_LIMITED = qr/rate[ -]?limit|Too Many Requests|(?:returned error|status code): 429\b/i;
use constant PUSH_RATE_LIMITED_REASON => 'the remote is rate limiting requests';

my @PUSH_UNREACHABLE = (
    [ qr/resolve host|resolve hostname|resolve address|Name or service not known|name resolution|nodename nor servname/i
        => 'the host name could not be resolved' ],
    [ qr/Connection refused/i => 'the connection was refused' ],
    [ qr/connect to server|failed to connect to|No route to host|Network is unreachable/i
        => 'the connection failed' ],
    [ qr/timed out/i => 'the connection timed out' ],
);

# The message of a caught exception, without the Throwable stack trace that
# stringifying a Git::Native::Error appends. Anything else is its own string.
sub _error_text {
    my ($err) = @_;
    return blessed($err) && $err->can(q{message}) ? "${\($err->message)}" : "$err";
}

# ( $class, $reason ) for a failed push, from the transport's text and, where
# the native transport threw one, its Git::Native::Error. The error's own
# verdict comes first: GIT_EAUTH is libgit2 saying "authentication" in so many
# words, whatever the message around it. The text decides everything else --
# libgit2 reports a 403 or a refused connection as the generic GIT_ERROR, and
# the CLI has no code to give at all.
#
# $ctx (optional, from _push_context): remote_paths, the forms of the remote's
# repository path when it is a local one; rejected, the refs `--porcelain`
# listed as refused. Without it a line counts as the remote's files only in
# the remote's own words, and no refusal is known.
sub _classify_push_error {
    my ( $err, $ctx ) = @_;
    $ctx ||= {};
    my $text = blessed($err) && $err->can('message') ? $err->message : $err;
    $text = defined $text ? "$text" : '';

    return ( other => PUSH_RATE_LIMITED_REASON ) if $text =~ $PUSH_RATE_LIMITED;

    # The remote answered ref by ref: that is the answer (see above).
    return ( other => _first_line($text) )
        if grep {
            !_push_reason_is_collateral( $_->{reason} )
              && !_push_reason_is_remote_files( $_->{reason}, $ctx )
        } @{ $ctx->{rejected} || [] };

    for my $rule (@PUSH_DENIED) {
        next unless $text =~ $rule->[0];
        my $reason = $rule->[1];
        # "for 'http://...'" is the CLI naming the URL it asked about; libgit2
        # names none, and every board on a hosting site is https.
        $reason =~ s/HTTPS\z/HTTP/ if $text =~ m{for '?http://}i;
        return ( denied => $reason );
    }
    return ( denied => PUSH_DENIED_FILES_REASON )
        if grep { $_ =~ $PUSH_DENIED_FILES && _names_remote_files( $_, $ctx ) }
            split /\n/, $text;
    return ( denied => 'authentication failed' )
        if blessed($err) && $err->can('is_auth') && $err->is_auth;
    # The remote was reached and answered: never unreachable.
    return ( other => PUSH_NATIVE_403_REASON ) if $text =~ $PUSH_NATIVE_403;
    for my $rule (@PUSH_UNREACHABLE) {
        return ( unreachable => $rule->[1] ) if $text =~ $rule->[0];
    }

    return ( other => _first_line($text) );
}

# A per-ref reason that carries no answer of its own: the ref went down with
# the unpack, or with the transaction, or its update (its lock) failed for
# whatever the text around it says. Everything else -- a hook declining, a
# protected ref, a non-fast-forward -- is the remote's answer about that ref.
sub _push_reason_is_collateral {
    my ($reason) = @_;
    return 1 unless defined $reason && length $reason;
    return $reason =~ /unpacker error|atomic|failed to update ref|cannot lock ref|failed to lock/i
        ? 1 : 0;
}

# The CLI's porcelain gives a failed transaction the same "atomic transaction
# failed" reason whether a guarded lease went stale or the remote's ref store
# could not make a parent directory. The latter's sideband diagnostic carries
# no errno: EACCES, EROFS, ENOSPC and a file where a directory belongs look the
# same. It is therefore an 'other' failure, neither stale nor denied.
sub _is_remote_ref_directory_create_failure {
    my ($detail) = @_;
    return 0 unless defined $detail && length $detail;
    return $detail =~ /^remote:\s+error:\s+cannot lock ref\b.*unable to create directory for (?:\.\/)?refs\//im
        ? 1 : 0;
}

# A per-ref reason that is a file permission error about the remote's own
# files, the way libgit2's local transport words a ref it could not write
# (k343): "failed to create locked file '<remote>/refs/karr/x.lock':
# Permission denied". No answer about the ref either; the files rule decides.
sub _push_reason_is_remote_files {
    my ( $reason, $ctx ) = @_;
    return 0 unless defined $reason && length $reason;
    return $reason =~ $PUSH_DENIED_FILES && _names_remote_files( $reason, $ctx ) ? 1 : 0;
}

# Whether one line of a push error is about the remote repository's files:
# said by the remote itself, or naming its path. A hook's words are not
# git's -- a hook that refuses is a rejection, answered per ref.
sub _names_remote_files {
    my ( $line, $ctx ) = @_;
    my @paths = @{ $ctx->{remote_paths} || [] };
    my $names_path = grep { $line =~ m{(?:\A|[\s'"`(])\Q$_\E(?=[/'"`\s:)]|\z)} } @paths;

    # The words, not the path: a remote at /srv/webhooks.git is no hook.
    my $words = $line;
    $words =~ s/\Q$_\E//g for @paths;
    return 0 if $words =~ /hook|pre-receive/i;

    return 1 if $words =~ /\A\s*remote:|remote unpack failed/i;
    return $names_path ? 1 : 0;
}

# The context _classify_push_error reads for a push to $remote: the local
# path(s) its repository is at, when it is a local one -- the push URL's and
# the fetch URL's, because libgit2's local transport writes to the latter
# (#208), each as configured, absolute and with symlinks resolved -- plus
# whatever %ctx the caller adds (rejected).
sub _push_context {
    my ( $self, $remote, %ctx ) = @_;
    my $repo = $self->_repo or return \%ctx;
    my @urls = try {
        my $r = $repo->remote( $remote // 'origin' );
        grep { defined && length } _remote_pushurl($r), from_octets( $r->url // '' );
    } catch { () };

    my %paths;
    for my $url ( grep { _is_local_url($_) } @urls ) {
        my $raw = $url =~ s{\Afile://}{}ir;
        my $abs = path($raw);
        $abs = $self->repo_root->child($raw) if $abs->is_relative && $self->repo_root;
        my $real = try { $abs->realpath } catch { undef };
        for my $form ( $raw, "$abs", ( defined $real ? "$real" : () ) ) {
            ( my $p = $form ) =~ s{/+\z}{};
            $paths{$p} = 1 if length $p;
        }
    }
    $ctx{remote_paths} = [ sort keys %paths ];
    return \%ctx;
}

# The first non-blank line of $text, without the colon that introduces a list
# below it -- "the remote 'origin' rejected all 2 refs:" heads one.
sub _first_line {
    my ($text) = @_;
    my ($line) = grep { length } map { s/\A\s+|\s+\z//gr } split /\n/, $text // '';
    return 'unknown error' unless defined $line;
    $line =~ s/:\z//;
    return $line;
}

# Record why the push in flight failed. Called by every transport step that
# fails, so a later step overwrites an earlier one: the native attempt's
# verdict stands only until the CLI fallback gives its own, which is the
# answer the push actually ended on.
#
# The reason goes into git config and into every later "Last push:" line, and
# an 'other' one is the transport's own first line, URLs and all: without
# their userinfo (App::karr::Error/strip_userinfo).
sub _note_push_failure {
    my ( $self, $remote, $class, $reason ) = @_;
    $self->{_push_failure} = {
        class  => $class,
        reason => strip_userinfo($reason),
        remote => $remote,
    };
    return;
}

# The end of every public push: a push that landed has no failure to report,
# and one that failed without any step naming a cause -- no repository, a
# misdirected push URL under KARR_NO_CLI_FALLBACK -- is classified from
# last_error, which is all there is. Whatever last_error ended up as, every
# step's text included, is printed by the caller: without userinfo.
sub _settle_push {
    my ( $self, $remote, $ok ) = @_;
    if ($ok) {
        $self->{_push_failure} = undef;
        return 1;
    }
    $self->{_last_error} = strip_userinfo( $self->{_last_error} );
    $self->_note_push_failure( $remote,
        _classify_push_error( $self->{_last_error}, $self->_push_context($remote) ) )
        unless $self->{_push_failure};
    return 0;
}

sub push_failure {
    my ($self) = @_;
    return $self->{_push_failure};
}


sub push_sent {
    my ( $self, $ref ) = @_;
    # Guarded pushes know the exact destinations; a wildcard push has
    # only a count. A sent ref need not have changed (porcelain '=').
    my $sent = $self->{_push_sent} // 0;
    return ref $sent && exists $sent->{$ref} ? 1 : 0 if defined $ref;
    return 0 if $self->{_push_failure};
    return ref $sent ? scalar keys %$sent : $sent;
}


# The URL a push to $remote goes to, the way the transports pick it: an
# explicit remote.<name>.pushurl (or pushInsteadOf applied to the fetch URL),
# else the fetch URL. Without userinfo, because this is the form karr prints
# and stores, and a token in an https URL is a secret.
sub push_url {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return undef;
    return undef unless $repo->has_remote($remote);
    my $url = try {
        my $r = $repo->remote($remote);
        _remote_pushurl($r) // from_octets( $r->url // '' );
    } catch { undef };
    return undef unless defined $url && length $url;
    return without_userinfo($url);
}


# One URL is text with one URL in it: the same cleanup, so there is one place
# that decides where userinfo ends (it ran to the first "@" here, and
# https://user:p@ss@host/x came out as https://ss@host/x).
sub without_userinfo {
    my ($url) = @_;
    $url = $_[1] if @_ > 1;    # also callable as a class method
    return strip_userinfo($url);
}


# Can this clone write $remote? Asked by `karr sync` in a clone whose read-only
# state was learned from a denied push, when the board has nothing to send:
# an empty push lands without proving anything, and lifting the state on it
# would only send the next write into the same denial (k333).
#
# A real transport checks write access when the push connects -- an https
# remote asks for credentials before it advertises receive-pack, an ssh one
# refuses a read-only key there -- so a dry run asks the question without
# changing anything. A repository on a local path does not: the dry run reads
# it and is happy, and only the write that never comes would fail. There the
# directories a push writes into are asked instead.
sub probe_push_access {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    $self->{_push_failure} = undef;
    my $repo = $self->_repo or return undef;
    return 1 unless $repo->has_remote($remote);

    my $raw = try {
        my $r = $repo->remote($remote);
        _remote_pushurl($r) // from_octets( $r->url // '' );
    } catch { '' };
    return undef unless length $raw;

    if ( _is_local_url($raw) ) {
        my $dir = $raw =~ s{\Afile://}{}ir;
        $dir = path($dir);
        $dir = $self->repo_root->child($dir) if $dir->is_relative && $self->repo_root;
        $dir = $dir->child('.git') if $dir->child('.git')->is_dir;
        return undef unless $dir->is_dir;
        return 1 unless grep { !-w $_ } ( $dir, $dir->child('objects'), $dir->child('refs') );
        $self->{_last_error} = "this user cannot write $dir";
        $self->_note_push_failure( $remote,
            denied => "this user cannot write the remote repository's files" );
        return 0;
    }

    return undef if $ENV{KARR_NO_CLI_FALLBACK};
    my @refs = $self->list_refs(BOARD_ROOT);
    my ($ref) = $self->ref_exists(BOARD_ID_REF) ? BOARD_ID_REF : sort @refs;
    return undef unless defined $ref;

    # Forced, so a ref the remote holds differently is no non-fast-forward
    # refusal standing in for the answer; a dry run sends nothing either way.
    my $run = $self->_run_git( 'push', '--dry-run', '--porcelain', $remote, "+$ref:$ref" );
    return undef if $run->{failure} eq 'start';
    return 1 if $run->{failure} eq '' && !( $run->{status} >> 8 ) && !( $run->{status} & 127 );

    my $detail = $run->{err};
    $detail =~ s/\s+\z//;
    $self->{_last_error} = strip_userinfo("git push --dry-run failed: $detail");
    my ( $class, $reason ) = $run->{failure} eq 'timeout'
        ? ( unreachable => "the push timed out after $run->{timeout}s" )
        : _classify_push_error( $detail, $self->_push_context( $remote,
            rejected => _parse_push_porcelain( $run->{out} ) ) );
    $self->_note_push_failure( $remote, $class, $reason );
    return $class eq 'denied' ? 0 : undef;
}


sub unpublished_refs {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return {};
    return {} unless $repo->has_remote($remote);

    my %out;
    for my $ns ( [ BOARD_ROOT, MIRROR_ROOT ], [ FOUNDATION_ROOT, FOUNDATION_MIRROR_ROOT ] ) {
        my ( $root, $mirror_root ) = @$ns;
        my $local   = $self->ref_oids($root) || {};
        my $prefix  = $self->_mirror_prefix( $remote, $mirror_root );
        my $tracked = $self->ref_oids($prefix) || {};
        my $seen = sub { $tracked->{ $prefix . substr( $_[0], length $root ) } };
        for my $ref ( keys %$local ) {
            $out{$ref} = 'changed' unless _same_oid( $local->{$ref}, $seen->($ref) );
        }
        my $tombstones = $self->_pending_deletes($root);
        for my $ref ( keys %$tombstones ) {
            next if exists $local->{$ref};
            # Never on the remote as far as this clone knows: no deletion to
            # publish (see _push_namespace_guarded).
            next unless defined $seen->($ref);
            $out{$ref} = 'deleted';
        }
    }
    return \%out;
}


# libgit2 returns 0 from git_remote_push even when the server refused every
# single ref -- a pre-receive hook, a protected ref, a non-ff on a non-forced
# refspec. The per-ref status only exists in the Result Git::Native 0.004
# hands back, and karr threw that away, so a push that landed nothing was
# reported as a completed sync and the board diverged in silence (#84).
#
# A rejection is not a transport failure: the connection worked and the far
# side said no. So this does not fall through to the CLI fallback -- that
# would just collect the same refusal a second time, and hide the reason
# behind a generic exit code.
#
# Not every ref libgit2 lists as refused was refused, though. Its local
# transport writes the remote repository itself, and a ref it cannot write
# there comes back with the file error as its reason -- "failed to create
# locked file '<remote>/refs/karr/x.lock': Permission denied", "failed to make
# directory '<remote>/refs/karr': Permission denied" (libgit2 1.9). That is
# this user being unable to write the remote's files, the verdict the CLI gets
# for the same remote (k343): denied, and like a denied CLI push it fills
# neither push_rejections nor push_stale. Asked through _classify_push_error,
# so a ref refused for a reason of its own still makes it a rejection.
#
# Only when the push landed nothing, though. libgit2 pushes ref by ref, so a
# remote with only refs/karr/tasks/ unwritable takes the counter and the log
# entry and refuses the card: a clone that could write part of the push can
# write, and "nothing was changed" would be untrue about the remote. That push
# stays the rejection of the refs that did not land.
sub _accept_push_result {
    my ( $self, $remote, $result ) = @_;
    return 1 unless $result;                    # CLI fallback ran instead
    # The refs the remote reported as written, by their remote-side names:
    # a partly refused native push needs them (_push_guarded_native).
    $self->{_push_updated} = [ map { $_->{ref} } @{ $result->updated || [] } ];
    my $rejected = $result->rejected;
    return 1 unless $rejected && @$rejected;
    my $accepted = scalar @{ $result->updated };

    unless ($accepted) {
        my ( $class, $reason ) = _classify_push_error(
            join( "\n", map { $_->{reason} // '' } @$rejected ),
            $self->_push_context( $remote, rejected => $rejected ) );
        if ( $class eq 'denied' ) {
            $self->{_last_error} =
                _push_rejection_error( $remote, $rejected, 0, 'could not store' );
            $self->_note_push_failure( $remote, $class, $reason );
            return 0;
        }
    }

    $self->{_push_rejections} = $rejected;
    $self->{_last_error} = _push_rejection_error( $remote, $rejected, $accepted );
    $self->_note_push_failure( $remote,
        rejected => _first_line( $self->{_last_error} ) );
    return 0;
}

# One line per refused ref, with the reason the far side gave, because "the
# push failed" without naming the ref is not actionable on a board where one
# protected ref among fifty is the normal case. $verb is what the remote did
# with them, 'rejected' unless the push was denied.
sub _push_rejection_error {
    my ( $remote, $rejected, $accepted, $verb ) = @_;
    $verb //= 'rejected';
    my $total = @$rejected + ( $accepted // 0 );
    my $head  = @$rejected == $total
        ? sprintf( "the remote '%s' %s all %d ref%s",
            $remote, $verb, $total, $total == 1 ? '' : 's' )
        : sprintf( "the remote '%s' %s %d of %d refs",
            $remote, $verb, scalar @$rejected, $total );
    return join "\n", "$head:", map {
        '    '
          . $_->{ref} . ': '
          . ( defined $_->{reason} && length $_->{reason}
                ? $_->{reason} : 'no reason given' )
    } @$rejected;
}

# libgit2 resolves a remote's push URL when it looks the remote up -- an
# explicit remote.<name>.pushurl, or url.<base>.pushInsteadOf applied to the
# fetch URL when there is none -- and leaves it NULL when neither is
# configured, which is every ordinary board. Git::Native exposes the fetch URL
# and not this one, so it is read through the binding in Git::Libgit2::FFI. A
# lookup that dies reads the same as "no push URL".
sub _remote_pushurl {
    my ($remote_obj) = @_;
    my $url = try {
        Git::Libgit2::FFI::git_remote_pushurl( $remote_obj->_handle );
    } catch { undef };
    return defined $url && length $url ? from_octets($url) : undef;
}

# Which transport libgit2 picks for a URL, reduced to the one distinction that
# matters here: its local transport, or a real one. Same reading git does -- an
# explicit scheme decides and file:// is the local one, otherwise a colon
# before the first slash makes it an scp-style ssh remote, and what is left is
# a path.
sub _is_local_url {
    my ($url) = @_;
    return 1 if $url =~ m{\Afile://}i;
    return 0 if $url =~ m{\A[A-Za-z][A-Za-z0-9+.\-]*://};
    # C:\repo and C:/repo: a drive letter, not the host of an scp-style remote.
    # git reads it that way on Windows too (k328).
    return 1 if $^O eq 'MSWin32' && $url =~ m{\A[A-Za-z]:[\\/]};
    return 0 if $url =~ m{\A[^/]*:};
    return 1;
}

# The one shape where the native push connects to the right repository and
# writes to the wrong one (#208).
#
# libgit2's local transport pushes by opening remote->url -- the *fetch* URL --
# rather than the URL it was handed for the push. So a remote whose push URL
# resolves to a local path different from its fetch URL connects to the push
# URL, and then puts the objects and the refs in the fetch URL's repository and
# reports success. Measured on the 1.9.3 Alien::Libgit2 carries, in both shapes
# that produce a distinct push URL -- remote.<name>.pushurl and
# url.<base>.pushInsteadOf -- by reading back which of two bare repositories
# had actually received refs/karr/*. That is a published board that never
# reached the remote, with nothing failing for the CLI fallback to catch, so
# the fallback is put in front of the push instead: the git CLI lands at the
# push URL in every one of these cases, which is where this remote's board
# belongs.
#
# Narrow on purpose. An ordinary board has no push URL at all, so this is one
# NULL check and no string work; a push URL identical to the fetch URL is the
# same repository either way; and where the push URL is a real transport
# libgit2 is correct, which is where all the ssh and https boards are. What is
# left over is the shape above -- and a fetch URL that is not local, where the
# native push would fail rather than misdirect (it opens a URL that is no path)
# and the CLI is the route regardless.
#
# Returns the reason as a message, or the empty list when the push may run
# natively. The message is what App::karr::Git/last_error carries when
# KARR_NO_CLI_FALLBACK leaves no route to take instead: a named refusal, rather
# than a success that went somewhere else.
sub _misdirected_local_push {
    my ($remote_obj) = @_;
    my $push = _remote_pushurl($remote_obj) or return ();
    my $url  = from_octets( $remote_obj->url // '' );
    return () if $push eq $url;
    return () unless _is_local_url($push);
    return "the remote's push URL ($push) is a local path different from its "
      . "fetch URL ($url), and libgit2's local transport writes to the fetch "
      . "URL regardless (#208) -- the git CLI is the only route that lands "
      . "where this remote points";
}

# Send @$refspecs and report the outcome the way every caller here needs it:
# native transport first, CLI fallback on a transport failure, and a per-ref
# rejection turned into a false return with last_error and push_rejections set.
# The three public pushes -- the board's, a single helper ref's and the fleet
# namespace's -- differ in what they send and in what they do afterwards, never
# in this, so it is written once.
#
# %opt: native_only => bool, for the guarded board push's native route
# (_push_guarded_native), which only runs because the CLI cannot or may not:
# no CLI fallback, and a misdirected push URL (#208) is the named refusal it is
# under KARR_NO_CLI_FALLBACK. negotiation => coderef, handed to Git::Native's
# push as is: it sees each update with the remote's current value and can
# veto the whole push before anything is sent.
sub _push_refspecs {
    my ( $self, $remote, $refspecs, %opt ) = @_;
    my $repo = $self->_repo or return 0;
    $self->{_push_rejections} = [];
    $self->{_push_updated}    = [];
    my $fallback = sub {
        return 0 if $opt{native_only};
        return $self->_cli_transport( 'push', $remote, $refspecs );
    };

    my $result;
    my $ok = try {
        my $r = $repo->remote($remote);
        if ( my $why = _misdirected_local_push($r) ) {
            $self->{_last_error} = $why;
            return $fallback->();
        }
        $result = $r->push(
            refspecs    => $refspecs,
            credentials => _default_credentials_cb(),
            ( $opt{negotiation} ? ( negotiation => $opt{negotiation} ) : () ),
        );
        1;
    } catch {
        $self->{_last_error} = _error_text($_);
        # Classified from the exception itself, which carries libgit2's code;
        # a CLI fallback that runs replaces this with its own verdict.
        $self->_note_push_failure( $remote,
            _classify_push_error( $_, $self->_push_context($remote) ) );
        $fallback->();
    };
    return 0 unless $ok;
    return $self->_accept_push_result( $remote, $result ) ? 1 : 0;
}

# The fetch half of the same: native first, CLI fallback, no reconciliation.
# An empty @$refspecs means the remote's configured ones.
#
# %opt: prune => bool; native_only => bool, no CLI fallback (see
# _push_refspecs).
sub _fetch_refspecs {
    my ( $self, $remote, $refspecs, %opt ) = @_;
    my $repo = $self->_repo or return 0;
    my $native_only = delete $opt{native_only};
    return try {
        my $r = $repo->remote($remote);
        $r->fetch(
            refspecs    => $refspecs,
            credentials => _default_credentials_cb(),
            ( $opt{prune} ? ( prune => 1 ) : () ),
        );
        1;
    } catch {
        $self->{_last_error} = _error_text($_);
        $native_only ? 0 : $self->_cli_transport( 'fetch', $remote, $refspecs, %opt );
    };
}

sub push {
    my ( $self, $remote, $refspec, %opt ) = @_;
    $remote //= 'origin';
    $self->{_push_failure} = undef;
    $self->{_push_sent}    = 0;
    my $repo = $self->_repo or return $self->_settle_push( $remote, 0 );
    $refspec //= BOARD_REFSPEC;
    my $board = $refspec eq BOARD_REFSPEC;
    $self->{_push_stale}      = [];
    $self->{_push_updated}    = [];
    $self->{_push_rejections} = [];

    # No remote is no debt. A tombstone is the record of a deletion this clone
    # owes the remote (TOMBSTONE_ROOT), and _clear_pending_deletes only ever
    # ran after a push that landed -- so a repository with no remote, where
    # this returns before anything else happens, kept one ref per deleted card
    # forever, each of them holding the deleted commit reachable (#197).
    #
    # Settled here rather than given a retention age, because a tombstone is
    # push bookkeeping: keeping the card recoverable is a side effect of
    # pointing it at the deleted commit, not its job, nothing reads one back,
    # and an age limit would need a deletion time this ref does not carry (its
    # commit's date is when the card was last written) plus a policy to
    # configure. The unpleasant case decides it: with the record kept, adding
    # a remote later makes the first push publish every deletion ever made
    # here, and a push checks no board identity -- #95 guards the pull -- so a
    # board that happens to have cards at those paths loses them.
    #
    # has_pending_deletes, the auto-fetch guard (#173), still reads correctly:
    # it is only consulted after has_remote, and without a remote there is
    # nothing to fetch back.
    unless ( $repo->has_remote($remote) ) {
        $self->_settle_local_deletes(BOARD_ROOT) if $board;
        return 1;
    }

    my $ok = !$board     ? $self->_push_refspecs( $remote, [$refspec] )
           : $opt{force} ? $self->_push_board_forced($remote)
           :               $self->_push_namespace_guarded( $remote, BOARD_ROOT, MIRROR_ROOT );
    # A custom refspec is sent as given and nobody counts what it expanded to.
    $self->{_push_sent} = 1 if $ok && !$board;
    return $self->_settle_push( $remote, $ok );
}

# The board push as it was before k322, for `karr sync --push --force` alone:
# every local board ref under the forced refspec, whatever the remote holds.
# It is the one way to put this board back over a remote that is empty or
# carries a different board -- the two refusals a pull makes (#82, #95) -- where
# a guarded push can only find every expectation broken.
sub _push_board_forced {
    my ( $self, $remote ) = @_;

    # A board push publishes exactly two things: the local refs as they stand
    # here, and the deletions this clone recorded. It used to publish a third
    # -- "and nothing else exists", via prune -- which is a claim no clone is
    # in a position to make: a card another clone created a second ago is one
    # this one has never seen, and pruning deleted it off the remote, after
    # which _mirror_local_state made the mirror agree and the next pull read
    # it as a deletion the remote had made and removed the card locally too.
    # Eight parallel creates in one clone lost a whole card that way, and one
    # `karr sync --push` from a clone that had not pulled did it on its own
    # (#178).
    #
    # The snapshot is read before the push rather than after: the refspec is
    # expanded inside the push, so a ref written in between is published
    # without being in the snapshot -- which leaves the mirror lagging the
    # remote, the direction that converges harmlessly (see
    # _mirror_local_state). Reading it afterwards is the direction that
    # loses cards: the mirror would claim refs the push never carried.
    my $local      = $self->ref_oids(BOARD_ROOT) || {};
    my $tombstones = $self->_pending_deletes;
    # A tombstone whose ref is back on the board is stale, not a deletion:
    # `karr restore` deletes refs/karr/meta/board-id on its way through and
    # writes it straight back (#95), and publishing that tombstone would take
    # the board's identity off the remote.
    my @deletes = grep { !exists $local->{$_} } sort keys %$tombstones;
    my @refspecs = ( BOARD_REFSPEC, map { ":$_" } @deletes );

    return 0 unless $self->_push_refspecs( $remote, \@refspecs );

    $self->{_push_sent} =
        $self->_count_unmirrored( $remote, $local, BOARD_ROOT ) + @deletes;

    # A push that went through put the local refs on the remote and took the
    # published deletions off it, so the mirror follows both. Without this
    # every ref this clone ever pushed would still look "changed locally" on
    # the next pull, and the other agent's perfectly ordinary update would be
    # reported as a conflict.
    $self->_mirror_local_state( $remote, $local, \@deletes );
    $self->_clear_pending_deletes( $tombstones, \@deletes );
    return 1;
}

# How many of %$local the mirror of $root does not hold as they are: what a
# forced push of that snapshot actually changed on the remote, as far as this
# clone knows. Read before the mirror is moved to match.
sub _count_unmirrored {
    my ( $self, $remote, $local, $root ) = @_;
    my $mirror_root = $root eq BOARD_ROOT ? MIRROR_ROOT : FOUNDATION_MIRROR_ROOT;
    my $prefix  = $self->_mirror_prefix( $remote, $mirror_root );
    my $tracked = $self->ref_oids($prefix) || {};
    return scalar grep {
        !_same_oid( $local->{$_}, $tracked->{ $prefix . substr( $_, length $root ) } )
    } keys %$local;
}

# The board push (k322). It sends exactly the refs this clone changed since it
# last synced, and each one only on the condition that the remote still holds
# what this clone last saw there -- the mirror's value, or nothing at all for a
# ref the mirror does not have, which makes a new card create-only.
#
# The forced push before it carried no such condition, and the window between
# a command's pull and its push was enough to lose work: a second clone that
# pushed in it had its ref replaced, and because the loser had already pushed,
# its next pull adopted the winner's version as an ordinary remote update --
# no conflict parked on either side. `create` lost a card that way (both clones
# allocated the same id from the same counter), and `pick` handed one card to
# two agents.
#
# A ref whose expectation fails is not sent again as it is: it is stale, and
# the caller has to pull in what the other clone published before anything of
# its own goes out (push_stale, and App::karr::Role::SyncLifecycle/sync_after).
#
# Refs where the board and the mirror agree are not sent at all. They carry
# nothing the remote has not seen, and sending them anyway is exactly the write
# over a version this clone has never seen. Since k324 the mirror only claims
# what the board has taken, so "agrees with the mirror" means "nothing to say".
# The fleet has the same guard, against its own mirror and tombstones (k390).
sub _push_namespace_guarded {
    my ( $self, $remote, $root, $mirror_root ) = @_;

    # Take the tombstones before the mirror. A concurrent publisher can
    # publish a new ref and delete it locally; its new tombstone must not
    # be discarded as unseen on the strength of an older mirror.
    my $tombstones = $self->_pending_deletes($root);
    # Read the lease before the local value. A concurrent pull adopts the
    # remote ref before advancing its mirror; the other order could pair
    # an old local value with a new lease and rewind the remote.
    my $prefix     = $self->_mirror_prefix( $remote, $mirror_root );
    my $tracked    = $self->ref_oids($prefix) || {};
    my $local      = $self->ref_oids($root) || {};
    my $seen = sub { $tracked->{ $prefix . substr( $_[0], length $root ) } };

    my ( %send, %expect, @unseen );
    for my $ref ( keys %$local ) {
        my $was = $seen->($ref);
        next if _same_oid( $local->{$ref}, $was );
        $send{$ref}   = $local->{$ref};
        $expect{$ref} = $was;
    }
    for my $ref ( keys %$tombstones ) {
        # Back on the board: a stale tombstone, not a deletion (see
        # _push_board_forced).
        next if exists $local->{$ref};
        my $was = $seen->($ref);
        # A ref the remote never had, as far as this clone knows, is no
        # deletion to publish: whatever sits at that name over there is
        # somebody else's, and deleting it is the loss #178 was.
        if ( !defined $was ) { CORE::push @unseen, $ref; next }
        $send{$ref}   = undef;
        $expect{$ref} = $was;
    }

    unless (%send) {
        $self->_clear_pending_deletes( $tombstones, \@unseen );
        return 1;
    }

    # The native route is not atomic (k348), nor is the CLI's against a
    # server without atomic pushes (k367). Mirror exactly what landed, so
    # the next push does not send it again under a broken expectation.
    # Keep the selection even on failure: a rejected log push need not
    # have included the step at all. The success count stays zero then.
    $self->{_push_sent} = \%send;
    my $ok = $self->_push_guarded( $remote, \%send, \%expect );
    my $landed = $ok ? [ keys %send ] : $self->{_push_landed};
    my @deletes = $self->_mirror_sent( $remote, \%send, $landed, $root, $mirror_root );
    if ($ok) {
        $self->_clear_pending_deletes( $tombstones, [ @deletes, @unseen ] );
        return 1;
    }
    $self->_clear_pending_deletes( $tombstones, \@deletes ) if @deletes;

    # A tick can push again after a partial failure. Its next take-back
    # must not turn a published step or log into an edit in reverse.
    if ( $root eq FOUNDATION_ROOT && ( my $journal = $self->{_journal} ) ) {
        for my $ref (@$landed) {
            delete $journal->{$ref}
                if $journal->{$ref} && _same_oid( $journal->{$ref}[1], $send{$ref} );
        }
    }
    return 0;
}

# Move the mirror to what a guarded push put on the remote: @$landed, the refs
# of %$send that landed, at the value sent, and the deletions among them off
# it. Returns those deletions, whose tombstones the caller clears.
sub _mirror_sent {
    my ( $self, $remote, $send, $landed, $root, $mirror_root ) = @_;
    return unless $landed && @$landed;
    my @deletes = grep { !defined $send->{$_} } sort @$landed;
    $self->_mirror_local_state( $remote,
        { map { $_ => $send->{$_} } grep { defined $send->{$_} } @$landed },
        \@deletes, $root, $mirror_root );
    return @deletes;
}

# Send %$send (ref => oid, undef = delete), each only while the remote holds
# $expect->{ref} (undef = nothing). Returns 1 when everything landed, 0
# otherwise with last_error set, and push_stale or push_rejections saying
# which refs and why.
#
# The git CLI is the route: --force-with-lease is git's name for this exact
# condition, checked against the remote's own advertisement and then held by
# receive-pack's compare-and-swap on the update, so nothing can slip in
# between, and --atomic lands all of it or none. libgit2 has no lease option;
# the native route builds one from the push's negotiation callback (k366),
# but it cannot push atomically (k348). So the native transport is the
# fallback here, the reverse of every other transport call in this class, and
# only where the CLI cannot run at all or KARR_NO_CLI_FALLBACK forbids it.
#
# A failed push can still have landed part of %$send: the native route is not
# atomic, and neither is the CLI's against a server without atomic pushes.
# Those refs, the ones the remote reported as written, are left in
# push_landed for the caller to mirror; it is empty after a push that landed
# nothing or did not say.
sub _push_guarded {
    my ( $self, $remote, $send, $expect ) = @_;
    $self->{_push_landed} = [];
    unless ( $ENV{KARR_NO_CLI_FALLBACK} ) {
        my $done = $self->_push_guarded_cli( $remote, $send, $expect );
        return $done unless $done eq 'unavailable';
    }
    return $self->_push_guarded_native( $remote, $send, $expect );
}

# --atomic as well: either every ref lands or none does. A push that landed the
# activity log entry and lost the card it talks about would publish exactly
# the half that take_back_journal is there to withdraw. A server too old for
# it gets the push without, and then the refs its porcelain lists as accepted
# are left in push_landed (k367).
sub _push_guarded_cli {
    my ( $self, $remote, $send, $expect, $no_atomic ) = @_;
    my @refs = sort keys %$send;
    my @args = (
        'push', '--porcelain', ( $no_atomic ? () : '--atomic' ),
        map( { "--force-with-lease=$_:" . ( $expect->{$_} // '' ) } @refs ),
        $remote,
        # The OID, not the local ref name: what goes out is exactly the
        # snapshot the expectations and the mirror update are made from, even
        # if another process of this clone writes the ref in between.
        map( { defined $send->{$_} ? "$send->{$_}:$_" : ":$_" } @refs ),
    );

    my $native = $self->{_last_error};
    my $run    = $self->_run_git(@args);

    if ( $run->{failure} eq 'start' ) {
        $self->{_last_error} = "git CLI unavailable: $run->{err}"
          . ( defined $native ? " (native: $native)" : '' );
        return 'unavailable';
    }
    my $detail = $run->{err};
    $detail =~ s/\s+\z//;
    my $suffix = length $detail ? ": $detail" : '';
    if ( $run->{failure} eq 'timeout' ) {
        $self->{_last_error} = "git push timed out after $run->{timeout}s and "
          . "was killed$suffix";
        $self->_note_push_failure( $remote,
            unreachable => "the push timed out after $run->{timeout}s" );
        return 0;
    }
    if ( my $sig = $run->{status} & 127 ) {
        $self->{_last_error} = "git push was killed by signal $sig$suffix";
        $self->_note_push_failure( $remote,
            _classify_push_error( $self->{_last_error}, $self->_push_context($remote) ) );
        return 0;
    }
    # Like the native result's updated list, this is evidence of a write.
    # An '=' line is good enough to mirror but not to win a step claim.
    $self->{_push_updated} = _push_porcelain_accepted( $run->{out}, 1 );
    return 1 unless $run->{status} >> 8;

    # Denied before the refusals are settled: a remote this clone may not
    # write still lists every ref as refused -- "unpacker error", or "atomic
    # transaction failed", which _settle_guarded_rejections would read as
    # stale and answer with a pull and two more rounds (k333). The porcelain
    # goes into the verdict all the same: a ref refused for a reason of its
    # own (a hook declining) makes it a rejection, whatever the hook printed.
    my $rejected = _parse_push_porcelain( $run->{out} );
    my ( $class, $reason ) = _classify_push_error( $detail,
        $self->_push_context( $remote, rejected => $rejected ) );
    if ( $class eq 'denied' ) {
        $self->{_last_error} = "git push failed: $detail";
        $self->_note_push_failure( $remote, $class, $reason );
        return 0;
    }

    # A server without atomic pushes gets the push ref by ref (see below), and
    # that one can land partly, like the native route (k348): the refs the
    # porcelain lists as accepted are on the remote, whatever else failed, and
    # the caller mirrors them (k367). After an --atomic push that failed the
    # porcelain lists none but those already up to date there.
    #
    # Not after a denial, above: the caller takes the command's refs back
    # then, the landed ones included, and a mirror that said the remote has
    # them would make the next push rewind them there. Left unmirrored, the
    # next pull adopts them from the remote instead.
    my %sent = map { $_ => 1 } @refs;
    $self->{_push_landed} =
        [ grep { $sent{$_} } @{ _push_porcelain_accepted( $run->{out} ) } ];

    # The summary makes every ref collateral, but the remote's diagnostic says
    # its ref store could not create a directory. That is not a stale lease:
    # it can be EACCES, EROFS, ENOSPC or a directory/file conflict, none of
    # which says the clone lacks write access either. Keep the diagnostic and
    # the existing 'other' verdict instead of letting the collateral path turn
    # it into stale and make create reapply itself (k347).
    if ( $class eq 'other' && _is_remote_ref_directory_create_failure($detail) ) {
        $self->{_last_error} = "git push failed: $detail";
        $self->_note_push_failure( $remote, $class, $reason );
        return 0;
    }

    unless (@$rejected) {
        # A server too old for atomic pushes says so before a single ref is
        # considered. The expectations still hold ref by ref without it.
        return $self->_push_guarded_cli( $remote, $send, $expect, 1 )
            if !$no_atomic && $detail =~ /does not support --atomic/i;
        $self->{_last_error} = "git push failed: $detail";
        $self->_note_push_failure( $remote, $class, $reason );
        return 0;
    }
    return $self->_settle_guarded_rejections( $remote, $rejected,
        _count_push_porcelain_accepted( $run->{out} ) );
}

# Without the CLI the expectations are checked in the push's negotiation
# callback (k366): libgit2 calls it once the remote has advertised its refs
# and before anything is sent, with one update per ref and the remote's
# current value of it as src (undef for a ref the remote does not have). One
# expectation the remote no longer meets vetoes the whole push, so nothing
# lands, and it is reported stale like the CLI's --force-with-lease refusal.
# Over the smart protocol the update then carries that same old value, which
# receive-pack checks once more as it writes.
sub _push_guarded_native {
    my ( $self, $remote, $send, $expect ) = @_;

    my @stale;
    my $lease = sub {
        @stale = sort map { $_->{dst_refname} } grep {
            exists $expect->{ $_->{dst_refname} }
              && !_same_oid( $_->{src}, $expect->{ $_->{dst_refname} } )
        } @_;
        return !@stale;
    };

    my @refspecs = map { defined $send->{$_} ? "+$_:$_" : ":$_" } sort keys %$send;
    return 1 if $self->_push_refspecs( $remote, \@refspecs,
        native_only => 1, negotiation => $lease );
    return $self->_report_stale( $remote, \@stale ) if @stale;

    my $rejected = $self->push_rejections;
    return 0 unless @$rejected;
    # libgit2 pushes ref by ref, with no --atomic to ask for: the refs it did
    # not reject are on the remote now (k348). Taking them back is no option
    # -- that would be a second, unguarded push over refs another clone may
    # already have pulled, against the remote that just refused part of the
    # first -- so the push is reported as what it was, partly landed, and the
    # caller mirrors what the remote said it wrote.
    my %updated = map { $_ => 1 } @{ $self->{_push_updated} || [] };
    $self->{_push_landed} = [ grep { $updated{$_} } sort keys %$send ];
    return $self->_settle_guarded_rejections( $remote, $rejected,
        scalar( keys %$send ) - @$rejected );
}

# Sort the refused refs of a guarded push into the answers it can get:
#
#   stale        "stale info": the remote no longer holds what this clone
#                expected, so another clone published that ref (k322).
#   contended    a concurrent push held the ref, in the words
#                _is_contended_push_reason knows. Whether that push landed is
#                not known yet; the caller pushes again under the same
#                expectations, and that attempt comes back stale if it did.
#   collateral   "atomic push failed" / "atomic transaction failed": nothing
#                wrong with this ref, it went down with the others.
#   refused      everything else, the server's final answer (#84).
#
# One refusal makes the push final, whatever else came back. A push that only
# reports collateral had its transaction fail as a whole, which is the
# compare-and-swap losing too.
sub _settle_guarded_rejections {
    my ( $self, $remote, $rejected, $accepted ) = @_;
    my ( @stale, @contended, @collateral, @refused );
    for my $entry (@$rejected) {
        my $reason = $entry->{reason} // '';
        if ( $reason =~ /stale info/i ) {
            CORE::push @stale, $entry->{ref};
        }
        elsif ( _is_contended_push_reason($reason) ) {
            CORE::push @contended, $entry;
        }
        elsif ( $reason =~ /atomic/i ) {
            CORE::push @collateral, $entry->{ref};
        }
        else {
            CORE::push @refused, $entry;
        }
    }

    # A refusal is final, whatever else came back with it. Contention -- a
    # concurrent push held the ref -- is not yet known to be stale: the caller
    # pushes again under the same expectations (push_contention), and that
    # attempt comes back stale if the other push did land.
    if ( @refused || ( @contended && !@stale ) ) {
        my $rejections = @refused ? \@refused : \@contended;
        $self->{_push_rejections} = $rejections;
        $self->{_last_error} =
            _push_rejection_error( $remote, $rejections, $accepted );
        $self->_note_push_failure( $remote,
            rejected => _first_line( $self->{_last_error} ) );
        return 0;
    }
    $self->{_push_rejections} = [];
    return $self->_report_stale( $remote, @stale ? \@stale : \@collateral );
}

sub _report_stale {
    my ( $self, $remote, $stale ) = @_;
    $self->{_push_stale} = [ sort @$stale ];
    my $names = join ', ', map {
        index( $_, BOARD_ROOT ) == 0 ? substr( $_, length BOARD_ROOT ) : $_
    } @{ $self->{_push_stale} };
    $self->{_last_error} = "the remote '$remote' changed $names since this "
      . "clone last synced";
    $self->_note_push_failure( $remote, stale => $self->{_last_error} );
    return 0;
}

# Which ref this guarded push actually changed, even on a partial failure.
# Neither an empty push nor an already up-to-date ref grants a claim (k390).
sub push_updated {
    my ( $self, $ref ) = @_;
    return scalar grep { $_ eq $ref } @{ $self->{_push_updated} || [] };
}


sub push_stale {
    my ($self) = @_;
    return $self->{_push_stale} || [];
}



# %opt: accept_wipe => bool, the caller's answer to _refuse_wholesale_wipe;
# accept_foreign => bool, its answer to _check_board_identity. Only
# `karr sync --prune` sets the first and `karr sync --accept-foreign-board`
# the second; every other pull refuses to reconcile the whole board out of
# existence, or onto a different board (#82, #95).
sub pull {
    my ( $self, $remote, %opt ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return 0;
    return 1 unless $repo->has_remote($remote);
    # What the pull writes is the remote's, not the command's (_journal_wants).
    local $self->{_journal_paused} = 1;

    my $refspec = $self->_fetch_refspec($remote);

    # A fetch that fails is simply over: it wrote, at most, into FETCH_ROOT,
    # which nothing reads until a fetch has succeeded. The mirror -- the remote
    # state at the last sync -- has not moved, so there is nothing to put back.
    return 0 unless $self->_fetch_refspecs( $remote, [$refspec], prune => 1 );

    $self->_check_board_identity( $remote, $opt{accept_foreign} );
    $self->_reconcile_with_mirror( $remote, $opt{accept_wipe} );
    $self->_raise_next_id_to_floor;
    return 1;
}


# The identity half of the pull guards (#95), run after the fetch and before
# any reconciliation. The wipe guard cannot see this case at all: a remote
# swapped for a DIFFERENT non-empty board -- a stale clone, a re-initialised
# origin, a typo in the remote URL -- has plenty of refs, just not this
# board's, and reconciliation used to converge the local board onto it in one
# step, silently and totally. The four shapes a pull can meet:
#
#   both sides stamped, ids differ   the remote was swapped -> refuse, mirror
#                                    rolled back, unless the caller opted in
#                                    with accept_foreign
#   remote stamped, local not        a clone's first pull -> reconciliation
#                                    adopts the id ref along with the board
#   local stamped, remote not        a pre-change remote (or one an old karr
#                                    pruned the stamp off with its forced,
#                                    pruning push) -> keep the local id; the
#                                    next push re-arms the remote
#   neither stamped                  a pre-change board -> stamp it now, and
#                                    the ordinary push path arms the remote
#
# An absent id is never a refusal by itself: an empty remote remains the wipe
# guard's case, and a non-empty one a board from before identities existed.
sub _check_board_identity {
    my ( $self, $remote, $accept_foreign ) = @_;
    my $prefix    = $self->_fetch_prefix($remote);
    my $remote_id = $self->_read_id_ref( $prefix . 'meta/board-id' );
    my $local_id  = $self->read_board_id_ref;

    if ( defined $remote_id && defined $local_id && $remote_id ne $local_id ) {
        return if $accept_foreign;
        # The foreign board sits under FETCH_ROOT and the mirror has not seen
        # it, so the refusal repeats on the next pull without anything having
        # to be put back first.
        die "karr: refusing to sync: the remote '$remote' is a different board.\n"
          . "This clone has been syncing with board $local_id, but the remote "
          . "now presents board $remote_id.\n"
          . "That is what a re-initialised origin, an edited remote URL, or a "
          . "stale clone pointed at the wrong repository looks like.\n"
          . "Check the remote first (git remote -v). Then either republish this "
          . "board over it with 'karr sync --push --force', or -- if the remote's board "
          . "really is the one you want now -- adopt it with 'karr sync "
          . "--accept-foreign-board'.\n";
    }

    if ( defined $local_id && !defined $remote_id ) {
        # A pre-change karr's forced, pruning push drops the stamp off the
        # remote while the rest of the board stays. That remote is still this
        # board, so keep the identity continuous, or reconciliation would read
        # the missing ref as "the remote deleted the id" and strip it here too.
        # Only while the remote still IS a board -- an empty one is the wipe
        # guard's case, and the stamp must not count as a survivor there.
        #
        # The mirror slot is what goes, so that the local stamp reads as work
        # this clone has not published yet -- which is what it now is: the
        # remote has none, and the mirror said it had. Reconciliation keeps it
        # (L != T, R == T) and the next push re-arms the remote with it,
        # create-only. Pointing the fetched slot at the local stamp instead, as
        # this used to, kept the stamp too, but made board and mirror agree on
        # it, and a guarded push sends nothing the mirror already has (k322).
        my $remote_now = $self->ref_oids($prefix) || {};
        if ( %$remote_now ) {
            my $slot = $self->_mirror_prefix($remote) . 'meta/board-id';
            # Unchecked, this was the same defect as #154 one ref over: the
            # mirror would keep saying the remote has the stamp,
            # reconciliation would read its absence as "the remote deleted the
            # id" and strip it here too, and the next clone to pull would meet
            # a board that had lost its identity. Stopping leaves the local
            # stamp untouched, and the next pull tries again.
            unless ( $self->_delete_ref_untracked($slot) ) {
                die "karr: could not update the mirror of '$remote' "
                  . "($slot).\n"
                  . "Another karr process is writing it, or a .lock file under "
                  . ".git/refs/ was left behind by one that was killed.\n"
                  . "The pull stopped before reconciling: going on would strip "
                  . "this board's identity stamp. Clear the lock and run 'karr "
                  . "sync' again.\n";
            }
        }
        return;
    }

    if ( !defined $remote_id && !defined $local_id ) {
        # Only when there is a board to name at all: an empty clone pulling
        # an empty remote gets no stray meta ref.
        my $remote_now = $self->ref_oids($prefix)    || {};
        my $local      = $self->ref_oids(BOARD_ROOT) || {};
        $self->ensure_board_id_ref if %$remote_now || %$local;
    }
    return;
}

# Bring the local board in line with the remote, one ref at a time, using
# L = local, T = the mirror (the remote state this board was last reconciled
# against) and R = what the fetch just brought in (the remote now).
#
#   L == T, R exists       the local ref carries nothing the remote has not
#                          seen -> take R. This is the #40 fix: without it the
#                          stale local ref survived the pull and the next push
#                          force-wrote it over the other agent's work.
#   L == T, R gone         the remote deleted it -> delete it here too (#49).
#   L != T, R == T         only this clone moved: work that was written but
#                          never pushed -> keep it exactly as it is. Covers a
#                          local deletion too, which must stay deleted rather
#                          than being restored from a remote that has not been
#                          told about it yet.
#   L != T, R != T         both sides moved. Join proven activity log appends
#                          and keep the further id counter. Otherwise R takes
#                          the slot -- including when R is a deletion -- but
#                          the local version is parked and the user is told.
#
# A clone that predates the mirror has T empty everywhere, so every ref reads
# as "changed locally". That degrades to the right outcome: refs that already
# match the remote are left alone (the normal case for a clone that pushes at
# the end of every command), a remote-only update is still adopted -- with one
# spurious conflict report -- and nothing local is dropped. From the next pull
# on the mirror is populated and the answers are exact.
# The decision is taken for every ref before any of it is applied, because the
# guard against a wholesale wipe (#82) is a property of the plan as a whole,
# not of a single ref, and it has to fire before the first deletion lands.
sub _reconcile_with_mirror {
    my ( $self, $remote, $accept_wipe ) = @_;
    my $repo = $self->_repo or return;

    my $prefix = $self->_mirror_prefix($remote);
    my ( $plan, $survivors, $deletes, $settled ) =
        $self->_mirror_plan( BOARD_ROOT, $prefix, $self->_fetch_prefix($remote) );
    my @plan = @$plan;

    $self->_refuse_wholesale_wipe( $remote, $deletes )
        if $deletes && !$survivors && !$accept_wipe;

    # Refs the board already agrees with the remote on, where only the mirror
    # is behind -- the other half of a pull that stopped partway (k324).
    $self->_advance_mirror_ref( $prefix, BOARD_ROOT, @$_ ) for @$settled;

    my ( @conflicts, @unapplied, @unmirrored );
    for my $step (@plan) {
        my ( $ref, $oid, $local, $conflict, $base ) = @$step;
        # Segment zero and its rotated siblings. Guard even a plain adoption:
        # an append after planning can turn that into a conflict too.
        my $log = $ref =~ m{\Arefs/karr/log/[A-Za-z0-9._%-]+/[A-Za-z0-9._%-]+(?:\+[0-9]{6,})?\z};
        my $joined = $log && $conflict
            ? $self->_joined_log_oid( $repo, $base, $local, $oid ) : undef;
        $conflict = 0 if defined $joined;

        # Nothing to park when the local side of a conflict is a deletion:
        # there is no commit left to keep reachable, but the clone that made
        # that deletion is still told the remote undid it. A park that did not
        # land counts as the step failing: half-applying it would drop the
        # local commit with nowhere to point the report at.
        my $parked = $conflict && defined $local
            ? $self->_park_conflicting_local( $remote, $ref, $local )
            : 1;

        my $applied = $parked && $self->_adopt_remote_ref( $ref, $joined // $oid,
            $log ? ( expected_old => $local ) : () );
        if ($applied) {
            # Always mirror R, not the join: the local suffix (like a further
            # id counter) is still unpushed work against that exact revision.
            my $advanced = $self->_advance_mirror_ref( $prefix, BOARD_ROOT, $ref, $oid,
                $log ? ( expected_old => $base ) : () );
            if ( $log && !$advanced ) {
                # With T still behind, a retry cannot tell our join from
                # independent equal appends. Restore L only while the mirror
                # still has T and the live ref still holds our exact join.
                my $slot = $prefix . substr( $ref, length BOARD_ROOT );
                my $restored = defined $joined && _same_oid( $self->_ref_oid($slot), $base )
                    && $self->_write_ref_untracked( $ref, $local, expected_old => $joined );
                CORE::push @unmirrored, defined $joined && !$restored
                    ? "$ref (could not undo the join)" : $ref;
            }
            # KEPT_LOCAL is the counter declining the remote's older value
            # (see _adopt_next_id_ref). It is not a conflict to report: the
            # warning says the remote version is now in place and the local
            # one was parked, and for this ref neither is true.
            CORE::push @conflicts, $ref
                if $conflict && $applied ne KEPT_LOCAL;
            next;
        }

        # The plan was right and the apply failed. The mirror stays where it
        # was for this ref, which is what makes the next pull decide it again
        # (see _advance_mirror_ref), and the pull stops.
        CORE::push @unapplied, $ref;
    }

    # The conflicts that did land are real and still worth reporting, even on
    # the way to the failure below.
    $self->_warn_conflicts( $remote, \@conflicts ) if @conflicts;
    die $self->_unapplied_refs_error( $remote, \@unapplied ) if @unapplied;
    die "karr: could not update the mirror of '$remote' for " . join( ', ', @unmirrored )
      . ". The pull stopped before pushing. Run 'karr sync' again.\n" if @unmirrored;
    return;
}

# A missing base (including two independently opened segments), a rewrite or
# anything other than complete activity records leaves the usual park in force.
# Decode only to validate: neither re-encoding nor sorting by time preserves
# the original lines of two writers logging in the same second (k385).
sub _joined_log_oid {
    my ( $self, $repo, $base_oid, $local_oid, $remote_oid ) = @_;
    return unless defined $base_oid && defined $local_oid && defined $remote_oid;
    my ( $base, $local, $remote ) = map { $self->_content_at_oid( $repo, $_, exact => 1 ) }
        ( $base_oid, $local_oid, $remote_oid );
    return unless length $base && index( $local, $base . "\n" ) == 0
                               && index( $remote, $base . "\n" ) == 0;

    # Only T is known to be shared. Equal first lines after T could be
    # independent events, or the remote prefix of an interrupted join whose
    # mirror never moved. Neither dropping one nor keeping both is safe.
    my $start = length($base) + 1;
    my $suffix = substr( $local, $start );
    my ($left)  = split /\n/, $suffix, 2;
    my ($right) = split /\n/, substr( $remote, $start ), 2;
    return unless defined $left && defined $right && $left ne $right;

    # R must itself be a prefix on the next pull. Keep every line after
    # the fork, including repetitions within and across the two tails.
    my $joined = $remote . "\n" . $suffix;
    my %actions = map { $_ => 1 } App::karr::ActivityLog->ACTIONS;
    for my $line ( split /\n/, $joined, -1 ) {
        my $entry = eval { json_decode($line) };
        return unless ref $entry eq 'HASH';
        return if grep { ref $entry->{$_} } qw( ts action agent task_id detail );
        return unless $actions{ $entry->{action} // '' } && length( $entry->{agent} // '' )
            && ( $entry->{task_id} // '' ) =~ /\A[1-9][0-9]*\z/;
        my ($date) = ( $entry->{ts} // '' ) =~
            /\A([0-9]{4}-[0-9]{2}-[0-9]{2})T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]Z\z/;
        return unless defined $date && eval { App::karr::Config->validate_due($date); 1 };
    }

    return _oid_hex( $self->_commit_for_content( $repo, $joined ) );
}

# The four cases above, decided for every ref of one namespace and for none of
# them applied. $root is the live namespace (refs/karr/ or refs/karr-foundation/),
# $prefix its mirror for this remote, $fetched where the fetch put the remote's
# current state.
#
# Returns ( \@plan, $survivors, $deletes, \@settled ), where a plan entry is
# [ ref, remote oid (undef = delete), local oid, is a conflict, mirror oid ].
# Keep all three OIDs: a log join must use the exact inputs of this decision.
# The two counts are the wipe guard's evidence (#82); a caller
# with no wipe guard -- the fleet namespace, see FOUNDATION_ROOT -- ignores them.
# @settled lists [ ref, remote oid ] for the refs that need no step because the
# board already holds the remote's version, but whose mirror entry does not say
# so yet.
#
# Shared rather than written once per namespace: the four cases are the whole
# reasoning of this file, and two copies of them would diverge on the first
# ticket that touches one.
sub _mirror_plan {
    my ( $self, $root, $prefix, $fetched ) = @_;

    my $remote_now = $self->ref_oids($fetched) || {};
    my $tracked    = $self->ref_oids($prefix)  || {};
    my $local      = $self->ref_oids($root)    || {};

    my %names = map { $_ => 1 } keys %$local;
    $names{ $root . substr( $_, length $fetched ) } = 1 for keys %$remote_now;
    $names{ $root . substr( $_, length $prefix ) }  = 1 for keys %$tracked;

    my ( @plan, @settled );
    my ( $survivors, $deletes ) = ( 0, 0 );
    for my $ref ( sort keys %names ) {
        my $name = substr( $ref, length $root );
        my ( $l, $r, $t ) = (
            $local->{$ref}, $remote_now->{ $fetched . $name },
            $tracked->{ $prefix . $name },
        );

        if ( _same_oid( $l, $r ) ) {        # already converged
            $survivors++ if defined $l;
            CORE::push @settled, [ $ref, $r ] unless _same_oid( $r, $t );
            next;
        }

        if ( _same_oid( $l, $t ) ) {
            CORE::push @plan, [ $ref, $r, $l, 0, $t ];
            # What the wipe guard counts, and why only here: this branch is
            # the deletion the clone cannot see coming and cannot undo -- it
            # holds nothing of its own for this ref, so nothing is parked and
            # nothing is warned about. Those are the ones that add up to a
            # board disappearing without a word (#82). The case-4 branch below
            # also deletes, but it parks the local version and says so, so it
            # is not a silent loss and does not count. A ref the remote never
            # had (both undef) is not a loss either.
            if    ( defined $r ) { $survivors++ }
            elsif ( defined $l ) { $deletes++ }
        }
        elsif ( _same_oid( $r, $t ) ) {     # unpushed local work: keep it
            $survivors++ if defined $l;
        }
        else {
            CORE::push @plan, [ $ref, $r, $l, 1, $t ];
            $survivors++ if defined $r;
        }
    }
    return ( \@plan, $survivors, $deletes, \@settled );
}

# The invariant the whole reconciliation rests on: the mirror may only claim
# what is actually in place here.
#
# So the mirror entry for a ref moves in exactly one place, here, and only
# after the board holds what the entry is about to say -- the remote's version
# adopted, or the two sides found to agree. An entry that ran ahead of the
# board is how a stopped pull turned into a lost card: the next pull read the
# remote's version as state this clone had already reconciled against, the
# stale local ref came out as L != T, R == T -- "unpushed local work: keep it"
# -- and the push wrote it over the remote's newer card, in every clone, at
# exit 0 (#154, k324).
#
# Normally a miss leaves L == R, so the next pull comes back here. A log
# join instead leaves an unpublished suffix: its caller checks the result
# before pushing, and _joined_log_oid recognises the prefix on retry.
sub _advance_mirror_ref {
    my ( $self, $prefix, $root, $ref, $oid, %guard ) = @_;
    my $name = $prefix . substr( $ref, length $root );
    return defined $oid
        ? $self->_write_ref_untracked( $name, $oid, %guard )
        : $self->_delete_ref_untracked( $name, %guard );
}

# A pull that decided what the remote says and could not put some of it in
# place. Reported as an exception rather than a false return, because the
# caller's next step is the push, and pushing after a partial pull is the
# destructive step: this clone would force-write the older version it still
# holds over the newer one it just failed to take (#154).
sub _unapplied_refs_error {
    my ( $self, $remote, $refs ) = @_;
    my $names = join ', ', @$refs;
    my $those = @$refs == 1 ? 'that ref' : 'those refs';
    return "karr: could not apply the remote's version of $names.\n"
      . "Another karr process is writing $those, or a .lock file under "
      . ".git/refs/ was left behind by one that was killed.\n"
      . "The pull stopped there and nothing was pushed: this clone still "
      . "holds the older version of $those, and pushing it would overwrite "
      . "the remote's.\n"
      . "Clear the lock (or wait for the other process) and run 'karr sync' "
      . "again.\n";
}

# Refuse to reconcile a board out of existence.
#
# "The remote had these refs at the last sync and does not have them now" is a
# well-founded observation once the mirror is in place, and acting on it is
# what makes a `karr delete` propagate and a `karr destroy` take effect across
# clones. It is also indistinguishable from a remote that is empty for the
# wrong reason -- origin re-created or re-initialised, the remote URL edited to
# point somewhere else, a hosting-side restore that rolled the namespace back
# -- and in those, a routine writing command reconciles the whole board down to
# nothing, in one step and without a word (#82).
#
# Nothing in the refs can tell those apart, so the wholesale case, and only
# that one, asks a human. A pull that would leave at least one board ref
# standing is ordinary reconciliation and still runs unattended.
#
# The mirror is not involved: it still describes the board this clone last
# reconciled against, so the next pull meets the same emptied remote, counts
# the same deletions and refuses again. While the fetch wrote the mirror
# itself, it had to be put back first, or the very next pull would have read
# every local ref as unpushed work (L != T, R == T), kept the board, and then
# pushed it back at whatever the remote had become.
sub _refuse_wholesale_wipe {
    my ( $self, $remote, $deletes ) = @_;
    die "karr: refusing to sync: this would delete the whole board.\n"
      . "The remote '$remote' no longer has any of the $deletes board ref"
      . ( $deletes == 1 ? '' : 's' ) . " it had at the last sync.\n"
      . "That is what 'karr destroy' on another clone looks like -- and also "
      . "what a re-created origin, an edited remote URL, or a rolled-back "
      . "hosting-side restore look like.\n"
      . "Check the remote first (git remote -v). Then either republish this "
      . "board with 'karr sync --push --force', or accept the deletion with "
      . "'karr sync --prune'.\n";
}

# Put the remote's answer for one ref in place. An undefined OID is the
# remote's answer too: it means the ref is gone there. Returns whether the
# answer is now in place -- the caller has to act on that, see #154.
sub _adopt_remote_ref {
    my ( $self, $ref, $oid, %guard ) = @_;
    return $self->_adopt_next_id_ref($oid)
        if $ref eq NEXT_ID_REF && defined $oid;
    return defined $oid
        ? $self->_write_ref_untracked( $ref, $oid, %guard )
        : $self->_delete_ref_untracked( $ref, %guard );
}

# The id counter is the one board ref whose value may only ever move forward,
# so it is merged rather than adopted: the remote's value lands only when it
# is ahead of the local one.
#
# Plain last-writer-wins walked it backwards two different ways, and either
# one hands a live id out a second time. Reconciliation decides from a
# snapshot of the local refs and applies that decision later with a forced
# write, so a `karr create` that allocated in between is undone; and the
# remote can legitimately be behind, because every push force-writes the whole
# namespace and a push that started earlier may land after one that started
# later. Eight parallel creates in one clone were enough: the pull reset the
# counter from 7 to 4, the next two creates were handed 4 and 5 again, and
# each overwrote the card already sitting on that ref (#172). The
# compare-and-swap in allocate_next_id_ref cannot defend against this -- it is
# the sole authority for handing out an id, but only while nothing else moves
# the ref it counts on.
#
# The write is compare-and-swapped against the exact revision the comparison
# was made on, so an allocation slipping in between makes the attempt lose and
# read again instead of clobbering it. A local counter that is already ahead
# is left alone and answered with KEPT_LOCAL -- applied, in that this is the
# value both sides converge on and the next push publishes it, but not by
# taking the remote's version, which is what keeps it out of the conflict
# report.
sub _adopt_next_id_ref {
    my ( $self, $oid ) = @_;
    my $repo = $self->_repo or return 0;
    my $remote_id = _parse_next_id( $self->_content_at_oid( $repo, $oid ) );

    my $why;
    my $ok = try {
        $self->_retry_untracked( sub {
            my ( $local_oid, $raw ) = $self->read_ref_with_oid(NEXT_ID_REF);
            return KEPT_LOCAL
                if defined $local_oid && _parse_next_id($raw) >= $remote_id;
            # 0 from the compare-and-swap is contention, not failure: read
            # again and decide again, never retry with the value that lost.
            return () unless $self->_cas_ref_oid( NEXT_ID_REF, $oid, $local_oid );
            return 1;
        } );
    } catch {
        # Same contract as _write_ref_untracked: a refusal is the caller's to
        # interpret, so it comes back as a false answer with the reason parked
        # in last_error, not as an exception out of the middle of a pull.
        $why = _error_text($_);
        0;
    };
    $self->{_last_error} = $why if !$ok && defined $why;
    return $ok;
}

sub _same_oid {
    my ( $left, $right ) = @_;
    return 1 if !defined $left && !defined $right;
    return 0 if !defined $left || !defined $right;
    return $left eq $right ? 1 : 0;
}

# Ref writes that are not board work: reconciling with the remote, and keeping
# the mirror up to date. They deliberately bypass write_ref/delete_ref so that
# $WRITES stays a count of real board edits -- SyncGuard reads it to decide
# whether anything still needs pushing, and counting a pull's own bookkeeping
# there would make read-only commands claim they had unpushed work (#34).
#
# Contention is retried on exactly the terms write_ref and delete_ref use, and
# for the same reason: losing the race for refs/<name>.lock is not a failed
# write, it is a write that has not been attempted yet (#46). Skipping that
# here was half of #154 -- one ref the remote had moved on was not applied
# because another karr held its lock for a few microseconds.
#
# What they do not do is die when the retries run out or the write is refused
# outright. Every caller is bookkeeping that has to decide for itself what a
# miss means: the reconciliation loop has to finish the rest of its plan and
# put the mirror back before it reports, and the mirror rollback behind a
# refusal runs with another exception already on its way out. So the answer is
# a boolean -- and it has to be checked, which is the other half of #154.
sub _retry_untracked {
    my ( $self, $attempt ) = @_;
    my $deadline = Time::HiRes::time() + $CAS_DEADLINE;
    my $try      = 0;
    while (1) {
        my @answer = $attempt->();
        return $answer[0] if @answer;
        last unless _cas_backoff( ++$try, $deadline );
    }
    return 0;
}

sub _write_ref_untracked {
    my ( $self, $ref, $oid, %guard ) = @_;
    my $repo = $self->_repo or return 0;
    my %update = %guard ? %guard : ( force => 1 );

    # Only the failing outcome reaches last_error: a collision that cleared on
    # the second attempt is not something the next command that reads it
    # should find lying around.
    my $why;
    my $ok = $self->_retry_untracked( sub {
        my $wrote = try {
            $repo->reference_create( $ref, $oid, %update );
            1;
        } catch {
            $why = _ref_error( 'write', $ref, $_ );
            return _is_contended_ref_error( $_, defined $guard{expected_old} ) ? undef : 0;
        };
        # Retry a busy lock, not a stale plan. Never switch to a forced
        # write or take a new expected OID without recomputing the join.
        return 0 if !defined $wrote && %guard
            && !_same_oid( $self->_ref_oid($ref), $guard{expected_old} );
        return () unless defined $wrote;    # contended: not attempted yet
        return $wrote;
    } );
    $self->{_last_error} = $why if !$ok && defined $why;
    return $ok;
}

# "Gone" is the goal state, so a ref that is not there is this call's success
# and not a failure to report -- unlike delete_ref, whose 0 answers the
# different question of whether this call was the one that removed it (#119).
sub _delete_ref_untracked {
    my ( $self, $ref, %guard ) = @_;
    my $repo = $self->_repo or return 0;

    my $why;
    my $ok = $self->_retry_untracked( sub {
        return 1 unless $repo->reference_exists($ref);
        my $deleted = try {
            if (%guard) {
                # As in delete_ref_cas, delete the reference we checked, not
                # its name. A pull must not leave a deletion tombstone.
                my $reference = $repo->reference($ref);
                return 0 unless _same_oid( $reference->target->hex, $guard{expected_old} );
                $reference->delete;
            }
            else {
                $repo->reference_delete($ref);
            }
            1;
        } catch {
            $why = _ref_error( 'delete', $ref, $_ );
            # Someone else got there first, which is this call's goal state.
            return 1 if blessed($_) && $_->isa('Git::Native::Error')
                      && $_->is_not_found;
            return _is_contended_ref_error( $_, 0 ) ? undef : 0;
        };
        return () unless defined $deleted;
        return $deleted;
    } );
    $self->{_last_error} = $why if !$ok && defined $why;
    return $ok;
}

# The losing side of a conflict, kept reachable. Without this the displaced
# local commit is unreferenced the moment the ref moves and the next gc takes
# it, so "your edit was overwritten" would be a report with nothing behind it.
# One slot per ref: bounded by board size, and a second conflict on the same
# ref has already been reported once.
#
# Returns the parked ref name, or nothing when the park did not land -- in
# which case the caller must leave the local ref alone rather than replace it
# with the remote's, or the warning would point at a ref that was never
# written and the local version really would be gone (#154).
sub _park_conflicting_local {
    my ( $self, $remote, $ref, $oid ) = @_;
    my $parked =
        CONFLICT_ROOT . "/$remote/" . substr( $ref, length BOARD_ROOT );
    return unless $self->_write_ref_untracked( $parked, $oid );
    return $parked;
}

sub _warn_conflicts {
    my ( $self, $remote, $refs ) = @_;
    my $names = join ', ', map { substr $_, length BOARD_ROOT } @$refs;
    warn "karr: this clone and the remote both changed $names since the last "
       . "sync.\n"
       . "The remote version is now in place. The local one is kept at "
       . CONFLICT_ROOT . "/$remote/<name> and is never pushed.\n";
    return;
}

# Make the mirror follow what a push just published: %$local, the snapshot of
# the board refs the push was built from, and @$deleted, the refs it told the
# remote to drop. Nothing else -- a mirror slot the push did not touch belongs
# to a ref another clone published, and claiming it here is how a card the
# remote still has gets read as one the remote deleted (#178).
#
# The one place in this class where a ref write that does not land is harmless,
# so the answers are deliberately not checked. A mirror slot left behind here
# lags the remote instead of running ahead of it, and the next pull converges
# on it either way: the local ref and the remote's already agree (L == R, the
# first case in _reconcile_with_mirror), so the stale T is never consulted.
# The failure mode #154 is about is the opposite one -- a mirror claiming an
# OID that is not in place locally.
sub _mirror_local_state {
    my ( $self, $remote, $local, $deleted, $root, $mirror_root ) = @_;
    return unless $self->_repo;

    $root //= BOARD_ROOT;
    my $prefix = $self->_mirror_prefix( $remote, $mirror_root );
    my $mirror = $self->ref_oids($prefix) || {};

    for my $ref ( keys %{ $local || {} } ) {
        my $name = $prefix . substr( $ref, length $root );
        next if _same_oid( $mirror->{$name}, $local->{$ref} );
        $self->_write_ref_untracked( $name, $local->{$ref} );
    }
    for my $ref ( @{ $deleted || [] } ) {
        my $name = $prefix . substr( $ref, length $root );
        $self->_delete_ref_untracked($name) if exists $mirror->{$name};
    }
    return;
}

# The tombstone for a ref whose deletions are published: same path, under the
# tombstone root of its namespace. Returns nothing for a ref in a namespace
# that has none -- pick locks, the tombstones themselves, the mirrors.
sub _tombstone_name {
    my ( $self, $ref ) = @_;
    for my $ns (@TOMBSTONED) {
        my ( $root, $tomb ) = @$ns;
        return $tomb . '/' . substr( $ref, length $root )
            if index( $ref, $root ) == 0;
    }
    return;
}

# Record that this clone deleted $ref, so the next push tells the remote.
# $oid is the OID the ref points at; read here when the caller does not
# already hold it.
#
# Only the published namespaces leave a tombstone: pick locks under
# refs/karr-local/ are never on the remote to begin with. A tombstone that
# cannot be written is not an error the delete has to fail on -- it degrades to
# a deletion the remote is not told about, which is the same place a killed
# process leaves it, and raising here would fail a delete whose ref is about to
# go regardless.
sub _note_pending_delete {
    my ( $self, $ref, $oid ) = @_;
    my $tombstone = $self->_tombstone_name($ref) or return;
    $oid = ( $self->read_ref_with_oid($ref) )[0] unless defined $oid;
    return unless defined $oid;
    $self->_write_ref_untracked( $tombstone, $oid );
    return;
}

# The refs of one namespace this clone has deleted and not yet published, as
# { ref => [ tombstone ref, its OID ] }. $root defaults to the board's.
sub _pending_deletes {
    my ( $self, $root ) = @_;
    $root //= BOARD_ROOT;
    my ($ns) = grep { $_->[0] eq $root } @TOMBSTONED;
    return {} unless $ns;

    my $prefix = $ns->[1] . '/';
    my $oids = $self->ref_oids($prefix) || {};
    my %pending;
    for my $name ( keys %$oids ) {
        $pending{ $root . substr( $name, length $prefix ) } = [ $name, $oids->{$name} ];
    }
    return \%pending;
}

# Drop the tombstones a successful push has settled: the ones it published as
# deletions, and the stale ones it skipped because the ref was back on the
# board. Only the ones this push read -- a tombstone another process wrote in
# between is that push's to publish, not this one's to discard.
#
# A skipped one is re-checked rather than dropped on the strength of the
# snapshot: the tombstone goes down before the ref does, so a delete running
# in another process is briefly a tombstone whose ref is still there, and
# clearing that on sight would throw away a deletion the push that made it has
# not published yet.
sub _clear_pending_deletes {
    my ( $self, $tombstones, $published ) = @_;
    my %published = map { $_ => 1 } @{ $published || [] };
    for my $ref ( sort keys %{ $tombstones || {} } ) {
        next if !$published{$ref} && !$self->ref_exists($ref);
        my ( $name, $oid ) = @{ $tombstones->{$ref} };
        $self->_delete_ref_untracked( $name, expected_old => $oid );
    }
    return;
}

# The tombstones of $root settled without a push, for the clone that has no
# remote to publish them to: the ones whose ref is really gone are dropped --
# nobody is owed the news -- and so are the stale ones whose ref is back on the
# board, while a delete still in flight in another process is left for the push
# that will make it. Exactly the rules _clear_pending_deletes applies after a
# push, which is why the genuinely deleted ones are handed to it as "published".
#
# The tombstones are read first and the namespace only when there are any: this
# runs on every write in a repository without a remote, and there is almost
# never anything to settle, so the one cheap scan answers for the common case
# and the full one stays off the hot path.
sub _settle_local_deletes {
    my ( $self, $root ) = @_;
    my $tombstones = $self->_pending_deletes($root);
    return unless %$tombstones;

    my $local = $self->ref_oids($root) || {};
    my @gone = grep { !exists $local->{$_} } sort keys %$tombstones;
    $self->_clear_pending_deletes( $tombstones, \@gone );
    return;
}

sub has_pending_deletes {
    my ($self) = @_;
    my @tombstones = $self->list_refs( TOMBSTONE_ROOT . '/' );
    return @tombstones ? 1 : 0;
}


sub push_ref {
    my ( $self, $ref, $remote ) = @_;
    $remote //= 'origin';
    $self->{_push_failure}    = undef;
    $self->{_push_sent}       = 0;
    $self->{_push_stale}      = [];
    $self->{_push_updated}    = [];
    $self->{_push_rejections} = [];
    $ref = $self->validate_helper_ref($ref);
    my $repo = $self->_repo or return $self->_settle_push( $remote, 0 );
    return 1 unless $repo->has_remote($remote);
    my $ok = $self->_push_refspecs( $remote, ["+$ref:$ref"] );
    $self->{_push_sent} = 1 if $ok;
    return $self->_settle_push( $remote, $ok );
}


sub pull_ref {
    my ( $self, $ref, $remote ) = @_;
    $remote //= 'origin';
    $ref = $self->validate_helper_ref($ref);
    my $repo = $self->_repo or return 0;
    return 1 unless $repo->has_remote($remote);
    # Forced for the same reason as the board refspec (#40): helper refs are
    # written by write_ref too, so a helper ref that changed on the remote is
    # never a fast-forward and a non-forced fetch would leave `karr get-refs`
    # quietly serving the stale local copy.
    return $self->_fetch_refspecs( $remote, ["+$ref:$ref"] );
}


# ----- The fleet-coordination namespace: refs/karr-foundation/* (#190) -----

sub pull_foundation {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    my $repo = $self->_repo or return 0;
    return 1 unless $repo->has_remote($remote);

    my $prefix  = $self->_mirror_prefix( $remote, FOUNDATION_MIRROR_ROOT );
    my $fetched = $self->_fetch_prefix( $remote, FOUNDATION_FETCH_ROOT );

    # Into its own namespace, not into the mirror -- exactly as L</pull> does,
    # and for exactly the same reason (FETCH_ROOT).
    my $refspec = '+' . FOUNDATION_ROOT . '*:' . $fetched . '*';
    return 0 unless $self->_fetch_refspecs( $remote, [$refspec], prune => 1 );

    $self->_reconcile_foundation( $remote, $prefix, $fetched );
    return 1;
}


sub push_foundation {
    my ( $self, $remote ) = @_;
    $remote //= 'origin';
    $self->{_push_failure}    = undef;
    $self->{_push_sent}       = 0;
    $self->{_push_stale}      = [];
    $self->{_push_updated}    = [];
    $self->{_push_rejections} = [];
    my $repo = $self->_repo or return $self->_settle_push( $remote, 0 );

    # Same as L</push>, one namespace over: with no remote the tombstones have
    # no reader, and retention deletes fleet refs routinely (#197).
    unless ( $repo->has_remote($remote) ) {
        $self->_settle_local_deletes(FOUNDATION_ROOT);
        return 1;
    }

    return $self->_settle_push( $remote,
        $self->_push_namespace_guarded( $remote, FOUNDATION_ROOT, FOUNDATION_MIRROR_ROOT ) );
}


sub _reconcile_foundation {
    my ( $self, $remote, $prefix, $fetched ) = @_;
    return unless $self->_repo;

    my ( $plan, undef, undef, $settled ) =
        $self->_mirror_plan( FOUNDATION_ROOT, $prefix, $fetched );

    $self->_advance_mirror_ref( $prefix, FOUNDATION_ROOT, @$_ ) for @$settled;

    my ( @conflicts, @unapplied );
    for my $step (@$plan) {
        my ( $ref, $oid, undef, $conflict ) = @$step;
        my $applied = defined $oid
            ? $self->_write_ref_untracked( $ref, $oid )
            : $self->_delete_ref_untracked($ref);
        if ($applied) {
            $self->_advance_mirror_ref( $prefix, FOUNDATION_ROOT, $ref, $oid );
            CORE::push @conflicts, $ref if $conflict;
            next;
        }
        # Same rule as the board's: the mirror stays where it was for this
        # ref, and the pull stops (#154).
        CORE::push @unapplied, $ref;
    }

    $self->_warn_foundation_conflicts( $remote, \@conflicts ) if @conflicts;
    die $self->_unapplied_refs_error( $remote, \@unapplied ) if @unapplied;
    return;
}

# Said, but not parked. The board keeps the losing side under
# refs/karr-conflict/ because a displaced card is something a person reads back
# and re-applies; a displaced chain step is a plan, and the answer to a plan
# that lost a race is another planning round, not an archaeology dig. What is
# worth saying is that it happened at all: two planners writing one chain is
# the condition, and the operator is the only one who can end it.
sub _warn_foundation_conflicts {
    my ( $self, $remote, $refs ) = @_;
    my $names = join ', ', map { substr $_, length FOUNDATION_ROOT } @$refs;
    warn "karr: this clone and the remote '$remote' both changed $names "
       . "under " . FOUNDATION_ROOT . " since the last sync.\n"
       . "The remote version is now in place and the local one is not kept. "
       . "Re-plan rather than re-edit.\n";
    return;
}

# Fallback transport via the system `git` CLI so that ssh-config directives
# libgit2 ignores (ProxyCommand, Host aliases, IdentityFile, insteadOf) are
# honoured. Returns 1 on success, 0 on failure (setting _last_error to the real
# git-CLI stderr). $verb is 'push' or 'fetch'. @$refspecs may be empty
# (fetch => configured refspecs). %opt: prune => bool. Disabled by
# KARR_NO_CLI_FALLBACK=1.
#
# `push` runs with --porcelain so the per-ref outcomes come back parseable.
# The CLI already exits non-zero on a rejection, so the failure was never
# invisible here the way it was natively (#84) -- but the error contract has
# to be the same on both transports, or "which ref did the server refuse, and
# why" would depend on which one happened to run.
sub _cli_transport {
    my ( $self, $verb, $remote, $refspecs, %opt ) = @_;
    return 0 if $ENV{KARR_NO_CLI_FALLBACK};

    my @args = ($verb);
    CORE::push @args, '--porcelain' if $verb eq 'push';
    CORE::push @args, '--prune' if $opt{prune};
    CORE::push @args, $remote, @$refspecs;

    my $native = $self->{_last_error};
    my $run    = $self->_run_git(@args);

    if ( $run->{failure} eq 'start' ) {
        $self->{_last_error} =
            "git CLI fallback unavailable: $run->{err}"
          . ( defined $native ? " (native: $native)" : '' );
        return 0;
    }

    my $detail = $run->{err};
    $detail =~ s/\s+\z//;
    my $suffix = length $detail ? ": $detail" : '';

    my $push = $verb eq 'push';

    if ( $run->{failure} eq 'timeout' ) {
        $self->{_last_error} = "git $verb (CLI fallback) timed out after "
          . "$run->{timeout}s and was killed$suffix";
        $self->_note_push_failure( $remote,
            unreachable => "the push timed out after $run->{timeout}s" ) if $push;
        return 0;
    }

    # `$? >> 8` is 0 both for "exited cleanly" and for "died from a signal",
    # so a git the OOM killer, a Ctrl-C on the process group or a SIGPIPE took
    # down used to be reported as a successful transport -- the task was
    # announced as created and the remote never saw it (#42). The signal bits
    # have to be read first.
    if ( my $sig = $run->{status} & 127 ) {
        $self->{_last_error} =
          "git $verb (CLI fallback) was killed by signal $sig$suffix";
        $self->_note_push_failure( $remote,
            _classify_push_error( $self->{_last_error}, $self->_push_context($remote) ) )
            if $push;
        return 0;
    }
    return 1 unless $run->{status} >> 8;

    $self->{_last_error} = "git $verb (CLI fallback) failed: $detail";
    return 0 unless $push;

    # The CLI's verdict replaces the native attempt's. Denied is decided
    # before the refusals are recorded, with the porcelain in the verdict, for
    # the reasons _push_guarded_cli gives (k333).
    my $rejected = _parse_push_porcelain( $run->{out} );
    my ( $class, $reason ) = _classify_push_error( $detail,
        $self->_push_context( $remote, rejected => $rejected ) );
    if ( $class ne 'denied' ) {
        if (@$rejected) {
            $self->{_push_rejections} = $rejected;
            $self->{_last_error} =
                _push_rejection_error( $remote, $rejected,
                    _count_push_porcelain_accepted( $run->{out} ) );
            ( $class, $reason ) = ( rejected => _first_line( $self->{_last_error} ) );
        }
    }
    $self->_note_push_failure( $remote, $class, $reason );
    return 0;
}

# `git push --porcelain` writes one machine-readable line per ref to stdout:
#
#   <flag>TAB<src>:<dst>TAB<summary>
#
# '!' is the flag for a ref the far side refused, and the summary carries the
# reason in parentheses -- "[remote rejected] (pre-receive hook declined)".
# That is the CLI's equivalent of the push_update_reference status libgit2
# reports, so parsing it is what makes both transports name the same refs with
# the same reasons (#84).
sub _parse_push_porcelain {
    my ($out) = @_;
    my @rejected;
    for my $line ( split /\n/, $out // '' ) {
        next unless $line =~ /\A!\t([^\t]*)\t(.*)\z/;
        my ( $refspec, $summary ) = ( $1, $2 );
        # "<src>:<dst>", and <src> is empty for a delete. The board ref is the
        # destination either way.
        my $ref = $refspec =~ /:([^:]*)\z/ ? $1 : $refspec;
        my $reason = $summary =~ /\(([^)]*)\)\s*\z/ ? $1 : $summary;
        CORE::push @rejected, { ref => $ref, reason => $reason };
    }
    return \@rejected;
}

# Everything that is not a rejection line and not git's own "To <url>" /
# "Done" framing was a ref the server took, which is what turns the message
# into "rejected 2 of 5" instead of a bare list.
sub _count_push_porcelain_accepted {
    my ($out) = @_;
    my $accepted = 0;
    for my $line ( split /\n/, $out // '' ) {
        next unless $line =~ /\A([ +\-*=!])\t[^\t]*\t/;
        $accepted++ unless $1 eq '!';
    }
    return $accepted;
}

# The refs the server took, by their destination names: the lines of
# _count_push_porcelain_accepted -- ' ' fast-forward, '+' forced, '-' deleted,
# '*' new, '=' already up to date -- sorted and unique.
sub _push_porcelain_accepted {
    my ( $out, $changed_only ) = @_;
    my %accepted;
    for my $line ( split /\n/, $out // '' ) {
        next if $changed_only && $line =~ /\A=/;
        next unless $line =~ /\A[ +\-*=]\t([^\t]*)\t/;
        my $refspec = $1;
        $accepted{ $refspec =~ /:([^:]*)\z/ ? $1 : $refspec } = 1;
    }
    return [ sort keys %accepted ];
}

# Wall-clock budget for one `git` CLI run, in seconds. 0 (or a non-numeric
# value) disables it. karr is driven by unattended agents, so the default is a
# ceiling rather than a guess at how slow a legitimate transfer may be.
use constant DEFAULT_TRANSPORT_TIMEOUT => 120;

# Cap on how much of each stream is read back from the file git wrote it to --
# the point is only to stop a runaway git from being held in memory whole.
# Twice the pipe-buffer size the select loop used to stop at, because that
# loop kept the chunk that crossed its limit and so held up to this much.
use constant CLI_OUTPUT_LIMIT => 131_072;

sub _transport_timeout {
    my $raw = $ENV{KARR_TRANSPORT_TIMEOUT};
    return DEFAULT_TRANSPORT_TIMEOUT
        unless defined $raw && $raw =~ /\A\d+(?:\.\d+)?\z/;
    return $raw + 0;
}

# The budget for remote_has_board, which is not the transport budget: that one
# is a ceiling for a transfer somebody asked for, this one bounds a round trip
# nobody asked for, taken in front of a read command. A ref advertisement from
# a reachable remote arrives in milliseconds over either transport, so ten
# seconds is already an unreasonable remote rather than a slow one -- and it is
# the budget for the whole probe, both of its attempts together.
use constant BOARD_PROBE_TIMEOUT => 10;

# KARR_TRANSPORT_TIMEOUT lowers it and never raises it, 0 ("no limit")
# included: an unasked probe that can hang forever is the thing #173's guard
# clause exists to avoid, and the answer it produces is only ever the
# difference between fetching now and printing "run karr sync".
sub _probe_timeout {
    my $configured = _transport_timeout();
    return BOARD_PROBE_TIMEOUT
        if !$configured || $configured > BOARD_PROBE_TIMEOUT;
    return $configured;
}

# Run `git -C <work tree root> @args` and return
#   { ok => 0|1, failure => ''|'start'|'timeout', status => $?, out, err,
#     timeout => $seconds }
#
# The root, not ->dir. Everything this class hands git as a path comes out of
# _relative_to_root and is therefore measured from the work tree root, while a
# git pathspec is resolved against the process cwd -- so running from ->dir
# asked about `subdir/tasks` whenever ->dir was not the root, and `git ls-files`
# answers that with exit 0 and no output, i.e. "not tracked" (#113). Pinning
# the cwd here puts both routes on one origin instead of correcting the
# pathspec at each call site. It costs the transport verbs nothing: git
# discovers the same repository from either directory. Only a repository
# libgit2 cannot open has no root to run from, and there ->dir is all that is
# left -- the same degradation every other native operation makes.
#
# The child writes stdout and stderr into two temporary files and is waited
# for; nothing is read while it runs. That is what this needs from a platform:
# spawning with redirected handles and a non-blocking waitpid. The two earlier
# shapes each needed more. Reading stdout to EOF first deadlocks the moment the
# child fills the 64 KiB stderr pipe buffer -- the child blocks on write and so
# never exits or closes stdout, while the parent is still blocked reading it;
# a diverged board reaches that at roughly 700 rejected refs, and it could
# strike inside bin/karr's END flush, after the command had already printed its
# result (#43). Draining both pipes through one select loop fixed that and
# broke Windows, where select is only implemented for sockets: it returns at
# once for a pipe, so the loop never read a byte, span until the deadline and
# reported a timeout for a git that had long finished -- or, with no deadline,
# never returned (k325). A file cannot fill up and block the child, and needs
# no readiness call at all.
#
# The wait is bounded by a deadline, so a transport that stalls (an ssh
# ProxyCommand hanging on a jump host) fails instead of hanging an unattended
# agent. It ends when git itself exits: a grandchild that outlives it and still
# holds the files open keeps nobody waiting.
#
# `status` is the raw waitpid status, not `$? >> 8`, so callers can tell a
# clean exit from a death by signal (#42).
sub _run_git {
    my ( $self, @args ) = @_;
    # An optional leading hashref carries per-call options -- currently only
    # `timeout`, for the one caller whose budget is not the transport's
    # (remote_has_board, which runs unasked in front of a read command).
    # Every other caller passes git's argv and nothing else.
    my $opt = ref $args[0] eq 'HASH' ? shift @args : {};

    my $cwd     = $self->repo_root // $self->dir;
    my @cmd     = ( 'git', '-C', $cwd->stringify, @args );
    my $timeout = defined $opt->{timeout} ? $opt->{timeout} : _transport_timeout();
    my %result  = (
        ok => 0, failure => 'start', status => 0,
        out => '', err => '', timeout => $timeout,
    );

    my ( $pid, $timed_out, $status, %capture );
    my $started = try {
        local $ENV{GIT_TERMINAL_PROMPT} = 0;   # never hang on an interactive prompt
        for my $stream (qw( out err )) {
            my $file = Path::Tiny->tempfile('karr-git-XXXXXXXX');
            $capture{$stream} = { file => $file, fh => $file->openw_raw };
        }
        # ">&N" hands the child descriptor N itself rather than a pipe to it.
        my $in;
        $pid = $self->_spawn_hidden( sub {
            open3( $in,
                '>&' . fileno( $capture{out}{fh} ),
                '>&' . fileno( $capture{err}{fh} ), @cmd );
        } );
        close $in;

        my $deadline = $timeout ? Time::HiRes::time() + $timeout : undef;
        # Short naps first, so a git that answers in milliseconds -- ls-files,
        # a local fetch -- is not made to wait for a poll interval.
        my $nap = 0.002;
        while ( waitpid( $pid, WNOHANG ) == 0 ) {
            if ( defined $deadline && Time::HiRes::time() >= $deadline ) {
                $timed_out = 1;
                last;
            }
            Time::HiRes::sleep($nap);
            $nap = $nap * 2 if $nap < 0.05;
        }
        $status = $?;
        1;
    } catch {
        $result{err} = "$_";
        0;
    };
    return \%result unless $started;

    $self->_reap_killed($pid) if $timed_out;

    # What the child wrote, up to the limit -- on a timeout too, where the
    # last thing git said is usually the reason it stalled.
    for my $stream (qw( out err )) {
        close $capture{$stream}{fh};
        my $read = try {
            my $fh = $capture{$stream}{file}->openr_raw;
            read $fh, my $buffer, CLI_OUTPUT_LIMIT;
            $buffer;
        };
        $result{$stream} = $read if defined $read;
    }

    if ($timed_out) {
        $result{failure} = 'timeout';
        return \%result;
    }

    @result{qw( ok failure status )} = ( 1, '', $status );
    # The buffers hold raw bytes from the child git process, exactly like the
    # bytes config_string hands back: the :encoding(UTF-8) layer on the
    # binmode'd handle that reads them would encode them a second time on
    # their way out as a karr error message (#157). Decode here so callers
    # below this line see character strings, the same as the rest of the
    # class.
    $result{out} = from_octets( $result{out} );
    $result{err} = from_octets( $result{err} );
    return \%result;
}

# Run $spawn, which starts a child, without a console window for it. On Windows
# a console program started by a process that has no console (karrw.exe, which
# a hook starts) gets a new console window; SetChildShowWindow(0) creates it
# hidden, and what that child starts (ssh) inherits it. With a console the
# child shares it, so nothing is changed. GetConsoleCP is 0 without one.
sub _spawn_hidden {
    my ( $self, $spawn ) = @_;
    return $spawn->() unless $^O eq 'MSWin32';
    require Win32;
    return $spawn->() if Win32::GetConsoleCP();

    Win32::SetChildShowWindow(0);
    my $pid;
    my $ok    = eval { $pid = $spawn->(); 1 };
    my $error = $@;
    Win32::SetChildShowWindow();    # back to the default
    die $error unless $ok;
    return $pid;
}

# Take down a child that blew the transport timeout: TERM first, KILL if it is
# still around, and reap it either way so it cannot linger as a zombie in a
# long-running embedder.
sub _reap_killed {
    my ( $self, $pid ) = @_;
    return unless $pid;
    kill 'TERM', $pid;
    for ( 1 .. 20 ) {                       # up to ~2s for a clean exit
        return if waitpid( $pid, WNOHANG ) > 0;
        Time::HiRes::sleep(0.1);
    }
    kill 'KILL', $pid;
    waitpid $pid, 0;
    return;
}

# ----- Board encoding contract (ticket #53) -----

# karr up to 0.402 handed YAML::XS::Dump output (octets) around as if it were
# characters, so every board written before this ref existed carries UTF-8
# encoded twice in its task frontmatter, its config, and its activity log. The
# ref is the discriminator: absent means "legacy, repair on read", 2 means
# "written under the current contract, hands off". Boards are stamped by
# `karr repair --yes`, and by `karr init` / `karr import DIR --yes` when they
# create the board rather than write into one that was already there -- see
# App::karr::BoardStore/stamp_encoding_version for why that distinction is the
# whole point (#132).
#
# Cached per object: it is consulted once per task load, and a board does not
# change contract version mid-command.
sub board_encoding_version {
    my ($self) = @_;
    return $self->{_encoding_version} //= do {
        my $raw = $self->read_ref('refs/karr/meta/encoding') // '';
        $raw =~ s/\s+//g;
        $raw =~ /\A(\d+)\z/ ? int($1) : 1;
    };
}


sub write_encoding_version {
    my ( $self, $version ) = @_;
    $version //= BOARD_ENCODING_VERSION;
    delete $self->{_encoding_version};
    return $self->write_ref( 'refs/karr/meta/encoding', "$version\n" );
}


sub board_is_legacy_encoded {
    my ($self) = @_;
    return $self->board_encoding_version < BOARD_ENCODING_VERSION ? 1 : 0;
}


# Repair board payloads read off a pre-contract board, and only those.
sub maybe_repair_legacy {
    my ( $self, $data ) = @_;
    return $data unless $self->board_is_legacy_encoded;
    return repair_mojibake($data);
}


# ----- Board identity (ticket #95) -----

# The wipe guard can only see ref counts, so a remote swapped for a different
# non-empty board sailed straight through it. The board-id ref is the
# discriminator the refs otherwise lacked: stamped once at board birth,
# compared on every pull (see _check_board_identity).

# Meta refs are plain text with a trailing newline; both sides of the
# comparison go through this one normalization, or a formatting difference
# would read as a foreign board.
sub _read_id_ref {
    my ( $self, $ref ) = @_;
    my $raw = $self->read_ref($ref) // '';
    $raw =~ s/\s+//g;
    return length $raw ? $raw : undef;
}

sub read_board_id_ref {
    my ($self) = @_;
    return $self->_read_id_ref(BOARD_ID_REF);
}


sub write_board_id_ref {
    my ( $self, $id ) = @_;
    return $self->write_ref( BOARD_ID_REF, "$id\n" );
}


# 128 bits of hex. This is an accident guard, not a secret, and rand is the
# same source App::karr::Cmd::AgentName uses; modern perls seed it from OS
# entropy.
sub new_board_id {
    my ($self) = @_;
    return join '', map { sprintf '%02x', int rand 256 } 1 .. 16;
}


# Read-before-write on purpose: an existing id is never re-keyed. That is
# what makes re-init of a half-board safe -- re-keying would make every other
# clone read this board as a foreign one.
sub ensure_board_id_ref {
    my ($self) = @_;
    my $id = $self->read_board_id_ref;
    return $id if defined $id;
    $id = $self->new_board_id;
    $self->write_board_id_ref($id);
    return $id;
}


# ----- Task / config refs (sit on top of write_ref/read_ref) -----

sub save_task_ref {
  my ($self, $task) = @_;
  my $ref = "refs/karr/tasks/" . $task->id . "/data";
  $self->write_ref($ref, $task->to_markdown);
}


sub load_task_ref {
  my ($self, $id) = @_;
  return ( $self->load_task_ref_with_oid($id) )[1];
}


# The task plus the OID of the commit it was read from, for callers that then
# write it back under compare-and-swap (App::karr::Cmd::Pick). Same pairing
# rule as read_ref_with_oid: guarding a write against an OID fetched
# independently of the content would guard the wrong revision.
sub load_task_ref_with_oid {
  my ($self, $id) = @_;
  my ($oid, $content) = $self->read_ref_with_oid("refs/karr/tasks/$id/data");
  return (undef, undef) unless defined $oid && length $content;
  return ($oid, App::karr::Task->from_string(
    $content,
    repair_frontmatter => $self->board_is_legacy_encoded,
  ));
}


sub save_task_ref_cas {
  my ($self, $task, $expected_old) = @_;
  my $ref = "refs/karr/tasks/" . $task->id . "/data";
  return $self->write_ref_cas($ref, $task->to_markdown, $expected_old);
}


# Only the data ref makes a task exist. The pattern used to be
# m{refs/karr/tasks/(\d+)/}, which also matched .../N/lock -- so a lock left
# behind by an agent that died mid-pick put its task id into this list even
# after the card itself was deleted, load_tasks mapped that id to undef, and
# every command that walks the board died on the undef. One orphaned lock ref
# bricked the whole board with no way out from inside karr (#45).
sub list_task_refs {
  my ($self) = @_;
  my %ids;
  for my $ref ( $self->list_refs('refs/karr/tasks/') ) {
    $ids{$1} = 1 if $ref =~ m{\Arefs/karr/tasks/(\d+)/data\z};
  }
  return sort { $a <=> $b } keys %ids;
}


sub list_refs {
    my ( $self, $prefix ) = @_;
    $prefix //= 'refs/karr/';
    my $repo = $self->_repo or return ();
    # Glob to scope the iterator server-side.
    my $names = $repo->reference_names( glob => "$prefix*" );
    return @$names;
}


sub ref_oids {
    my ( $self, $prefix ) = @_;
    $prefix //= 'refs/karr/';
    my $repo = $self->_repo or return undef;
    my %oids;
    for my $ref ( $self->list_refs($prefix) ) {
        my $oid = try {
            my $t = $repo->reference($ref)->target;
            $t ? $t->hex : undef;
        } catch { undef };
        $oids{$ref} = $oid if defined $oid;
    }
    return \%oids;
}


sub read_config_ref {
    my ($self) = @_;
    my $content = $self->read_ref('refs/karr/config');
    return {} unless $content;
    return $self->maybe_repair_legacy( yaml_load($content) );
}


sub write_config_ref {
    my ( $self, $data ) = @_;
    return $self->write_ref( 'refs/karr/config', yaml_dump($data) );
}


sub _parse_next_id {
    my ($raw) = @_;
    $raw = '' unless defined $raw;
    $raw =~ s/\s+\z//;
    return $raw =~ /^\d+$/ ? int($raw) : 1;
}

sub read_next_id_ref {
    my ($self) = @_;
    return _parse_next_id( $self->read_ref(NEXT_ID_REF) );
}


sub write_next_id_ref {
    my ( $self, $next_id ) = @_;
    return $self->write_ref( NEXT_ID_REF, "$next_id\n" );
}


# Hand out one id and move the counter past it in a single guarded step.
#
# The old read-then-write lost tasks outright: two agents that read the same
# counter both got that id, wrote the same refs/karr/tasks/N/data, and the
# loser's task was destroyed with both processes reporting success -- 40
# parallel creates produced 32 tasks (#44). The counter has to be re-read
# inside the loop, not once outside it: retrying with the value that already
# lost would just lose again.
#
# The counter alone is not believed either. It can sit at or below a card that
# exists -- a remote whose counter an older push wrote back while a newer card
# stayed, a ref repaired by hand -- and handing that id out again wrote the new
# card over the old one, at exit 0 (k321). So the id is the counter or the
# first id past the highest task ref, whichever is further.
sub allocate_next_id_ref {
    my ($self) = @_;
    return $self->retry_contended( 'the next-id counter', sub {
        my ( $oid, $raw ) = $self->read_ref_with_oid(NEXT_ID_REF);
        my $id    = _parse_next_id($raw);
        my $floor = $self->_next_id_floor;
        $id = $floor if $floor > $id;
        return () unless $self->write_ref_cas( NEXT_ID_REF, ($id + 1) . "\n", $oid );
        return $id;
    } );
}

# The first id no task ref holds from here up: one past the highest, 1 on a
# board without cards. The rule App::karr::BoardStore/ensure_next_id seeds the
# counter with.
sub _next_id_floor {
    my ($self) = @_;
    my ($max) = reverse $self->list_task_refs;
    return defined $max ? $max + 1 : 1;
}

# The pull half of the same rule: a reconciliation that leaves the counter at
# or below the highest task id moves it past it. _adopt_next_id_ref only ever
# compares counter against counter, so a remote that publishes such a pair
# hands it to every clone that pulls. An ordinary tracked write: the repaired
# counter is unpushed local work, and the next push publishes it.
#
# Only a counter that exists is repaired. A board without one is not made to
# carry one by a pull -- a pull that meets nothing to reconcile leaves the
# namespace exactly as it found it -- and needs none to be safe: the allocator
# applies the same floor when it is asked.
sub _raise_next_id_to_floor {
    my ($self) = @_;
    my $floor = $self->_next_id_floor;
    return 1 if $floor <= 1;
    return $self->retry_contended( 'the next-id counter', sub {
        my ( $oid, $raw ) = $self->read_ref_with_oid(NEXT_ID_REF);
        return 1 unless defined $oid;
        return 1 if _parse_next_id($raw) >= $floor;
        return () unless $self->write_ref_cas( NEXT_ID_REF, "$floor\n", $oid );
        return 1;
    } );
}


# ----- Whole-board replacement (restore) -----

# The mirror image of validate_helper_ref, which keeps helper refs out of the
# board namespace: a snapshot may only address refs inside it. Without this a
# hand-edited backup could point refs/heads/main at a parentless karr commit,
# because restore fed whatever keys the YAML carried straight to
# reference_create.
sub validate_board_ref {
    my ( $self, $ref ) = @_;
    defined $ref && length $ref
        or die "karr: snapshot contains a ref with no name\n";
    die "karr: '$ref' is outside the board namespace " . BOARD_ROOT . "\n"
        unless index( $ref, BOARD_ROOT ) == 0;
    die "karr: '$ref' is not a valid git ref name\n"
        unless Git::Native->reference_name_is_valid($ref);
    return $ref;
}


# Make the board consist of exactly the refs in %$refs (name => content).
#
# `karr restore` used to delete refs/karr/* first and write the snapshot back
# one ref at a time, so anything that failed on the way took the board with it.
# A single unusable ref name in the snapshot -- one that sorts before
# refs/karr/config is enough -- left the board empty locally and on the remote,
# because the END-block push insurance faithfully mirrored the half-executed
# destruction, prune and all (#47). The tool people reach for when they are
# already in trouble is the one that must not be able to make it worse.
#
# Nothing destructive happens here until the whole restore is known to be
# writable. Phase one validates every name and builds every commit object;
# neither touches a ref, so a failure leaves the board exactly as it was.
# Phase two then overwrites in place instead of starting from an empty
# namespace, so the board is never empty in between.
#
# Phase two is also atomic across its own writes: every ref's pre-restore
# content is snapshotted before the first write, and any die out of
# _write_ref_oid unwinds the writes that already landed before raising --
# otherwise a write failure on the second of eight refs would leave a
# board with the snapshot's config and the live board's tasks, which is
# the half-apply disaster recovery is supposed to prevent (#155).
sub replace_board_refs {
    my ( $self, $refs ) = @_;
    my $repo = $self->_repo
        or die "karr: no usable git repository: "
             . ( $self->last_error // 'unknown error' ) . "\n";

    my @wanted = sort keys %$refs;
    for my $ref (@wanted) {
        $self->validate_board_ref($ref);
        die "karr: snapshot value for '$ref' is not text\n" if ref $refs->{$ref};
    }

    my %commit;
    for my $ref (@wanted) {
        $commit{$ref} =
            $self->_commit_for_content( $repo, $refs->{$ref} // '' );
    }

    # Snapshot the current OID+content of every ref the restore is about to
    # touch, so a phase-two failure can put each one back where it was.
    # Anything that existed before the restore but is not in @wanted is also
    # captured, because the cleanup loop below would have deleted it on
    # success and the unwind has to undo that too.
    my %pre_exist = map { $_ => 1 } $self->list_refs(BOARD_ROOT);
    my %pre_oid;
    for my $ref ( sort keys %pre_exist, @wanted ) {
        my ($oid) = $self->read_ref_with_oid($ref);
        $pre_oid{$ref} = $oid;
    }

    my $undo = sub {
        # Restore every ref that was here before the restore, including the
        # ones the cleanup loop would have removed, and delete anything the
        # snapshot managed to land before the failure. The goal is "the board
        # reads back exactly as it did before this call entered", not a
        # best-effort cleanup, so the failures themselves are warned but not
        # raised -- the original exception is the one the caller wants to see.
        for my $ref ( sort keys %pre_oid ) {
            my $pre_oid = $pre_oid{$ref};
            my $now_oid = ( $self->read_ref_with_oid($ref) )[0];
            next if defined $pre_oid && defined $now_oid && $pre_oid eq $now_oid;
            try {
                if ( defined $pre_oid ) {
                    $repo->reference_create( $ref, $pre_oid, force => 1 );
                } else {
                    $repo->reference_delete($ref);
                }
            } catch {
                warn "karr: failed to roll $ref back after restore error: $_\n";
            };
        }
    };

    try {
        $self->_write_ref_oid( $_, $commit{$_} ) for @wanted;
    } catch {
        $undo->();
        die $_;
    };

    # Only now the refs the snapshot does not carry. One left behind means the
    # board holds more than the snapshot did -- worth saying out loud, but not
    # worth failing a restore whose data is already in place.
    #
    # This is the one caller that wants a refused delete to be survivable, so
    # it is the one that catches it (#119). A 0 is not a refusal and not stuck:
    # it means the ref went between the listing and the delete.
    my @stuck;
    for my $ref ( $self->list_refs(BOARD_ROOT) ) {
        next if exists $commit{$ref};
        my $gone = try { $self->delete_ref($ref); 1 } catch { 0 };
        CORE::push @stuck, $ref unless $gone;
    }
    warn "karr: restored the snapshot, but could not remove "
       . join( ', ', @stuck ) . "\n" if @stuck;

    # The snapshot may carry a different meta/encoding than the board had.
    delete $self->{_encoding_version};
    return 1;
}


sub delete_refs {
    my ( $self, $prefix ) = @_;

    # One ref refusing to go must not stop the others, or the report below
    # would name whichever failed first instead of everything still standing.
    # delete_ref dies on a refusal now (#119), and that exception is the only
    # thing that says *why* a `karr destroy` is stuck -- so it is kept, not
    # swallowed, and raised after every ref has had its turn.
    my @why;
    for my $ref ( $self->list_refs($prefix) ) {
        try { $self->delete_ref($ref) } catch { CORE::push @why, $_ };
    }

    # Re-read rather than trust the loop. Now that delete_ref can say no
    # (#51), swallowing that here would just move the old lie one level up and
    # let `karr destroy` report success over refs that are still on disk. It is
    # also the only answer that stays right when a ref vanished underneath us:
    # gone is gone, whoever removed it.
    my @left = $self->list_refs($prefix);
    return 1 unless @left;
    die join( '', @why ) if @why;
    die "karr: could not delete " . join( ', ', @left ) . "\n";
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::karr::Git - Git operations for karr sync (native via Git::Native + libgit2, with a git-CLI transport fallback)

=head1 VERSION

version 0.700

=head1 SYNOPSIS

    my $git = App::karr::Git->new(dir => '.');

    $git->pull;
    my @ids = $git->list_task_refs;
    my $task = $git->load_task_ref($ids[0]);

=head1 DESCRIPTION

L<App::karr::Git> provides the low-level Git interface used by C<karr> for
syncing board state through C<refs/karr/*>. Local object/ref ops (read/write/
delete of refs, blobs, trees, commits) run natively via L<Git::Native> (FFI
to libgit2) with no fork/exec. SSH-agent and HTTPS-token credentials are
supplied through the libgit2 credential-acquire callback.

Network fetches and unguarded refspec pushes normally try native libgit2
first and fall back to the system C<git> CLI (via L<IPC::Open3>). Guarded
board and fleet pushes use the CLI first, with native transport as fallback
(L</push>). What the CLI route is
there for is C<~/.ssh/config>, which libgit2 does not read: a C<Host> alias,
the C<IdentityFile>, C<User> or C<Port> written under it, and a
C<ProxyCommand> all take effect through the CLI and nowhere else. libssh2
reads a remote spelled C<board:karr.git> as the literal host C<board> and
stops at the name lookup, so for a board reached through an alias the CLI is
not a second opinion but the only route. Set C<KARR_NO_CLI_FALLBACK=1> to
disable the fallback and surface native transport failures directly.

Git's own URL rewriting is not part of that list, though this paragraph
listed it for a long time. libgit2 applies C<< url.<base>.insteadOf >>
itself, and C<pushInsteadOf> alongside it -- on the 1.9.3 that
L<Alien::Libgit2> carries, a fetch goes where the first rule points and a
push where the second does. That was settled by aiming the two rules at two
different repositories and reading back which one each end had reached,
because a rewrite is easy to measure wrongly: a rule pointing at a path that
does not exist fails as C<unsupported URL protocol>, which looks exactly like
no rewrite having happened at all. The substitution is textual and runs
before anything inspects the protocol, so it is not confined to the local
paths it was first tried on -- C<ssh://> and C<https://> serve on either side
of a rule, as the URL being rewritten or as what it is rewritten to.

One corner does not hold, and it is the second thing the fallback is there
for. Where a remote's push URL resolves to a local path other than its fetch
URL -- from C<pushInsteadOf>, or from an explicit C<< remote.<name>.pushurl >>
-- libgit2's local transport connects to the push URL and then writes the
objects and refs to the fetch URL regardless, reporting success. Nothing fails,
so nothing used to fall back, and the board was published to the wrong
repository in silence. Such a push is therefore taken off the native transport
before it runs and sent through the CLI, which lands at the push URL in every
one of these cases; with C<KARR_NO_CLI_FALLBACK> there is no route left and it
fails naming both URLs instead (#208). A push URL that is absent, that names
the fetch URL, or that is a real transport is untouched by this -- libgit2 is
correct there, which is where ssh and https boards are.

Every CLI transport run is bounded by a wall-clock timeout, 120 seconds by
default; C<KARR_TRANSPORT_TIMEOUT> overrides it (in seconds, C<0> disables
it). A run that blows the timeout is killed and reported as a failure. The
same setting bounds the native transport, as libgit2's per-read/write network
timeout -- one knob for both routes. It reaches every transport libgit2
speaks, C<ssh://> included: those reads go through libssh2, which used to
retry past the socket timeout, and the C<Alien::Libgit2> this distribution
requires carries the libgit2 1.9.3 that stopped it (#174). The two bounds are
not the same shape, though -- the CLI's is the whole run's wall clock,
libgit2's is one read or write -- so nothing that finishes under the CLI rule
can fail under the native one. L</remote_has_board> narrows both: it runs
unasked in front of a read command (#173), so its budget is capped at 10
seconds and split between its two attempts.

C<push> sends the board refs this clone changed since it last saw the remote,
plus one delete for every board ref it deleted and has not published yet --
each one guarded by what the remote held when this clone last synced, so a
ref another clone published in between is never overwritten: the push comes
back stale (L</push_stale>) and the caller pulls first. It
deliberately does not prune: a prune makes the pusher's local refs the whole
truth of the namespace, which is wrong the moment another clone holds a card
this one has never seen -- that push took the card off the remote, and the
mirror update behind it made the next pull delete it locally as well (#178).
C<pull> is its inverse, but it never fetches straight into the board: the
remote state lands under C<refs/karr-local/fetched/>, and the local board is
then reconciled against it, with the per-remote tracking mirror under
C<refs/karr-remote/> -- the remote state this board was last brought in line
with -- as the third point. That mirror is what tells a ref the remote
I<deleted> apart from one that only exists locally because it has not been
pushed yet -- the first is deleted here as well, the second is kept. It moves
one ref at a time after the corresponding reconciliation, so an interrupted
pull can decide the remaining refs again. Where both sides changed the same
ref, the remote version normally takes the slot, the local one is parked under
C<refs/karr-conflict/>, and a warning names both. Neither extra namespace is
ever pushed.

Two board ref types have special reconciliation. The id counter
C<refs/karr/meta/next-id> only moves forward. Activity log segments join
proven complete-record appends from both sides of the mirror: the remote
content comes first, followed by the local suffix, with repeated entries kept.
The mirror records the remote version, leaving the joined local suffix to be
pushed. A rewrite, missing common base, invalid record or equal first lines
after the base cannot be safely joined; the ordinary park-and-warn conflict
path applies instead.

A reconciliation that would delete I<every> remaining board ref is refused
with an exception instead of being applied, and the mirror stays as it was:
that outcome is what a C<karr destroy> on another clone looks like, and
equally what a re-created origin or a mis-edited remote URL looks like.
C<< pull( $remote, accept_wipe => 1 ) >> -- reached from C<karr sync --prune>
-- is the only way through.

The ref count alone cannot tell a swapped remote from the right one, though:
a re-initialised origin or a mis-edited remote URL can present a whole
I<different>, non-empty board, which reconciliation would happily converge
onto (#95). Boards therefore carry an identity in C<refs/karr/meta/board-id>,
stamped at init and compared on every pull before any reconciliation. A
mismatch is refused the same way as a wholesale wipe, and C<< pull( $remote, accept_foreign => 1 ) >> -- C<karr sync
--accept-foreign-board> -- is the deliberate way through.

C<push> fails when the far side rejects refs, even though libgit2 returns
success in that case: the per-ref outcome only exists in the
L<Git::Native::Remote::Result> it hands back, and L</push_rejections> carries
it on to the caller. The CLI fallback pushes with C<--porcelain> and parses
the same outcomes, so both transports fail with the same per-ref reasons.
Not every rejection is a refusal, though: two pushes racing for the same ref
are refused by the receiving side and go through on the very next attempt, so
L</push_contention> tells that case apart from a hook or a protected ref.

Every failed push is classified, on whichever transport it ended on:
L</push_failure> says whether this clone was denied write access, could not
reach the remote, had refs rejected, went stale, or failed some other way. A
denial is as final as a rejection -- no credentials, no accepted key, no write
permission do not change between two attempts a second apart -- and an
unreachable remote is the one failure a retry is for.

C<refs/karr-foundation/*> -- karr-foundation's shared chain, run logs and
question mailbox (L<App::karr::Foundation::ChainStore>) -- syncs the same way
through L</pull_foundation> and L</push_foundation>: its own mirror, the same
four cases, the same tombstoned deletions, and no prune. It is coordination
state rather than board state, so it drops the board's wholesale-wipe refusal,
its board-identity check and its conflict parking, and each omission is argued
where the namespace constants are declared. C<karr sync> is the one command
that carries it; the implicit per-command sync
(L<App::karr::Role::SyncLifecycle>) stays board-only.

=head1 SEE ALSO

L<karr>, L<App::karr>, L<App::karr::BoardStore>, L<App::karr::Task>,
L<App::karr::Config>, L<Git::Native>

=head2 new

    my $git = App::karr::Git->new( dir => $path );

Constructs a new instance. C<dir> defaults to C<'.'> and is stored as given --
nothing here touches the filesystem or checks that C<dir> is inside a Git
repository. That only happens lazily, the first time a method needs the
repository handle (see L</is_repo>).

=head2 dir

    my $path = $git->dir;   # Path::Tiny

Returns the directory C<new> was constructed with, as a L<Path::Tiny>. This is
not necessarily the repository root: libgit2 discovers a repository by
walking up from here to the nearest C<.git>, so C<< App::karr::Git->new(dir
=> 'some/subdir') >> is legal, and C<dir> keeps returning C<some/subdir> even
though every ref and path operation resolves against the discovered root
instead (L</repo_root>) -- see ticket #113. Prefer L</repo_root> whenever the
actual repository root is what's needed.

=head2 last_error

    my $why = $git->last_error;

Returns text describing the most recent failure, or C<undef> if none has
happened yet. Meaningful only right after a call that itself reported
failure -- a later successful call never clears it, so reading this on its
own cannot answer "did anything just fail?".

Two unrelated kinds of text can end up here. Historically, the real C<git>
CLI stderr from the transport fallback, when a network operation
(C<fetch>/C<push>/C<pull>) drops to the system C<git> binary. Since ticket
#107, also the reason a native libgit2 read declined to answer:
L</is_tracked_under> sets this when the index cannot be read natively, before
it falls back to C<git ls-files> through the CLI. Both are free-form prose
meant for a log line or an error message, not a code a caller branches on.

The text comes without the userinfo of any URL in it
(L<App::karr::Error/strip_userinfo>), whichever operation failed -- a pull, a
fetch, a push, the probe of L</remote_has_board> -- and whichever transport
wrote it: a token or password in the remote URL is a secret, and every caller
prints or stores what it gets here.

L<App::karr::Cmd::Sync>, L<App::karr::SyncGuard> and
L<App::karr::Role::SyncLifecycle> all read this after a failed C<pull> or
C<push> to build the line of diagnostic text shown to the user or written to
the sync log. What kind of failure a push met is not read from here but from
L</push_failure>.

=head2 pending_writes

    my $n = $git->pending_writes;

Returns the number of ref writes and deletes that have actually landed in
this process so far -- across every L<App::karr::Git> instance, since this is
process-global state rather than per-object (see the comment above C<$WRITES>
for why: reading it off an object during global destruction is unreliable).
L<App::karr::SyncGuard> reads this on the die path to tell "the command died
before writing anything" from "local refs changed and were never pushed".

=head2 signature_identity

    my %id = $git->signature_identity;   # ( name => ..., email => ... )

The identity karr's own commits are written under: the configured
C<user.name> and C<user.email>, each replaced on its own by C<karr> and
C<karr@localhost> when unset.

=head2 commit_time

    my $epoch = $git->commit_time($oid);

Returns the committer time of the commit at C<$oid> (a hex object id, as
returned by L</read_ref_with_oid> and similar) as a Unix epoch integer, or
C<undef> when C<$oid> is missing or empty, the repository can't be opened, or
the object can't be read. Takes an OID rather than a ref name deliberately:
pass the OID a compare-and-swap is already guarding, not a fresh read of the
ref -- the ref may move between the two reads, and a timestamp read that way
would not belong to the revision being judged. L<App::karr::Lock> uses this to
decide whether a lock is stale.

=head2 is_repo

    if ( $git->is_repo ) { ... }

Returns true when L</dir> is inside a Git repository libgit2 can open --
walking up to find C<.git>, the same discovery L</repo_root> relies on --
false otherwise. Always false during Perl's global destruction phase,
regardless of the repository's actual state, so that teardown code never
re-enters libgit2 (a real crash risk otherwise -- see the comment above
C<_repo> below for the story). Sets L</last_error> to the exception text on
failure.

=head2 repo_root

    my $root = $git->repo_root;   # Path::Tiny, or undef

Returns the repository's work tree root as libgit2 discovered it by walking up
from L</dir> -- not L</dir> itself, unless they happen to coincide. Falls back
to the bare-repo gitdir when there is no work tree. Returns C<undef> when the
repository can't be opened (see L</is_repo>). Every path-taking operation in
this class -- C<is_tracked>, C<is_tracked_under>, the git-CLI fallback --
resolves paths from here rather than from L</dir>, so code that builds a path
relative to L</dir> instead silently asks the wrong question the moment C<dir>
is a subdirectory of the root (#113).

=head2 is_tracked

Returns true when the given working-tree path is under version control -- known
to the index or to C<HEAD>. Untracked and ignored paths, paths outside the work
tree, and anything in a repository that cannot be opened all return false.

    if ( $git->is_tracked($file) ) {
        # deleting or overwriting it would be data loss
    }

=head2 is_tracked_under

Returns true when the index has an entry at C<$path>, or -- when C<$path> is a
directory -- anywhere under it. Unlike L</is_tracked>, this asks the index
rather than the working tree, so it also answers true for a path git tracks
but that is currently missing from disk. Paths outside the work tree, and
anything in a repository that cannot be opened, return false.

    if ( $git->is_tracked_under($dir) ) {
        # the project already owns content under $dir
    }

The index is read natively, through L<Git::Native::Index/is_tracked_under>.
Only when libgit2 declines to answer -- an index it cannot read, or a
L<Git::Native> too old to expose one -- does this fall back to C<git ls-files>
through the CLI, with L</last_error> carrying why. With no C<git> on C<PATH>
that fallback has nothing to run, so a failed native read answers false; the
native path itself needs no C<git> binary.

=head2 git_user_email

    my $email = $git->git_user_email;

Returns the repository's configured C<user.email> (read via native git
config, not the CLI), or the empty string when unset or the repository can't
be opened. Never C<undef>.

=head2 git_user_name

Same contract as L</git_user_email>, for C<user.name>.

=head2 git_user_identity

    my $id = $git->git_user_identity;   # "Name <email>", or whichever half is set

Returns C<"$name E<lt>emailE<gt>"> when both L</git_user_name> and
L</git_user_email> are set, otherwise whichever one is non-empty, or the
empty string when neither is. Never C<undef>.

=head2 git_config_get

    my $value = $git->git_config_get('karr.readonly');

The value of C<$key> in this repository's git config (every level, the way
C<git config> reads it), as a character string; C<undef> when it is unset or
the repository cannot be opened.

=head2 git_config_set

    $git->git_config_set( 'karr.readonly', 'on' ) or die $git->last_error;

Writes C<$key> into the repository's own git config (F<.git/config>, the
highest level libgit2 writes to). Returns C<1> on success and C<0> otherwise,
with L</last_error> saying why.

=head2 git_config_unset

    $git->git_config_unset('karr.readonly');

Removes C<$key> from the repository's own git config. Returns C<1> when the
key is gone afterwards -- including when it was never set -- and C<0>
otherwise, with L</last_error> saying why. It goes through
L<Git::Native::Config>'s C<delete>, and to C<git config --unset-all> where that
throws (a key with several values).

=head2 normalize_ref_name

    my $full = $git->normalize_ref_name('karr/foo');      # "refs/karr/foo"
    my $full = $git->normalize_ref_name('refs/karr/foo'); # unchanged

Strips any leading C</> and prefixes C<refs/> unless the name already starts
with it. Dies with C<"Ref name is required\n"> when C<$ref> is C<undef>. Does
not otherwise validate the name -- see L</validate_helper_ref> and
L</validate_board_ref> for that.

=head2 validate_helper_ref

    my $full_ref = $git->validate_helper_ref($ref);
    my $full_ref = $git->validate_helper_ref( $ref, for_write => 1 );

Normalizes C<$ref> (L</normalize_ref_name>) and dies unless it is both a
syntactically valid git ref name and outside every namespace karr itself owns
or protects: C<refs/heads/>, C<refs/tags/>, C<refs/remotes/>, C<refs/bisect/>,
C<refs/replace/>, C<refs/stash>, C<refs/karr/> (the board),
C<refs/karr-local/> (pick locks, deletion tombstones and the fetched copy of
the remote, deliberately kept out of reach of any refspec -- #93, #178), C<refs/karr-remote/> (the
remote-tracking mirror every pull reconciles against) and
C<refs/karr-conflict/> (where a displaced local version is parked). Returns
the normalized ref on success. This is the gate
C<karr set-refs>/C<get-refs> go through via L</push_ref>/L</pull_ref>, so a
caller cannot point a helper ref at the board or at a branch.

C<for_write> adds the namespaces that may be read through a helper ref but not
written through one: C<refs/karr-foundation/chain/> and
C<refs/karr-foundation/log/>, which L<App::karr::Foundation::ChainStore> writes
with a schema and with compare-and-swap, and
C<refs/karr-foundation/questions/>, which L<App::karr::Foundation::Questions>
writes the same way -- answering by hand is C<karr-foundation answer>, a door
built for it, rather than a payload this command could only mangle. The rest of
C<refs/karr-foundation/> stays writable -- the fleet design document itself
lives there and was written with C<karr set-refs> -- and reading is never
restricted, because C<karr get-refs refs/karr-foundation/chain/step/3> is how
one looks at a step and cannot damage it. C<karr set-refs> passes the flag;
C<karr get-refs> does not.

=head2 retry_contended

    my @result = $git->retry_contended( $what, sub {
        my ($try) = @_;
        ...
        return ();       # lost the race -- read again and retry
        return $answer;  # committed -- stop retrying
    } );

Runs C<$attempt> (called with the 1-based attempt number) with randomised
exponential backoff in between (1 ms doubling to 100 ms), for at most five
seconds, until it returns something other than the empty
list. C<$attempt> returning C<()> means "another writer got there first, read
again and retry"; any other return value is the final answer and comes back to
the caller untouched (as a list, in list context). An exception from
C<$attempt> propagates immediately without retrying -- only contention is
retried, not a real failure. C<$what> names the thing being updated, for the
message if the time runs out: this then dies with C<"karr: gave up updating
$what after N attempts over 5 seconds -- too many agents are writing the board
at once. Try again.\n">. The budget is time, not a count, because a writer
holding a ref's lock on a loaded host can be descheduled for tens of
milliseconds; a ref that really is wedged still fails, in five seconds.

Every compare-and-swap operation in this class -- L</write_ref_cas>,
L</delete_ref_cas>, L</allocate_next_id_ref> -- runs its attempt through here,
which is also where contention is told apart from real failure: a lost race
can surface natively as libgit2's C<GIT_EMODIFIED> (the ref moved),
C<GIT_ENOTFOUND> (it was deleted) or C<GIT_ELOCKED> (another process
currently holds its lock file). C<GIT_ELOCKED> is the one that decides whether
this actually works under real concurrency -- it is the common outcome once
more than one process is writing, and a retry loop that only recognised
C<GIT_EMODIFIED>-style mismatches still lost most writes (16 contenders on one
counter left 4 processes dead and 4 increments missing; #85).

=head2 write_ref

    $git->write_ref( $ref, $content );

Force-writes C<$ref> to a new parentless commit wrapping C<$content> (a
character string -- see L<App::karr::Encoding> for the octet boundary),
last-writer-wins. Retries transparently through L</retry_contended> when
another process holds the ref's lock, so an ordinary transient collision is
invisible to the caller; it surfaces only as the "gave up after N attempts"
exception when contention never clears, or as a C<karr: could not write ...>
exception for anything else. Returns a true value on success, C<undef> when
the repository can't be opened. Every non-CAS ref write in this class goes
through here -- L</save_task_ref>, L</write_config_ref>, L</write_next_id_ref>,
L</write_board_id_ref>, L</write_encoding_version> -- so it is not safe
against another writer's own write landing between two calls; use
L</write_ref_cas> when that matters.

=head2 write_ref_cas

    my $ok = $git->write_ref_cas( $ref, $content, $expected_old );

The compare-and-swap sibling of L</write_ref>: the write only lands if
C<$ref> still points at C<$expected_old> (a hex OID), where C<undef> means
"the ref must not exist at all". Returns C<1> when the write landed. Returns
C<0> -- not an exception -- when someone else won the race: the ref had
already moved, had already been deleted, or another process currently holds
its lock file (libgit2's C<GIT_ELOCKED>, the common case under real
contention, distinct from and handled alongside the stale-OID
C<GIT_EMODIFIED>/C<GIT_ENOTFOUND> case -- #85). A caller getting C<0> from a
single call is expected to be inside L</retry_contended>, re-read whatever it
just decided the new expected state is, and try again. A genuine failure
C<die>s with a C<karr: could not write ...> message rather than returning
C<0>. Unlike L</write_ref>, a failed write here never increments
L</pending_writes>.

=head2 delete_ref_cas

    my $ok = $git->delete_ref_cas( $ref, $expected_old );

The compare-and-swap sibling of L</delete_ref>: the ref is removed only if it
still points at C<$expected_old> (a hex OID; required -- dies with C<"karr:
could not delete ...: no expected revision given\n"> when omitted).
Internally this combines an explicit OID comparison (covering the window
between the caller's read and the lookup here) with libgit2's own
C<GIT_EMODIFIED> check on the actual removal (covering the window between
that lookup and the delete) -- together they make this a real
compare-and-swap, which the unguarded C<git_reference_remove> that
L</delete_ref> uses cannot be (#94). Returns C<1> when the delete landed,
C<0> when the ref had already moved or gone, or when another process
currently holds its lock (C<GIT_ELOCKED> -- same contention handling as
L</write_ref_cas>, #85). A caller getting C<0> is expected to be inside
L</retry_contended> and retry. A genuine failure C<die>s with a C<karr:
could not delete ...> message, as L</delete_ref> does too since #119. What
still separates the two is the guard, not the error handling: C<0> here means
"the ref moved or went first", while C<0> from L</delete_ref> means "there
was nothing to remove".

=head2 read_ref_with_oid

    my ( $oid, $content ) = $git->read_ref_with_oid($ref);

Reads C<$ref> and returns both its current OID (hex string, or C<undef> when
the ref doesn't exist or the repository can't be opened) and the
character-string content of the commit it points at (chomped of one trailing
newline, matching the old C<git cat-file> transport; empty string when there
is nothing to read). Always returns both from the same read -- a
compare-and-swap caller that fetched the OID and the content separately would
be guarding against the wrong revision if the ref moved in between.

L</load_task_ref_with_oid> is the task-shaped version of this, and answers a
missing task with C<(undef, undef)> rather than C<(undef, '')>: its second
slot holds an L<App::karr::Task>, and there is no empty task the way there is
an empty string. The half worth testing is the same in both -- absence is
C<undef> in the first slot, which is where every caller in this distribution
reads it from.

=head2 read_ref

    my $content = $git->read_ref($ref);

The content half of L</read_ref_with_oid>, for callers that don't need the
OID. Returns the empty string when the ref doesn't exist, never C<undef>.

=head2 ref_exists

    if ( $git->ref_exists($ref) ) { ... }

Returns C<1> when C<$ref> exists, C<0> otherwise -- including when the
repository can't be opened.

=head2 delete_ref

    my $removed = $git->delete_ref($ref);

Deletes C<$ref>. Retries transparently through L</retry_contended> while
another process holds the ref's lock. Returns C<1> when this exact call is
the one that removed it and C<0> when there was nothing to remove -- the ref
was not there, or the repository can't be opened at all (which includes the
global-destruction refusal every native operation in this class degrades to,
#63). A delete that was attempted and refused C<die>s with a C<karr: could
not delete ...> message, the same way L</delete_ref_cas> and L</write_ref>
report a real failure: C<0> means "not on the board", never "we could not
tell". It used to fold that failure into the same C<0>, and
L<App::karr::Lock/break_lock> read it as "already gone", so C<karr unlock>
announced a broken lock that was still held (#119). Unlike
L</delete_ref_cas>, the delete itself is unguarded -- whatever is at C<$ref>
goes, last-writer-wins.

=head2 start_journal

    $git->start_journal;
    $git->start_journal( root => $helper_ref );   # karr set-refs

Starts recording the board refs (C<refs/karr/*>) this object writes or
deletes: for each one, what it held before the first write and what it holds
now. Starting again forgets what was recorded so far.
L<App::karr::Role::SyncLifecycle/sync_before> calls it once its pull is
through, so the journal holds exactly the command's own writes -- the ones
L</take_back_journal> undoes when the push finds that the remote moved
underneath them, or that this clone may not write it at all.

C<root> records the refs under that prefix instead of the board's:
C<karr set-refs> journals the one helper ref it writes, so a push denied
write access can take that write back too.

=head2 journal_refs

    my @refs = $git->journal_refs;

The board refs the journal (L</start_journal>) has seen this object change,
sorted. A ref written and then put back to what it held is not among them.

=head2 stale_own_writes

    my @refs = $git->stale_own_writes;

The refs that are both stale after the last L</push> (L</push_stale>) and
written by this object since L</start_journal> -- the id counter excepted,
which converges on its own (L</pull> keeps the further one). Non-empty means
the command's own writes were made against a board the remote has moved past.

=head2 take_back_journal

    my $took = $git->take_back_journal;
    my $took = $git->take_back_journal( next_id => 1 );   # a denied push
    # { back => [ 'refs/karr/tasks/12/data', ... ],   # put back
    #   left => [ 'refs/karr/log/developer/a@b' ] }   # could not be

Undoes what the journal (L</start_journal>) recorded and closes it: every
board ref this object changed is put back to what it held before, and a
deletion's tombstone is dropped with it, so nothing of it is published. A ref
that no longer holds this object's last write is not touched -- another
process has written it since, and that write stands -- and neither is one
whose reset fails; the id counter C<refs/karr/meta/next-id>, which only ever
moves forward, is kept unless C<next_id> is given.

Returns a hash reference with two sorted lists of ref names. C<back>: the refs
that were put back. C<left>: the refs this object changed that were I<not> put
back -- another process wrote them since, the reset or the delete failed, or
the repository could not be opened at all (then every changed ref is in
C<left>). Whatever is in C<left> still carries this object's change, or
another process's on top of it, and is not on the remote. The id counter kept
because C<next_id> was not given is in neither list: keeping it is the
intent, not a failure. Both lists are empty when no journal was open.

This is the other half of a guarded push (L</push>): when the remote moved
underneath a ref the command wrote, the command's writes were decided against
a board that no longer exists, and L<App::karr::Role::SyncLifecycle/sync_after>
takes them back before it pulls in what the other clone published. The ref
writes are bookkeeping, not board edits: they do not count towards
L</pending_writes> and they record no tombstone.

C<< next_id => 1 >> takes the counter back as well, on the same terms as
every other ref (only while it still holds this object's write). That is the
denied push (L</push_failure>): nothing of the command may stay in a clone
that cannot publish it (L<App::karr::CloneState>), and an id burnt in a clone
whose writes never leave it protects nobody.

=head2 has_remote

    if ( $git->has_remote('origin') ) { ... }

Returns true when C<$remote> (default C<origin>) is configured, false
otherwise -- including when the repository can't be opened.

=head2 remote_has_board

    my $there = $git->remote_has_board($remote);   # default 'origin'

Asks C<$remote> whether it advertises anything under C<refs/karr/> without
fetching. Three answers, and the third is not the second: C<1> when the remote
has a board, C<0> when it answered and has none (C<$remote> not being
configured included), and C<undef> when the question could not be put --
unreachable remote, no C<git> CLI, or no answer within the probe's budget.
L</last_error> carries the reason for C<undef>.

The budget is C<KARR_TRANSPORT_TIMEOUT> capped at 10 seconds, and the cap
applies to C<0> ("no limit") as well: this call runs unasked in front of a
read command, and an unasked round trip that can hang forever is worse than
one that gives up. It is the budget for the probe, not for each attempt: the
native transport is asked first with half of it, and the C<git> CLI gets
whatever is left of the deadline, so a silent remote costs the cap once rather
than twice. C<KARR_NO_CLI_FALLBACK> leaves the native attempt alone with the
whole budget instead.

The CLI is still worth a fallback now that the native transport is bounded for
C<ssh://> too (#174, #203), because libgit2 reads no C<~/.ssh/config>: a
C<Host> alias, the C<IdentityFile>, C<User> or C<Port> under it, and a
C<ProxyCommand> exist only for the CLI, and a remote written as C<board:x.git>
is taken by libssh2 for the literal host C<board>.

Neither route can stop and ask: no credential prompt, no ssh passphrase
prompt. A key that needs a passphrase with no agent behind it fails the probe
instead.

L<App::karr::Role::BoardDiscovery/require_local_board> is the caller: a fresh
clone holds no C<refs/karr/*> because C<git clone> does not fetch them, which
is indistinguishable from having no board until someone asks the remote.

=head2 fetch

    my $ok = $git->fetch($remote);   # default 'origin'

Runs a plain C<git fetch> using the remote's configured refspecs -- unlike
L</pull>, this does not go through the C<refs/karr-remote/> mirror or touch
the board at all. Returns C<1> when C<$remote> isn't configured (a no-op) or
the fetch succeeds, C<0> on failure with L</last_error> set. Tries the native
libgit2 transport first and falls back to the system C<git> CLI on failure
(see L</DESCRIPTION>).

=head2 push_rejections

    my $rejected = $git->push_rejections;
    # [ { ref => 'refs/karr/tasks/12/data', reason => 'stale info' }, ... ]

Returns the per-ref rejections from the most recent C<push>, C<push_ref> or
C<push_foundation>, as an array reference of
C<< { ref => $name, reason => $text } >> hashes. Empty when the last push
succeeded, and empty when it failed as a whole --
no connection, a killed transport -- rather than ref by ref: a rejection is
the server's final answer, not a transport failure, and the two are kept
apart. Empty, too, when the push was denied write access (L</push_failure>),
even where the transport listed its refs as refused -- which on the native
transport needs every ref of the push refused; one that landed leaves the
others here as rejections. Reset to empty at the
start of every push attempt, so a rejection from an earlier call never
lingers into the read after a later one succeeds.

libgit2's C<git_remote_push> returns success even when the far side refused
every single ref -- a pre-receive hook, a protected ref, a non-fast-forward on
a non-forced refspec. The per-ref outcome only exists in the
L<Git::Native::Remote::Result> C<push> hands back, and karr used to throw
that away, so a push that landed nothing was reported as a completed sync and
the board diverged in silence (ticket #84). This is where that outcome
survives the call; the CLI fallback parses C<--porcelain> output into the
same shape, so both transports answer the same way.

L<App::karr::Role::SyncLifecycle> and L<App::karr::SyncGuard> both check this
after a failed push and stop retrying once it is non-empty: the remote was
reached and gave its answer, so further attempts would only collect the same
refusal again -- unless L</push_contention> says the answer was "someone else
got here first", which is not an answer worth keeping.

=head2 push_contention

    if ( !$git->push and $git->push_contention ) {
        # transient: the same push again can land
    }

Returns true when the last push was rejected I<and> every rejected ref was
rejected because another push reached it first, rather than because the far
side refused it. False when the push succeeded, when it failed as a whole, and
whenever a single one of the rejected refs carries a reason that is a real
refusal: one protected ref among ten contended ones still makes the push final,
because pushing again cannot change that ref's answer.

Two concurrent pushes creating the same brand-new ref are refused by the
receiving side, and the next push of the same refspec goes through. libgit2's
local transport says C<"failed to write reference 'X': a reference with that
name already exists">; C<git-receive-pack> -- every real remote -- says
C<"failed to update ref">, having also lost updates whose advertised old value
moved underneath the push. Both are recognised here, so
L<App::karr::Role::SyncLifecycle> and L<App::karr::SyncGuard> spend their
retries on them instead of reporting a create that wrote its card as a failure
(#181). It is not a local-transport quirk: against a real C<git daemon> it is
the more common outcome of the two, because receive-pack updates all refs in
one transaction and one contended ref fails the lot.

Pushing again is safe on the board push because it is guarded (L</push>):
the next attempt still expects what this clone last saw on the remote, so if
the other push did land, that attempt comes back stale (L</push_stale>)
instead of overwriting it.

=head2 push_failure

    my $failure = $git->push_failure;
    # { class => 'denied', reason => 'no credentials for HTTPS', remote => 'origin' }

Why the most recent L</push>, L</push_ref> or L</push_foundation> failed, as a
hash reference, or C<undef> when it landed (or none has run yet). Reset at the
start of every push, so a failure never lingers into the read after a later
push succeeds. C<class> is one of five:

=over 4

=item C<denied>

The remote was reached, or the transport asked for credentials, and this
clone may not write: no credentials for HTTPS, no SSH key the remote accepts,
a read-only key, a token without write access, a local repository this user
cannot write. On the native transport L<Git::Native::Error>'s C<is_auth> decides
where libgit2 raised C<GIT_EAUTH>; otherwise, and on the CLI, the
transport's text does. Pushing again cannot help until the access is fixed.

Three things are never C<denied>, because none of them says this clone cannot
write: a rate limit (any 429 or C<Too Many Requests>, and a 403 whose text
names a rate limit -- which libgit2 drops, so only the CLI can tell), which
is C<other>, and so is a 403 libgit2 reports without an authentication error
beside it, because there a rate limit cannot be ruled out; a ref the remote
refused for a reason of its own -- a hook declining, whatever the hook
printed -- which is C<rejected>; and a
filesystem permission error about anything but the remote's files -- this
clone's own F<.git>, a hook script -- which is C<other>. Such an error counts
as the remote's only in the remote's own words (C<remote: ...>, C<remote
unpack failed: ...>) or on a line naming the path of a remote that is a local
repository.

=item C<unreachable>

The remote was not reached: the host name did not resolve, the connection was
refused or timed out. The one class a retry can cure.

=item C<rejected>

The remote refused refs one by one (L</push_rejections>), contention included
(L</push_contention>).

=item C<stale>

The remote no longer holds what this clone last saw (L</push_stale>).

=item C<other>

Anything else; C<reason> is the first line of L</last_error>,
C<the remote is rate limiting requests> for a rate limit, or for the 403
libgit2 cannot explain C<the remote answered 403 Forbidden -- no write access
or a rate limit, the native transport cannot tell which>.

=back

C<reason> is a short phrase for the user (C<"the SSH key is read-only">,
C<"the connection was refused">), C<remote> the remote's name. The reason is
without the userinfo of any URL in it (L<App::karr::Error/strip_userinfo>),
and so is L</last_error>. The class is
the verdict of the transport the push ended on: when the native transport
fails and the CLI fallback runs, the CLI's answer replaces the native one. A
push denied over the CLI is reported as denied even when C<--porcelain> also
listed its refs as refused -- a read-only local remote fails every ref with
C<unpacker error> or C<atomic transaction failed> (C<failed to update
ref> without C<--atomic>) -- and fills neither
L</push_rejections> nor L</push_stale>, because neither of those answers is
what happened. The same goes for the native transport, whose local transport
lists a ref it cannot write into a local remote as refused with the file error
as its reason (C<failed to create locked file '/srv/o.git/refs/karr/x.lock':
Permission denied>, C<failed to make directory '/srv/o.git/refs/karr':
Permission denied>): when every ref of the push was refused that way, that is
denied, not rejected. A push where any ref was refused for a reason of its own
stays C<rejected>, and so does one where some refs landed: libgit2 pushes ref
by ref, and a clone that could write part of the push can write.

=head2 push_sent

    my $n = $git->push_sent;
    my $sent = $git->push_sent('refs/karr-foundation/chain/step/1');

Without an argument, reports the number of refs selected by the most recent
successful guarded L</push> or L</push_foundation>, including deletions. A
successful custom refspec or L</push_ref> reports C<1> rather than an expanded
count; a forced board push reports its unmirrored count. C<0> means the push
failed or no work was sent. A non-atomic failed push can still have updated
some refs; L</push_updated> reports those.

With a ref argument, returns true if the guarded push selected that exact ref,
even when the push failed. Without an argument the failed push still reports
C<0>. The ref query returns false for an omitted ref and when the push recorded
only a count rather than exact refs. Selection does not mean the ref changed:
a sent ref can already be up to date. L</push_updated> distinguishes an actual
update. A successful push with a nonzero count can lift a denied read-only state
(L<App::karr::CloneState/note_push_landed>).

=head2 push_url

    my $url = $git->push_url;            # remote 'origin'
    my $url = $git->push_url($remote);

The effective push URL of C<$remote>: its C<pushurl> (or C<pushInsteadOf>
applied to its fetch URL) where one is configured, its C<url> otherwise --
the URL a push actually goes to. Returned without userinfo
(L</without_userinfo>). C<undef> when the remote is not configured or the
repository cannot be opened.

=head2 without_userinfo

    my $shown = App::karr::Git->without_userinfo($url);

C<$url> with the userinfo of a C<scheme://user:password@host/...> URL taken
out -- the form every URL karr prints or stores is in. The userinfo runs to
the last C<@> before the host, so a password with a raw C<@> in it goes
entirely: C<https://user:p@ss@host/x> becomes C<https://host/x>. An
scp-style C<user@host:path> is left as it is: there the user is the SSH
login, part of the address, and carries no secret. The same cleanup as
L<App::karr::Error/strip_userinfo>, which does it for every URL in a text.

=head2 probe_push_access

    my $can = $git->probe_push_access;   # 1, 0 or undef

Asks whether this clone may write C<$remote> (default C<origin>) without
changing anything there. C<1>: it may (or no such remote is configured). C<0>:
write access is denied, with L</push_failure> saying why, exactly as a denied
push would. C<undef>: it could not be told -- the remote was not reached, the
git CLI is not available or C<KARR_NO_CLI_FALLBACK> forbids it, or the board
has no ref to ask about -- with L</push_failure> saying why where there is a
reason.

A remote on a real transport is asked with C<git push --dry-run>: https and ssh
remotes check write access when the push connects. A repository on a local
path checks nothing until it is written, so there the repository's own
directories are asked whether this user can write them.
C<karr sync> uses this in a clone that learned it cannot write
(L<App::karr::CloneState>) when it has nothing to push, because a push that
sends nothing succeeds without proving anything.

=head2 unpublished_refs

    my $refs = $git->unpublished_refs;   # { 'refs/karr/tasks/12/data' => 'changed', ... }

The board (C<refs/karr/*>) and fleet (C<refs/karr-foundation/*>) refs this
clone holds differently from the remote's last known state -- the
C<refs/karr-remote/> and C<refs/karr-local/foundation-remote/> mirrors -- as
C<< { ref => 'changed' | 'deleted' } >>. C<deleted> is a deletion recorded here
(a tombstone) of a ref the mirror still has. Exactly what the next push would
send; no network round trip, because the mirror is what the last pull or push
left. Empty when C<$remote> (default C<origin>) is not configured.

=head2 push_updated

    my $changed = $git->push_updated('refs/karr-foundation/chain/step/1');

True when the most recent push actually updated the named remote ref, including
a ref that landed in a partially failed non-atomic push. An empty push or an
already up-to-date ref is not an update. The result is reset on the next push;
it does not prove that a later concurrent update has not changed the ref.

=head2 push_stale

    my $stale = $git->push_stale;   # [ 'refs/karr/tasks/12/data', ... ]

The board or fleet refs the most recent guarded L</push> or
L</push_foundation> could not publish because the remote no longer holds the
expected value. Empty after success or a failure classified for another reason;
reset at the start of each push. On a non-atomic route, other refs may have
landed even though the push reports stale.

A stale ref is neither a transport failure nor a rejection, and the same push
again cannot land it. What it needs is a pull, which brings the other clone's
version in, and then the command decides what its own write still means --
L<App::karr::Role::SyncLifecycle/sync_after> does exactly that. The refs are
not listed in L</push_rejections>.

=head2 push

    my $ok = $git->push( $remote, $refspec );
    my $ok = $git->push( $remote, undef, force => 1 );   # karr sync --push --force

Pushes the board to C<$remote> (default C<origin>), or C<$refspec> instead of
the board when one is given. Returns C<1> when C<$remote> isn't configured or
the push lands, C<0> otherwise, with L</last_error> saying why and
L</push_failure> what kind of failure it was.

The board push is guarded. It sends only the board refs this clone
changed since it last synced -- those that differ from the
C<refs/karr-remote/> mirror -- plus a deletion for every ref this clone
deleted and has not published yet (recorded under C<refs/karr-local/deleted/>,
so the record outlives the process that made the deletion). Each of them goes
out on a condition: the remote must still hold what the mirror says it held,
and a ref the mirror does not have must not exist there at all, so a new card
is created and never written over somebody else's. When a condition fails
L</push_stale> names the refs; on a non-atomic route other refs may land; when the far side refuses a
ref outright, L</push_rejections> does. The mirror follows what the push
published. It does I<not> prune -- a ref on the remote that this clone has
never seen is another agent's card, not a leftover, and pruning it is how a
card was lost outright (#178) -- and a deletion of a ref the mirror never had
is not sent either, for the same reason.

The guarded push goes through the git CLI (C<--force-with-lease>,
C<--atomic>), the reverse of every other transport call here: libgit2 has no
lease option and cannot push atomically. Where the CLI cannot run, or
C<KARR_NO_CLI_FALLBACK> is set, the native transport checks the conditions in
the push's negotiation callback, against the refs the remote advertises at
that moment; one failed condition stops the whole push. Not being atomic, it
can still land part of a push the remote refuses ref by ref -- and so can the
CLI against a server that does not support C<--atomic>, which gets the push
without it. Either way the mirror follows the refs that landed, unless the
push was denied: the command's change is taken back then (L</take_back_journal>),
and the next pull brings in whatever of it the remote holds.

C<< force => 1 >> is the board push as it was before: every local board ref
under the forced refspec C<+refs/karr/*:refs/karr/*>, whatever the remote
holds. C<karr sync --push --force> is the only caller; it republishes a board
over a remote that is empty or presents a different board, where the guarded
push would send nothing (the mirror still says the remote has it all) or come
back stale. A custom C<$refspec> (as L</push_ref> uses) is sent
forced as given, with no deletions and no mirror update.

Without a configured remote it is nearly a no-op: it still clears those
deletion records, because they are what this clone owes a remote and there is
no remote to owe (#197). Otherwise a repository that never pushes accumulates
one tombstone per deleted card forever, and adding a remote later publishes
every deletion it ever made in a single push.

A remote whose push URL is a local path other than its fetch URL never takes
the native transport at all: libgit2 connects to the push URL there and writes
to the fetch URL anyway, so the CLI carries it instead, or -- under
C<KARR_NO_CLI_FALLBACK> -- this returns C<0> with L</last_error> naming both
URLs (#208, and L</DESCRIPTION> for the whole of it).

=head2 pull

    my $ok = $git->pull( $remote, accept_wipe => 0, accept_foreign => 0 );

Fetches the remote's board state into C<refs/karr-local/fetched/E<lt>remoteE<gt>/>
and reconciles the local board against it, using the
C<refs/karr-remote/E<lt>remoteE<gt>/> mirror as the last reconciled state (see
L</DESCRIPTION> for the full algorithm and its exceptions). The id counter
C<refs/karr/meta/next-id> only moves forward, including past the highest task
id. Divergent activity-log segments are joined only when both sides are
provable complete-record appends to the mirror and their first new lines differ.
The remote content precedes the local suffix; the mirror tracks the remote
version. A missing base, rewrite, invalid record or ambiguous equal first
lines falls back to reporting the conflict and parking any local version. Returns C<1> when C<$remote>
isn't configured (a no-op) or reconciliation completes, C<0> on a transport
failure. Three situations C<die> rather than returning C<0>: a reconciliation
that would delete every remaining board ref (pass C<accept_wipe =E<gt> 1> --
C<karr sync --prune> -- to allow it), a remote presenting a board with a
different C<refs/karr/meta/board-id> (pass C<accept_foreign =E<gt> 1> --
C<karr sync --accept-foreign-board> -- to allow it), and a ref the
reconciliation decided on but could not write locally, because another process
holds its lock file or left a stale one behind. None of
them moves the mirror for a ref the board did not take, and neither does a
pull that fails in transport or is killed partway, so the next pull decides
those refs again instead of mistaking the stale local version for unpushed
work and force-pushing it over the remote (#154). The exception is what stops the
caller's push: this method never reports an unapplied ref as success.

=head2 has_pending_deletes

    if ( $git->has_pending_deletes ) { ... }

True when this clone has deleted board refs that no push has published yet
(the tombstones under C<refs/karr-local/deleted/>; see L</push>).

It is what tells a C<karr destroy> whose push has not landed apart from a
fresh clone: both hold nothing under C<refs/karr/> while the remote still has
the whole board, and the automatic fetch in
L<App::karr::Role::BoardDiscovery/require_local_board> would answer the first
one by fetching back exactly what was just destroyed.

=head2 push_ref

    my $ok = $git->push_ref( $ref, $remote );

Pushes a single ref (not the board) with a forced, non-pruning refspec, after
validating it through L</validate_helper_ref> -- so this dies rather than
silently pushing when C<$ref> is in a protected namespace or is not a legal
ref name. Same return contract as L</push>: C<1> for a no-op or success, C<0>
on rejection or transport failure, with L</push_failure> saying which. This is
what C<karr set-refs> uses to publish a helper ref.

=head2 pull_ref

    my $ok = $git->pull_ref( $ref, $remote );

Fetches a single ref (not the board) with a forced refspec, after validating
it through L</validate_helper_ref>. Returns C<1> on success (or when
C<$remote> isn't configured), C<0> on failure. This is what C<karr get-refs>
uses to pull a helper ref someone else published.

=head2 pull_foundation

    my $ok = $git->pull_foundation($remote);   # default 'origin'

Fetches C<refs/karr-foundation/*> into the C<refs/karr-local/foundation-remote/E<lt>remoteE<gt>/>
mirror and reconciles the local namespace against it, on the same four cases
L</pull> resolves for the board: a ref the remote added is adopted, one the
remote deleted since the last sync is deleted here too, one that exists only
locally is unpushed work and is kept, and where both sides moved the same ref
the remote's version takes the slot and a warning names it.

Three things the board's pull does that this does not, each deliberate and
argued at C<FOUNDATION_ROOT> in the source: there is no wholesale-wipe refusal
(an emptied chain is a normal end state, and a guard that has to be waved
through routinely stops being read), no board-identity check of its own (the
board's runs first, in the same C<karr sync>, against the same remote), and no
conflict parking (a displaced chain step is re-planned, not read back).

Returns C<1> when C<$remote> isn't configured (a no-op) or reconciliation
completes, C<0> on a transport failure. Like L</pull> it C<die>s -- rather than
returning C<0> -- when it decided on a ref it could not then write locally,
because the caller's next step is the push and pushing after a partial pull
would force the older version over the newer one (#154).

=head2 push_foundation

    my $ok = $git->push_foundation($remote);   # default 'origin'

Publishes locally changed C<refs/karr-foundation/*> refs and known pending
deletions without pruning. Each is guarded against the fleet's own per-remote
mirror C<refs/karr-local/foundation-remote/E<lt>remoteE<gt>/>; a ref absent
from the mirror must still be absent remotely. A stale expectation is reported
through L</push_stale>, and only refs that landed advance the mirror. As for
L</push>, native pushes and CLI pushes to servers without atomic support can
land only part of a push. Same return contract as L</push>.

The deletions are the point. C<refs/karr-foundation/*> is written from more
machines than a board is, and its retention really removes refs
(L<App::karr::Foundation::ChainStore/prune_logs>), so both obvious shortcuts
lose data: a pruning push takes another machine's just-written run log off the
remote (#178, one namespace over), and publishing no deletions at all makes
every pruned run come straight back on the next pull, forever. So deletions
travel the way the board's have since #178 -- as tombstones under
C<refs/karr-local/foundation-deleted/>, written by L</delete_ref> before the ref
goes and cleared by the push that published them.

A clone with nothing under C<refs/karr-foundation/> and no such tombstone
pushes nothing at all, which is both correct and what keeps this off the wire
in every repository that does not carry fleet state. With no remote configured
it clears those tombstones instead of keeping them, for the reason spelled out
at L</push>: they are what this clone owes a remote, and there is none (#197).

=head2 board_encoding_version

    my $version = $git->board_encoding_version;

Returns the board's stamped encoding contract version as an integer, or
C<1> when C<refs/karr/meta/encoding> is absent or unparseable -- C<1> means
"written before this ref existed", i.e. every board from before ticket #53.
Cached per instance after the first read; L</write_encoding_version> and
L</replace_board_refs> both invalidate the cache, since either can change
what is currently stamped.

=head2 write_encoding_version

    $git->write_encoding_version;              # stamps the current contract version
    $git->write_encoding_version($version);

Stamps C<refs/karr/meta/encoding> with C<$version> (default: the current
contract version). Invalidates the per-instance cache L</board_encoding_version>
keeps, so the next read reflects the new value. C<karr repair --yes> calls this,
and so do C<karr init> and C<karr import DIR --yes> -- but only when they
create the board instead of adding to one that already had refs, since the marker speaks
for every ref under C<refs/karr/>; see
L<App::karr::BoardStore/stamp_encoding_version>.

=head2 board_is_legacy_encoded

    if ( $git->board_is_legacy_encoded ) { ... }

Returns C<1> when L</board_encoding_version> is below the current contract
version -- this board still carries the double-UTF-8-encoded payloads
L<App::karr::Encoding> describes -- C<0> otherwise.

=head2 maybe_repair_legacy

    my $data = $git->maybe_repair_legacy($data);

Returns C<$data> unchanged unless L</board_is_legacy_encoded>, in which case
it is run through C<repair_mojibake> first. Callers that read board payloads
(task frontmatter, config, activity log entries) route them through this
rather than checking the flag themselves.

=head2 read_board_id_ref

    my $id = $git->read_board_id_ref;

Returns this board's identity (C<refs/karr/meta/board-id>, normalized --
whitespace stripped), or C<undef> when it isn't stamped -- true of every
board created before ticket #95. See L</DESCRIPTION> for why this exists
(telling a swapped remote apart from the right one).

=head2 write_board_id_ref

    $git->write_board_id_ref($id);

Stamps C<refs/karr/meta/board-id> with C<$id>.

=head2 new_board_id

    my $id = $git->new_board_id;   # 32 hex chars, 128 bits

Returns a fresh random board identity: 128 bits as lowercase hex. An accident
guard, not a secret -- collisions, not adversaries, are what it defends
against.

=head2 ensure_board_id_ref

    my $id = $git->ensure_board_id_ref;

Returns the board's identity, stamping a fresh one first if none exists yet.
Read-before-write: an existing id is never replaced, which is what makes
calling this safe on a half-initialized board -- re-keying would make every
other clone see this one as foreign (L</pull>'s C<accept_foreign> case).

=head2 save_task_ref

    $git->save_task_ref($task);

Writes C<$task> (an L<App::karr::Task>) to its
C<refs/karr/tasks/E<lt>idE<gt>/data> ref via L</write_ref> -- last-writer-wins.
See L</save_task_ref_cas> for the guarded version.

=head2 load_task_ref

    my $task = $git->load_task_ref($id);

Returns the L<App::karr::Task> at C<refs/karr/tasks/E<lt>idE<gt>/data>, or
C<undef> when it doesn't exist.

=head2 load_task_ref_with_oid

    my ( $oid, $task ) = $git->load_task_ref_with_oid($id);

Same as L</load_task_ref> but also returns the OID the task was read from,
for a caller (L<App::karr::Cmd::Pick>) that means to write it back under
compare-and-swap -- pairing OID and content from one read for the same
reason L</read_ref_with_oid> does. Returns C<(undef, undef)> when the task
doesn't exist -- note this differs from L</read_ref_with_oid>, which answers
a missing ref with C<(undef, '')>, because that one's second slot is text and
this one's is an object. Test the OID, not the second slot: it is C<undef>
for an absent thing in both, so a caller carrying a habit from one to the
other still asks the right question. Legacy boards
(L</board_is_legacy_encoded>) have their frontmatter repaired as part of the
parse.

=head2 save_task_ref_cas

    my $ok = $git->save_task_ref_cas( $task, $expected_old );

The compare-and-swap sibling of L</save_task_ref>: same contract as
L</write_ref_cas>, applied to C<$task>'s data ref.

=head2 list_task_refs

    my @ids = $git->list_task_refs;

Returns every task id that has a C<refs/karr/tasks/E<lt>idE<gt>/data> ref,
numerically sorted, deduplicated. Deliberately matches only the C<data> ref
and not e.g. C<.../lock>: a lock ref left behind by a process that died
mid-pick must not make L</load_task_ref> get asked to load a task that no
longer exists (#45).

=head2 list_refs

    my @refs = $git->list_refs($prefix);   # default 'refs/karr/'

Returns the full names of every ref matching C<"$prefix*">, glob-scoped
server-side rather than filtered client-side after listing everything. Empty
list when the repository can't be opened.

=head2 ref_oids

    my $oids = $git->ref_oids($prefix);   # { $ref => $hex_oid, ... }

Returns a hashref of every ref under C<$prefix> (default C<refs/karr/>)
mapped to its current OID as a hex string. Refs that can't be resolved are
silently omitted rather than included with an undef value. Returns C<undef>
-- not an empty hashref -- when the repository can't be opened; callers
throughout this class guard with C<< $git->ref_oids(...) || {} >>.

=head2 read_config_ref

    my $config = $git->read_config_ref;   # hashref

Returns the board config as a hashref, parsed from C<refs/karr/config>
(YAML) and repaired if the board is legacy-encoded. Returns C<{}> -- not
C<undef> -- when the ref is absent or empty.

=head2 write_config_ref

    $git->write_config_ref($config);

Serializes C<$config> to YAML and writes it to C<refs/karr/config> via
L</write_ref>.

=head2 read_next_id_ref

    my $next = $git->read_next_id_ref;

Returns the next task id to be handed out, as an integer. Returns C<1> when
the ref is absent or unparseable. This is a plain, unguarded read -- see
L</allocate_next_id_ref> for the version that actually reserves an id.

=head2 write_next_id_ref

    $git->write_next_id_ref($next_id);

Unconditionally writes the next-id counter via L</write_ref>. Not
compare-and-swapped -- a direct caller races with L</allocate_next_id_ref>;
this is for whole-board writers (C<karr import>, C<repair>) restamping the
counter outright, not for handing out an id.

=head2 allocate_next_id_ref

    my $id = $git->allocate_next_id_ref;

Hands out one task id and advances the counter past it, atomically: the read
and the compare-and-swapped write happen inside one L</retry_contended> loop,
so two callers racing for the same id can never both receive it and silently
overwrite each other's task (#44). Returns the allocated id.

The id is the counter's value, or the first id past the highest existing task
ref when the counter is behind it -- so a counter that has fallen behind the
cards never hands out an id one of them holds.

That makes this the sole authority for handing out an id, but only for as long
as nothing else moves the counter: it was still possible for two creates to
receive the same id when a pull walked the counter backwards between them
(#172), which is why L</pull> merges that ref forward instead of adopting the
remote's value, and moves it past the highest task id it ends up with.

=head2 validate_board_ref

    my $ref = $git->validate_board_ref($ref);

The mirror image of L</validate_helper_ref>: dies unless C<$ref> is
non-empty, inside the board namespace C<refs/karr/>, and a syntactically
valid git ref name. Returns C<$ref> unchanged on success.
L</replace_board_refs> (C<karr restore>) validates every ref in a snapshot
through this before writing anything, so a hand-edited backup can't point a
ref like C<refs/heads/main> at a board commit.

=head2 replace_board_refs

    $git->replace_board_refs( \%refs );   # { $ref => $content, ... }

Makes the board consist of exactly the given refs: C<karr restore>'s
primitive. Every ref name is validated (L</validate_board_ref>) and every
commit object built I<before> any ref is touched, so a single bad name or
non-text value in C<%refs> dies without leaving the board half-overwritten.
The given refs are then written in place -- never through a
delete-everything-then-rewrite step, so the board is never briefly empty --
and any existing board ref not present in C<%refs> is deleted afterwards,
best-effort: a ref that resists deletion is left in place with a warning
rather than failing the whole restore. Always returns C<1> once the given
refs are in place, even when some stray ref could not be removed. Resets the
cached L</board_encoding_version>, since a restored snapshot may carry a
different one than the board had.

=head2 delete_refs

    $git->delete_refs($prefix);

Deletes every ref currently under C<$prefix> (via L</delete_ref>, so each one
is itself retried against lock contention). Every ref is attempted even when
an earlier one refuses. Re-reads the prefix afterwards rather than trusting
the deletes to have all landed, and dies if anything is still there -- naming
each refusal and its reason, or naming the leftover refs when nothing raised
one. This is what C<karr destroy> uses, and a partial destroy reported as a
success would be worse than one that fails loudly. A ref that another process
removed in the meantime is not a failure: gone is gone.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/karr/issues>.

=head2 IRC

Join C<#langertha> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
