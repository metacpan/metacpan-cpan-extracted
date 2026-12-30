#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
# First, so that its exit override is in place before any App::karr module
# compiles.
use TestKarr ();
require_git_c();

# The verdict on a failed push or pull: denied, unreachable, rejected or other,
# and no secret from a URL in anything karr prints or stores.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 337-push-classification-context.t
# =========================================================================
{
    package K402::T337;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'needs a POSIX shell for the scene setup', 1 unless TestShell::have_sh();

use Test::More;
use Path::Tiny qw( path );
BEGIN {
    require TestDenied;    # not `use`: its import would skip the whole file
    no strict 'refs';
    *{ __PACKAGE__ . "::$_" } = \&{"TestDenied::$_"} for qw( new_scene run karr_config can_deny );
}
use TestHttpStub qw( http_stub );
use App::karr::Git;

# Ticket k333 (review finding R2): "denied" makes a clone read-only, so it must
# not be said of anything but "this clone has no write access". Three things
# that were taken for it, each pinned here:
#
#   - a rate limit (a 403 or 429 the remote sends because this clone asked too
#     often) is `other`;
#   - a ref the remote refused for a reason of its own -- a hook declining, in
#     whatever words the hook used -- is `rejected`;
#   - "Permission denied" about anything but the remote's files -- this clone's
#     own .git, a hook script, a remote whose path merely contains "hook" -- is
#     not the remote's answer.
#
# _classify_push_error( $text, $ctx ) takes the context
# App::karr::Git::_push_context builds: remote_paths (the remote's repository
# path when it is a local one) and rejected (the refs `git push --porcelain`
# listed as refused, each { ref, reason }). The first half is a table; the
# second half runs real pushes.

sub classify { return App::karr::Git::_classify_push_error( $_[0], $_[1] ) }

my $FILES = "this user cannot write the remote repository's files";
my $RATE  = 'the remote is rate limiting requests';
sub declined { return { rejected => [ { ref => 'refs/karr/x', reason => 'pre-receive hook declined' } ], @_ } }

# [ label, text, ctx, class, reason ]
my @cases = (
    # --- a hook declining: the push reached the remote, its answer is per ref
    [ 'hook words "Permission denied" + declined ref are not a denial',
      "remote: error: Permission denied: hook refuses refs/karr/x",
      declined(), other => 'remote: error: Permission denied: hook refuses refs/karr/x' ],
    [ 'a hook script the remote cannot read (its own Permission denied)',
      "remote: /bin/sh: 0: cannot open /srv/o.git/hooks/pre-receive: Permission denied",
      declined( remote_paths => ['/srv/o.git'] ), other => undef ],

    # --- a path that contains "hook" is not a hook
    [ 'a remote at /srv/webhooks.git whose objects dir is unwritable is still denied',
      "failed to create temporary file '/srv/webhooks.git/objects/pack/pack_git2_x': Permission denied",
      { remote_paths => ['/srv/webhooks.git'] }, denied => $FILES ],

    # --- the lock on a ref of an unwritable remote, per-ref reasons that carry no answer
    [ 'cannot lock ref, "atomic transaction failed"',
      "remote: error: cannot lock ref 'refs/karr/x': Unable to create '/srv/o.git/./refs/karr/x.lock': Permission denied",
      { rejected => [ { ref => 'refs/karr/x', reason => 'atomic transaction failed' } ], remote_paths => ['/srv/o.git'] },
      denied => $FILES ],
    [ 'cannot lock ref, "failed to update ref"',
      "remote: error: cannot lock ref 'refs/karr/x': Unable to create '/srv/o.git/./refs/karr/x.lock': Permission denied",
      { rejected => [ { ref => 'refs/karr/x', reason => 'failed to update ref' } ], remote_paths => ['/srv/o.git'] },
      denied => $FILES ],
    [ 'cannot lock ref, "unpacker error"',
      "remote: error: cannot lock ref 'refs/karr/x': Unable to create '/srv/o.git/./refs/karr/x.lock': Permission denied",
      { rejected => [ { ref => 'refs/karr/x', reason => 'unpacker error' } ], remote_paths => ['/srv/o.git'] },
      denied => $FILES ],

    # --- libgit2 on a local remote: only a line naming the remote's path counts
    [ 'libgit2 temp file, with the remote path: denied',
      "failed to create temporary file '/srv/o.git/objects/pack/pack_git2_x': Permission denied",
      { remote_paths => ['/srv/o.git'] }, denied => $FILES ],
    [ 'libgit2 temp file, without it: other',
      "failed to create temporary file '/srv/o.git/objects/pack/pack_git2_x': Permission denied",
      undef, other => undef ],

    # --- this clone's own .git is not the remote's
    [ 'libgit2: FETCH_HEAD of this clone is locked',
      "failed open - '/home/u/a/.git/FETCH_HEAD' is locked: Permission denied",
      { remote_paths => ['/srv/o.git'] }, other => undef ],
    [ 'git CLI: cannot open .git/FETCH_HEAD',
      "cannot open '.git/FETCH_HEAD': Permission denied",
      { remote_paths => ['/srv/o.git'] }, other => undef ],

    # --- a rate limit
    [ 'CLI 429: Too Many Requests',
      "remote: Too Many Requests\nfatal: unable to access 'https://h/x/': The requested URL returned error: 429",
      undef, other => $RATE ],
    [ 'libgit2 429',
      'unexpected http status code: 429', undef, other => $RATE ],
    [ 'CLI 403 with a secondary rate limit body',
      "remote: You have exceeded a secondary rate limit.\nfatal: unable to access 'https://h/x/': The requested URL returned error: 403",
      undef, other => $RATE ],
    [ 'a plain 403 stays denied (nothing says rate limit)',
      "fatal: unable to access 'https://h/x/': The requested URL returned error: 403",
      undef, denied => undef ],
);

for my $case (@cases) {
    my ( $label, $text, $ctx, $class, $reason ) = @$case;
    my ( $got, $why ) = classify( $text, $ctx );
    is $got, $class, "$label: class";
    if ( defined $reason ) { is $why, $reason, "$label: reason" }
    else { ok defined $why && length $why, "$label: has a reason" }
}

subtest 'other keeps the first line of the text as its reason' => sub {
    my ( $c, $why ) = classify( "remote: error: Permission denied: hook refuses refs/karr/x\nsecond line",
        declined() );
    is $c, 'other', 'other';
    is $why, 'remote: error: Permission denied: hook refuses refs/karr/x', 'the first line only';
};

# ---------------------------------------------------------------------
# Real pushes.
# ---------------------------------------------------------------------

# --- a hook that says "Permission denied" while declining ----------------
subtest 'a pre-receive hook refusing in words that say "Permission denied": rejected, no read-only state' => sub {
    my $s = new_scene( seed => 1 );
    my $hook = path("$s->{origin}/hooks/pre-receive");
    $hook->spew("#!/bin/sh\necho 'error: Permission denied: hook refuses refs/karr/x' >&2\nexit 1\n");
    chmod 0755, "$hook";

    # Through the Git object, the verdict it hands back.
    my $git = App::karr::Git->new( dir => $s->{clone} );
    $git->write_ref( 'refs/karr/x', "hi\n" );
    ok !$git->push, 'the push fails';
    my $failure = $git->push_failure;
    ok $failure, 'and says why';
    is $failure->{class}, 'rejected', 'the verdict is rejected, not denied';

    # Through the command.
    my $r = run( $s, 'create', 'probe' );
    is $r->{exit}, 1, 'karr create ends with exit 1';
    unlike $r->{stderr}, qr/was denied|read-only for the board/, 'without a denial message';
    my $c = karr_config($s);
    ok !exists $c->{'karr.readonly'}, 'git config has no karr.readonly';
    my $l = run( $s, 'list' );
    unlike $l->{stderr}, qr/cannot write the board|read-only/, 'and a later karr list gives no denied warning';
};

# --- a remote that rate limits --------------------------------------------
for my $stub ( [ 429, 'Too Many Requests' ], [ 403, 'You have exceeded a secondary rate limit.' ] ) {
    my ( $status, $body ) = @$stub;
    subtest "a remote answering $status ($body): other, the clone stays writable" => sub {
        my $port = http_stub( $status, $body );
        plan skip_all => 'could not start a local HTTP stand-in' unless $port;
        my $s = new_scene( seed => 1 );
        system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', "http://127.0.0.1:$port/o/r.git" );

        my $r = run( $s, 'create', 'probe' );
        is $r->{exit}, 1, 'exit 1';
        unlike $r->{stderr}, qr/was denied|read-only for the board/, 'not reported as a denial';
        my $c = karr_config($s);
        ok !exists $c->{'karr.readonly'}, 'git config has no karr.readonly';
        is $c->{'karr.lastpushreason'}, 'the remote is rate limiting requests', 'karr.lastPushReason says rate limit';
        is $c->{'karr.lastpushfailure'}, 'other', 'class other';
    };
}

# Ticket k347: Git's CLI does not attach errno to this server-side failure. It
# can mean EACCES, EROFS or ENOSPC, so it proves neither a stale board nor that
# this clone has been denied access. The porcelain calls every ref collateral
# ("atomic transaction failed"), and must not hide the diagnostic by treating
# it as stale and reapplying create three times.
subtest 'a remote that cannot create a board-ref directory is other, not stale or denied' => sub {
    plan skip_all => 'the bare repository cannot be made read-only' unless can_deny();

    my $s = new_scene();
    my $dir = path( "$s->{origin}/refs/karr" );
    my $mode = ( stat $dir )[2] & 07777;
    chmod $mode & ~0222, $dir->stringify;
    my $r = run( $s, 'create', 'probe' );
    chmod $mode, $dir->stringify;

    is $r->{exit}, 1, 'exit 1';
    like $r->{stderr}, qr/unable to create directory for \.\/refs\/karr\//,
        'the CLI directory-create diagnostic reaches the user';
    unlike $r->{stderr}, qr/changed on the remote while this command ran|board kept changing/i,
        'the remote is not misreported as a stale board';
    unlike $r->{stderr}, qr/was denied|read-only for the board/, 'the clone remains writable';
    my $c = karr_config($s);
    ok !exists $c->{'karr.readonly'}, 'git config has no karr.readonly';
    is $c->{'karr.lastpushfailure'}, 'other', 'the failure class is other';
};
}
}

