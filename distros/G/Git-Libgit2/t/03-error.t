#!/usr/bin/env perl
use Test2::V0;
use Git::Libgit2 qw(
  init_lib
  GIT_OK GIT_ERROR GIT_ENOTFOUND GIT_EEXISTS GIT_EAUTH GIT_ECERTIFICATE
  GIT_ENONFASTFORWARD GIT_EINVALIDSPEC GIT_TIMEOUT
  GIT_EUNCHANGED GIT_ENOTSUPPORTED GIT_EREADONLY check_rc
);
use File::Temp ();
use Git::Libgit2::FFI ();

# Pin libgit2 away from the user's gitconfig — exact bug Git::Raw shipped.
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{GIT_CONFIG_SYSTEM} = '/dev/null';

# git_error_code constants carry their canonical libgit2 values.
is GIT_OK,              0,   'GIT_OK';
is GIT_ERROR,          -1,  'GIT_ERROR';
is GIT_ENOTFOUND,      -3,  'GIT_ENOTFOUND';
is GIT_EEXISTS,        -4,  'GIT_EEXISTS';
is GIT_ENONFASTFORWARD,-11, 'GIT_ENONFASTFORWARD';
is GIT_EINVALIDSPEC,   -12, 'GIT_EINVALIDSPEC';
is GIT_EAUTH,          -16, 'GIT_EAUTH';
is GIT_ECERTIFICATE,   -17, 'GIT_ECERTIFICATE';
is GIT_TIMEOUT,        -37, 'GIT_TIMEOUT';
is GIT_EUNCHANGED,     -38, 'GIT_EUNCHANGED';
is GIT_ENOTSUPPORTED,  -39, 'GIT_ENOTSUPPORTED';
is GIT_EREADONLY,      -40, 'GIT_EREADONLY';

# Git::Libgit2::Error->last decodes a real error's klass (no longer hardwired
# to 0). Opening a non-existent repo yields GIT_ENOTFOUND with a non-zero
# class (GIT_ERROR_OS).
init_lib();
my $rc = Git::Libgit2::FFI::git_repository_open( \my $repo, '/nonexistent/xyz/.git' );
my $err = Git::Libgit2::Error->last($rc);
is $err->code, GIT_ENOTFOUND, 'open of a missing repo reports GIT_ENOTFOUND';
ok $err->klass != 0, 'klass is decoded to a non-zero category (got ' . $err->klass . ')';
ok length $err->message, 'message is populated';

# The class sits behind the message pointer, so its offset is sizeof(void*):
# a hardcoded 8 reads padding on a 32-bit perl. A missing ref is a known
# GIT_ERROR_REFERENCE (4) failure.
{
  my $path = File::Temp::tempdir( CLEANUP => 1 );
  check_rc( Git::Libgit2::FFI::git_repository_init( \my $r, $path, 0 ) );
  my $rrc = Git::Libgit2::FFI::git_reference_lookup( \my $ref, $r, 'refs/heads/nope' );
  my $e = Git::Libgit2::Error->last($rrc);
  is $e->code,  GIT_ENOTFOUND, 'lookup of a missing ref reports GIT_ENOTFOUND';
  is $e->klass, 4,             'and its class is GIT_ERROR_REFERENCE';
  Git::Libgit2::FFI::git_repository_free($r);
}

done_testing;