# =========================================================================
# 327-push-failure-classification.t
# =========================================================================
{
    package K402::T327;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestClosures qw( require_native_transport );
use File::Temp qw( tempdir );
use App::karr::Git;
use App::karr::Task;
use Git::Native::Error;
use Git::Libgit2 qw( GIT_EAUTH );

# Ticket k333, part A: a failed push is classified from what the transport
# said, because the verdict decides whether a second attempt is worth making.
# "Denied" (no credentials, a key the remote does not accept, no write
# permission) is as true a second later as it was the first time; "unreachable"
# (no route, refused, timed out) is the one failure a retry can cure.
#
# The first half feeds the classifier the texts the two transports really
# print -- the CLI git binary and libgit2 -- recorded from real runs and from
# the hosting sites' own wording. The second half runs real pushes against a
# bare repository this user cannot write and checks the verdict
# App::karr::Git::push_failure hands back, on both routes.

sub classify { return App::karr::Git::_classify_push_error( $_[0], $_[1] ) }

# [ text, class, reason-regex, label, context ] -- the context is what
# App::karr::Git::_push_context hands the classifier for a real push: a bare
# "Permission denied" counts as the remote's files only on a line naming the
# remote's path, which the classifier cannot know without it.
my @cases = (
    # --- denied, CLI ---------------------------------------------------
    [ "fatal: could not read Username for 'https://github.com': terminal prompts disabled",
      denied => qr/\Ano credentials for HTTPS\z/, 'https without credentials (the card text)' ],
    [ "fatal: could not read Username for 'http://git.example': terminal prompts disabled",
      denied => qr/\Ano credentials for HTTP\z/, 'http without credentials names HTTP, not HTTPS' ],
    [ "git\@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.\n"
    . "\nPlease make sure you have the correct access rights\nand the repository exists.",
      denied => qr/SSH key/, 'ssh: no key the remote accepts' ],
    [ "ERROR: The key you are authenticating with has been marked as read only.\n"
    . "fatal: Could not read from remote repository.",
      denied => qr/read-only/, 'ssh: a read-only deploy key' ],
    [ "remote: Permission to o/r.git denied to u.\n"
    . "fatal: unable to access 'https://github.com/o/r.git/': The requested URL returned error: 403",
      denied => qr/no write access/, 'https: GitHub permission denied plus 403 (specific rule wins)' ],
    [ "remote: Write access to repository not granted.\n"
    . "fatal: unable to access 'https://github.com/o/r.git/': The requested URL returned error: 403",
      denied => qr/no write access/, 'https: token without write access' ],
    [ "fatal: unable to access 'https://h/o/r.git/': The requested URL returned error: 403",
      denied => qr/403/, 'https: a bare 403' ],
    [ "remote: Invalid username or password.\nfatal: Authentication failed for 'https://h/o/r.git/'",
      denied => qr/authentication failed/, 'https: authentication failed' ],

    # --- denied, libgit2 -----------------------------------------------
    [ 'authentication required but no callback set',
      denied => qr/authentication failed/, 'libgit2: authentication required' ],
    [ 'too many redirects or authentication replays',
      denied => qr/authentication failed/, 'libgit2: authentication replays' ],
    [ 'failed to authenticate SSH session: Unable to send userauth-none request',
      denied => qr/SSH key/, 'libgit2: ssh session' ],

    # --- denied, a local remote this user cannot write -------------------
    [ "error: remote unpack failed: unable to create temporary object directory\n"
    . "error: failed to push some refs to '/srv/o.git'",
      denied => qr/cannot write the remote repository/, 'local remote, git 2.4x quarantine wording' ],
    [ "remote: error: insufficient permission for adding an object to repository database ./objects",
      denied => qr/cannot write the remote repository/, 'local remote, older "insufficient permission"' ],
    [ "failed to create temporary file '/srv/o.git/objects/pack/pack_git2_1': Permission denied",
      denied => qr/cannot write the remote repository/, 'local remote over libgit2',
      { remote_paths => ['/srv/o.git'] } ],

    # --- unreachable -----------------------------------------------------
    [ "fatal: unable to access 'https://nohost.invalid/o/r.git/': Could not resolve host: nohost.invalid",
      unreachable => qr/could not be resolved/, 'name does not resolve' ],
    [ "fatal: unable to access 'https://h/o/r.git/': Failed to connect to h port 443: Connection refused",
      unreachable => qr/refused/, 'connection refused' ],
    [ "fatal: unable to access 'https://h/o/r.git/': Connection timed out after 300001 milliseconds",
      unreachable => qr/timed out/, 'connection timed out' ],
    [ "ssh: connect to host x port 22: Connection refused\n"
    . "fatal: Could not read from remote repository.\n\n"
    . "Please make sure you have the correct access rights\nand the repository exists.",
      unreachable => qr/refused/, 'ssh refused, ending on the generic access-rights sentence' ],
    [ "ssh: Could not resolve hostname nohost.invalid: Name or service not known\n"
    . "fatal: Could not read from remote repository.\n\n"
    . "Please make sure you have the correct access rights\nand the repository exists.",
      unreachable => qr/could not be resolved/, 'ssh name does not resolve, same trailing sentence' ],

    # --- anything else ---------------------------------------------------
    [ 'something nobody has classified',
      other => qr/\Asomething nobody has classified\z/, 'unrelated text is other, with its first line as reason' ],
    [ "fatal: Could not read from remote repository.\n\n"
    . "Please make sure you have the correct access rights\nand the repository exists.",
      other => qr/Could not read from remote repository/,
      'the generic ssh sentence alone proves nothing: other, not denied' ],
);

for my $case (@cases) {
    my ( $text, $class, $reason, $label, $ctx ) = @$case;
    my ( $got, $why ) = classify( $text, $ctx );
    is $got, $class, "$label: class";
    like $why, $reason, "$label: reason";
}

subtest 'denied is told apart from unreachable when both words appear' => sub {
    # The wrong order would turn a refused ssh connection into "denied" (and
    # skip the retry that can cure it), or a 403 into "unreachable".
    my ($c) = classify("ssh: connect to host x port 22: Connection refused\n"
        . 'Please make sure you have the correct access rights');
    is $c, 'unreachable', 'a refused connection is not an access problem';
    ($c) = classify('Permission denied (publickey). Connection closed');
    is $c, 'denied', 'a refused key is not a connection problem';
};

subtest 'Git::Native::Error: is_auth alone gives denied' => sub {
    my $err = Git::Native::Error->new( code => GIT_EAUTH, message => 'something opaque from libgit2' );
    ok $err->is_auth, 'the double really is GIT_EAUTH';
    my ( $class, $reason ) = classify($err);
    is $class,  'denied',              'GIT_EAUTH is denied whatever the message says';
    is $reason, 'authentication failed', 'with the generic authentication reason';

    my $text = Git::Native::Error->new( code => -1, message => 'Connection refused' );
    ( $class ) = classify($text);
    is $class, 'unreachable', 'a generic GIT_ERROR is classified from its text';

    my $text403 = Git::Native::Error->new( code => -1, message => 'unexpected http status code: 403' );
    ( $class, $reason ) = classify($text403);
    is $class, 'other',
        'libgit2 reports 403 as the generic error, body dropped: no auth error beside it, so other';
    like $reason, qr/403 Forbidden.*rate limit/, 'and the reason names the 403 and the rate limit it may be';

    ($class) = classify( Git::Native::Error->new( code => GIT_EAUTH,
        message => 'unexpected http status code: 403' ) );
    is $class, 'denied', 'a native 403 that IS an auth error stays denied (k345)';
};

# ---------------------------------------------------------------------
# Real pushes against a bare repository this user cannot write.
# ---------------------------------------------------------------------
sub task {
    my ( $id, $title ) = @_;
    return App::karr::Task->new(
        id => $id, title => $title, status => 'todo',
        priority => 'high', class => 'standard', body => '',
    );
}

sub board_with_remote {
    my $work = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', '--bare', "$work/origin.git" );
    system("git clone -q '$work/origin.git' '$work/a' 2>/dev/null");
    system( 'git', '-C', "$work/a", 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', "$work/a", 'config', 'user.name',  'agent-a' );
    my $git = App::karr::Git->new( dir => "$work/a" );
    $git->write_ref( 'refs/karr/config', "board:\n  name: demo\n" );
    $git->save_task_ref( task( 1, 'One' ) );
    return ( $work, $git );
}

sub set_writable {
    my ( $dir, $writable ) = @_;
    system( 'chmod', '-R', $writable ? 'u+w' : 'a-w', $dir );
}

subtest 'before any push there is no failure' => sub {
    my ( $work, $git ) = board_with_remote();
    is $git->push_failure, undef, 'push_failure is undef on a fresh object';
};

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 4
        if $> == 0;

    for my $route ( [ cli => 0 ], [ native => 1 ] ) {
        my ( $name, $native_only ) = @$route;
        subtest "a read-only bare origin is denied (route: $name)" => sub {
            require_native_transport() if $native_only;
            local $ENV{KARR_NO_CLI_FALLBACK} = $native_only;
            my ( $work, $git ) = board_with_remote();
            set_writable( "$work/origin.git", 0 );
            my $ok = $git->push;
            set_writable( "$work/origin.git", 1 );

            ok !$ok, 'the push fails';
            my $failure = $git->push_failure;
            ok $failure, 'and says why';
            is $failure->{class},  'denied', 'the verdict is denied, not rejected or stale';
            is $failure->{remote}, 'origin', 'naming the remote';
            like $failure->{reason}, qr/cannot write the remote repository/,
                'with the reason a user can act on';
        };
    }

    subtest 'push_failure is cleared by a later push that lands' => sub {
        local $ENV{KARR_NO_CLI_FALLBACK} = 0;
        my ( $work, $git ) = board_with_remote();
        set_writable( "$work/origin.git", 0 );
        ok !$git->push, 'first push fails against the read-only origin';
        is $git->push_failure && $git->push_failure->{class}, 'denied', 'and is denied';

        set_writable( "$work/origin.git", 1 );
        ok $git->push, 'after the permission is back the push lands';
        is $git->push_failure, undef, 'and the old failure is gone';
    };

    subtest 'push_ref resets it as well' => sub {
        local $ENV{KARR_NO_CLI_FALLBACK} = 0;
        my ( $work, $git ) = board_with_remote();
        set_writable( "$work/origin.git", 0 );
        ok !$git->push, 'board push denied';
        ok $git->push_failure, 'failure recorded';
        set_writable( "$work/origin.git", 1 );

        $git->write_ref( 'refs/karr-x/y', "hi\n" );
        ok $git->push_ref('refs/karr-x/y'), 'a single-ref push lands';
        is $git->push_failure, undef, 'push_ref cleared the failure';
    };
}
}

# =========================================================================
# 338-strip-userinfo.t
# =========================================================================
{
    package K402::T338;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'needs a POSIX shell for the scene setup', 1 unless TestShell::have_sh();

use Test::More;
BEGIN {
    require TestDenied;    # not `use`: its import would skip the whole file
    no strict 'refs';
    *{ __PACKAGE__ . "::$_" } = \&{"TestDenied::$_"} for qw( new_scene run karr_config );
}
use TestHttpStub qw( http_stub closed_port );
use App::karr::Error ();
use App::karr::Git;
use App::karr::CloneState;

# Ticket k333 (review finding R3): a push failure's text is stored in git
# config and printed on every later command, and it carries URLs -- a token in
# an https URL is a secret. The userinfo is taken out of every URL in the text
# (App::karr::Error::strip_userinfo), and it runs to the LAST "@" before the
# host ends: a password typed with a raw "@" in it went only up to the first
# one, so "https://user:p@ss@host/x" came out as "https://ss@host/x".

my @table = (
    [ 'https://user:p@ss@host/x'                          => 'https://host/x',                    'a raw @ in the password' ],
    [ 'https://user:p@ss@host'                            => 'https://host',                      'no path after the host' ],
    [ "fatal: unable to access 'https://tok\@github.com/x/': boom"
                                                          => "fatal: unable to access 'https://github.com/x/': boom", 'in free text' ],
    [ 'push to https://user:pw@host/a and ssh://user:pw@host/b failed'
                                                          => 'push to https://host/a and ssh://host/b failed', 'every URL in a text' ],
    [ 'ssh://git@host:2222/o/r.git'                       => 'ssh://host:2222/o/r.git',           'ssh:// with a port' ],
    [ 'git@github.com:o/r.git'                            => 'git@github.com:o/r.git',            'scp-style is an address, kept' ],
    [ "failed to push some refs to 'git\@github.com:o/r.git'"
                                                          => "failed to push some refs to 'git\@github.com:o/r.git'", 'scp-style in free text, kept' ],
    [ 'https://host/~user@x/repo'                         => 'https://host/~user@x/repo',         'an @ in the path is not userinfo' ],
    [ 'mail a@b.c about https://h/x'                      => 'mail a@b.c about https://h/x',      'an address in the text is not touched' ],
    [ 'http://cr@t@127.0.0.1:18429/o/r.git/'              => 'http://127.0.0.1:18429/o/r.git/',   'port and trailing slash' ],
    [ 'no url here'                                       => 'no url here',                       'text without a URL' ],
);
for my $t (@table) {
    my ( $in, $out, $label ) = @$t;
    is App::karr::Error::strip_userinfo($in), $out, "strip_userinfo: $label";
    is App::karr::Git::without_userinfo($in), $out, "without_userinfo: $label (same cleanup)";
}
is App::karr::Error::strip_userinfo(undef), undef, 'strip_userinfo: undef stays undef';
is App::karr::Git::without_userinfo(undef), undef, 'without_userinfo: undef stays undef';
is( App::karr::Git->without_userinfo('https://u:p@ss@h/x'), 'https://h/x', 'without_userinfo is callable as a class method' );

# --- a libcurl that splits the authority at the FIRST "@" (k356) ----------
# Debian stretch's curl reports the part of the password after its raw "@" as
# the host: not in URL form, so the "scheme://" rule cannot see it.
my @curl = (
    [ "fatal: unable to access 'http://127.0.0.1:42855/o/r.git/': Could not resolve host: x\@127.0.0.1"
        => "fatal: unable to access 'http://127.0.0.1:42855/o/r.git/': Could not resolve host: 127.0.0.1", 'Could not resolve host' ],
    [ "fatal: unable to access 'http://h/r.git/': Couldn't resolve host 'x\@p\@127.0.0.1'"
        => "fatal: unable to access 'http://h/r.git/': Couldn't resolve host '127.0.0.1'", "Couldn't resolve host, quoted, two @" ],
    [ "fatal: unable to access 'http://h/r.git/': Failed to connect to x\@127.0.0.1 port 9: Connection refused"
        => "fatal: unable to access 'http://h/r.git/': Failed to connect to 127.0.0.1 port 9: Connection refused", 'Failed to connect to' ],
    [ 'Could not resolve host: example.org'
        => 'Could not resolve host: example.org', 'a host without userinfo is untouched' ],
);
for my $t (@curl) {
    my ( $in, $out, $label ) = @$t;
    is App::karr::Error::strip_userinfo($in), $out, "strip_userinfo, curl host line: $label";
    # the pull/fetch path: what a failed fetch printed is handed out via last_error
    my $g = App::karr::Git->new( dir => '.' );
    $g->{_last_error} = $in;
    is $g->last_error, $out, "last_error (pull/fetch), curl host line: $label";
}

# --- the board's own clone state -----------------------------------------
subtest 'CloneState stores a reason stripped, and prints a raw one stripped' => sub {
    my $s = new_scene( seed => 1 );
    my $git = App::karr::Git->new( dir => $s->{clone} );

    # Through CloneState: what lands in git config.
    my $state = App::karr::CloneState->for_git( $git, remote => 'origin' );
    $state->note_push_failure( { class => 'other', remote => 'origin',
        reason => "fatal: unable to access 'https://user:SECRET-TOKEN\@host/x/': boom" } );
    my $c = karr_config($s);
    unlike $c->{'karr.lastpushreason'}, qr/SECRET-TOKEN/, 'karr.lastPushReason stored without the token';
    like $c->{'karr.lastpushreason'}, qr{'https://host/x/'}, 'but with the rest of the URL';

    $state->learn_denied( { class => 'denied', remote => 'origin',
        reason => "denied for 'https://u:SECRET-TOKEN\@h/x'" } );
    $c = karr_config($s);
    unlike $c->{'karr.readonlyreason'}, qr/SECRET-TOKEN/, 'karr.readonlyReason stored without the token';
    unlike join( "\n", values %$c ), qr/SECRET-TOKEN/, 'and no karr.* key holds it';
};

subtest 'values written raw into git config (before this cleanup) print stripped' => sub {
    my $s = new_scene( seed => 1 );
    my $cfg = sub { system( 'git', '-C', $s->{clone}, 'config', @_ ) };

    # A reason on the lasting warning: an unpublished card plus a failed push.
    is run( $s, 'create', 'older', '--local-only' )->{exit}, 0, 'an unpublished card (precondition)';
    $cfg->( 'karr.lastPushFailure', 'other' );
    $cfg->( 'karr.lastPushReason',  "fatal: unable to access 'https://SECRET-TOKEN\@github.com/x/': boom" );
    $cfg->( 'karr.lastPushAt',      '2026-01-01T00:00:00Z' );
    my $r = run( $s, 'list' );
    is $r->{exit}, 0, 'list works';
    like $r->{stderr}, qr/Last push: failed: fatal: unable to access 'https:\/\/github\.com\/x\/': boom/,
        'the warning line carries the reason, without the userinfo';
    unlike $r->{stderr} . $r->{stdout}, qr/SECRET-TOKEN/, 'the token is nowhere';

    # The refusal of a write in a clone read-only after a denial.
    $cfg->( '--unset', $_ ) for qw( karr.lastPushFailure karr.lastPushReason karr.lastPushAt );
    $cfg->( 'karr.readonly',        'denied' );
    $cfg->( 'karr.readonlyPushUrl', $s->{origin} );
    $cfg->( 'karr.readonlyReason',  "denied for 'https://u:SECRET-TOKEN\@h/x'" );
    $cfg->( 'karr.readonlySince',   '2026-01-01T00:00:00Z' );
    $r = run( $s, 'create', 'refused' );
    is $r->{exit}, 1, 'a write is refused';
    like $r->{stderr}, qr/was denied on 2026-01-01T00:00:00Z \(denied for 'https:\/\/h\/x'\)/, 'the refusal states the reason without the userinfo';
    unlike $r->{stderr}, qr/SECRET-TOKEN/, 'the token is nowhere';
};

subtest 'push_url of a remote whose password holds a raw @ is clean' => sub {
    my $s = new_scene( seed => 1 );
    system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', 'http://tok:se@cr@t@127.0.0.1:18429/o/r.git' );
    my $git = App::karr::Git->new( dir => $s->{clone} );
    is $git->push_url, 'http://127.0.0.1:18429/o/r.git', 'no userinfo at all, not "cr@t@..."';
};

# --- end to end: a secret in the remote URL never surfaces ----------------
sub secret_free {
    my ( $s, $r, $label ) = @_;
    my $cfg = `git -C '$s->{clone}' config --local --get-regexp '^karr\\.'`;
    unlike $r->{stdout}, qr/SECRET-TOKEN/, "$label: not on stdout";
    unlike $r->{stderr}, qr/SECRET-TOKEN/, "$label: not on stderr";
    unlike $cfg, qr/SECRET-TOKEN/, "$label: not in the karr.* git config";
    my $l = run( $s, 'list' );
    unlike $l->{stdout} . $l->{stderr}, qr/SECRET-TOKEN/, "$label: not in what a following karr list prints";
}

subtest 'unreachable remote with a secret in the URL' => sub {
    my $port = closed_port();
    plan skip_all => 'no free local port' unless $port;
    my $s = new_scene( seed => 1 );
    system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', "http://user:SECRET-TOKEN\@127.0.0.1:$port/x.git" );
    my $r = run( $s, 'create', 'probe' );
    is $r->{exit}, 1, 'the create fails (exit 1)';
    secret_free( $s, $r, 'unreachable' );
};

subtest 'remote answering 500 with the secret in the URL (class other)' => sub {
    my $port = http_stub( 500, 'boom' );
    plan skip_all => 'could not start a local HTTP stand-in' unless $port;
    my $s = new_scene( seed => 1 );
    system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', "http://SECRET-TOKEN\@127.0.0.1:$port/o/r.git" );
    my $r = run( $s, 'create', 'probe' );
    is $r->{exit}, 1, 'the create fails (exit 1)';
    secret_free( $s, $r, 'other' );
};

subtest 'password with a raw @ against the stand-in' => sub {
    my $port = http_stub( 500, 'boom' );
    plan skip_all => 'could not start a local HTTP stand-in' unless $port;
    my $s = new_scene( seed => 1 );
    system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', "http://user:SECRET-TOKEN\@x\@127.0.0.1:$port/o/r.git" );
    my $r = run( $s, 'create', 'probe' );
    is $r->{exit}, 1, 'the create fails (exit 1)';
    secret_free( $s, $r, 'raw @' );
    unlike $r->{stderr}, qr/\@x\@|x\@127/, 'and no tail of the password either';
};
}
}

# =========================================================================
# 339-strip-userinfo-pull.t
# =========================================================================
{
    package K402::T339;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'needs a POSIX shell for the scene setup', 1 unless TestShell::have_sh();

use Test::More;
use TestClosures qw( require_native_transport );
BEGIN {
    require TestDenied;    # not `use`: its import would skip the whole file
    no strict 'refs';
    *{ __PACKAGE__ . "::$_" } = \&{"TestDenied::$_"} for qw( new_scene run );
}
use TestHttpStub qw( http_stub closed_port );

# Ticket k342 (follow-up to k333, its R3 block above): a secret in the FETCH URL
# (git remote set-url origin, not --push) must reach no output and no karr.*
# git config through the pull path either -- the native fetch's last_error and
# the git CLI fallback's "git fetch (CLI fallback) failed: ..." both end up in
# "git pull failed: ..." on stderr.
#
# TestDenied's runner captures at descriptor level, so the git CLI child's
# stderr is really captured and the CLI-route checks are not vacuous.

# native: the CLI fallback is switched off; cli: the default route.
my %route = (
    native => sub { local $ENV{KARR_NO_CLI_FALLBACK} = 1; $_[0]->() },
    cli    => sub { local $ENV{KARR_NO_CLI_FALLBACK}; delete $ENV{KARR_NO_CLI_FALLBACK}; $_[0]->() },
);

my @commands = (
    [ 'sync',        ['sync'] ],
    [ 'sync --pull', [ 'sync', '--pull' ] ],
    [ 'create',      [ 'create', 'probe' ] ],
);

sub check {
    my ( $s, $r, $label, $cmd, $route ) = @_;
    my $cfg = `git -C '$s->{clone}' config --local --get-regexp '^karr\\.'`;
    # "karr list" is silent about a failed pull today (exit 0, empty stderr):
    # nothing to assert positively there, only that nothing leaks.
    unless ( $cmd eq 'list' ) {
        like $r->{stderr}, qr/pull failed/i, "$label: the pull failure is reported on stderr";
        # The native (libgit2) error text carries no URL, so the host is named
        # on the CLI route only.
        like $r->{stderr}, qr/127\.0\.0\.1/, "$label: and names the host" if $route eq 'cli';
    }
    unlike $r->{stdout}, qr/SECRET-TOKEN/, "$label: token not on stdout";
    unlike $r->{stderr}, qr/SECRET-TOKEN/, "$label: token not on stderr";
    unlike $r->{stderr}, qr/\@x\@|x\@127/, "$label: no tail of the password on stderr";
    unlike $cfg, qr/SECRET-TOKEN/, "$label: token not in the karr.* git config";
}

my %kinds = (
    'plain userinfo, http 500' => sub { my $p = http_stub( 500, 'boom' ); $p ? "http://user:SECRET-TOKEN\@127.0.0.1:$p/o/r.git" : undef },
    unreachable => sub { my $p = closed_port();            $p ? "http://user:SECRET-TOKEN\@x\@127.0.0.1:$p/o/r.git" : undef },
    'http 500'  => sub { my $p = http_stub( 500, 'boom' ); $p ? "http://user:SECRET-TOKEN\@x\@127.0.0.1:$p/o/r.git" : undef },
);

# One scene for every row (k402): a pull that fails writes nothing, so the rows
# cannot affect each other; each only points `url` somewhere else.
my $shared = new_scene( seed => 1 );

sub row {
    my ( $kind, $rname, $cmd, $argv ) = @_;
    subtest "$kind, $rname route, karr $cmd" => sub {
        require_native_transport() if $rname eq 'native';
        my $url = $kinds{$kind}->();
        plan skip_all => 'no local port / stand-in' unless $url;
        system( 'git', '-C', $shared->{clone}, 'remote', 'set-url', 'origin', $url ) == 0 or die 'set-url';
        my $r;
        $route{$rname}->( sub { $r = run( $shared, @$argv ) } );
        diag "exit=$r->{exit} stderr=$r->{stderr}" if $ENV{KARR_T_VERBOSE};
        check( $shared, $r, "$kind/$rname/$cmd", $cmd, $rname );
    };
}

for my $kind ( sort keys %kinds ) {
    for my $rname ( sort keys %route ) {
        row( $kind, $rname, @$_ ) for @commands;
    }
}

# Reads never pull, so `list` cannot fail through the pull path: one row that it
# stays silent about a bad URL.
row( 'unreachable', 'cli', 'list', ['list'] );
}
}

# =========================================================================
# 340-native-403-not-denied.t
# =========================================================================
{
    package K402::T340;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'needs a POSIX shell for the scene setup', 1 unless TestShell::have_sh();

use Test::More;
use TestClosures qw( require_native_transport );
BEGIN {
    require TestDenied;    # not `use`: its import would skip the whole file
    no strict 'refs';
    *{ __PACKAGE__ . "::$_" } = \&{"TestDenied::$_"} for qw( new_scene run karr_config );
}
use TestHttpStub qw( http_stub );

# Ticket k345: on the native-only route (KARR_NO_CLI_FALLBACK=1) libgit2 drops
# the HTTP body and reports a 403 only as "unexpected http status code: 403".
# A rate-limit 403 cannot be told from a write denial there, and k333 keeps
# every ambiguous case out of "denied" (which makes the clone read-only): a
# bare native 403, with no auth error beside it, is `other`.
#
# What stays denied (a plain CLI 403, a native error that IS an auth error) is
# pinned at the classifier, with the k333 and R2 tables.

# libgit2 drops the body, so karr sees the same input whatever it says; the
# rate-limit one is the case that must not read as a denial.
for my $body ('You have exceeded a secondary rate limit.') {
    subtest "native-only push answered 403 ($body): not a denial" => sub {
        require_native_transport();
        my $port = http_stub( 403, $body );
        plan skip_all => 'could not start a local HTTP stand-in' unless $port;
        my $s = new_scene( seed => 1 );
        system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', "http://127.0.0.1:$port/o/r.git" );
        local $ENV{KARR_NO_CLI_FALLBACK} = 1;

        my $r = run( $s, 'create', 'probe' );
        diag "exit=$r->{exit} stderr=$r->{stderr}";
        is $r->{exit}, 1, 'exit 1, as any other failed push';
        unlike $r->{stderr}, qr/was denied|read-only for the board|cannot write the board/,
            'not reported as a denial';
        like $r->{stderr}, qr/403/, 'the message tells the user the remote answered 403';

        my $c = karr_config($s);
        ok !exists $c->{'karr.readonly'}, 'git config has no karr.readonly';
        is $c->{'karr.lastpushfailure'}, 'other', 'the last push failure is recorded as other';

        my $ro = run( $s, 'readonly' );
        diag "readonly: $ro->{stdout}$ro->{stderr}";
        like $ro->{stdout}, qr/^Read-only: off\b/m,
            'karr readonly shows the clone is not read-only';

        my $next = run( $s, 'create', 'second' );
        diag "second: exit=$next->{exit} stderr=$next->{stderr}";
        unlike $next->{stderr}, qr/read-only|cannot write the board|was refused/,
            'a following writing command is not refused at the read-only door';
    };
}
}
}

done_testing;
