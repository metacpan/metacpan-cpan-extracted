#!/usr/bin/perl

# Keys of a hash cloned by iterating it through its tie -- a
# threads::shared hash at any depth, or a tied hash past MAX_DEPTH --
# keep their bytes and their UTF-8 state, and find their own values.

use strict;
use warnings;

# threads must be loaded before Test::More.  Only the shared half needs
# them, so their absence skips that half alone.
my $has_shared;
BEGIN {
    $has_shared = eval {
        require Config;
        die "no ithreads\n" unless $Config::Config{useithreads};
        require threads;
        threads->import;
        require threads::shared;
        threads::shared->import;
        1;
    };
}

use Test::More tests => 11;
use Tie::Hash;
use Clone qw(clone);

# Platform-adaptive depth, as in t/34-element-store-parity.t: enough
# nesting levels to reach the iterative path on every platform.
my $is_limited = ($^O eq 'MSWin32' || $^O eq 'cygwin');
my $DEPTH      = $is_limited ? 1200 : 2200;

# ASCII, a key ending in a byte that is not valid UTF-8, Latin-1 bytes,
# bytes that happen to form valid UTF-8, and a genuine UTF-8 key.
my @keys = ("abc", "user:mallory\xff", "caf\xe9", "jos\xc3\xa9", "\x{263a}");

# Each key with its UTF-8 flag, sorted, so a key that changed its
# encoding no longer compares equal.
sub key_states {
    my ($h) = @_;
    return [ sort map { (utf8::is_utf8($_) ? 'U:' : 'B:') . $_ } keys %$h ];
}

sub check {
    my ($copy, $src, $name) = @_;

    is_deeply(key_states($copy), key_states($src),
        "$name: same keys, same UTF-8 state");
    is(scalar(grep { !utf8::valid($_) } keys %$copy), 0,
        "$name: no malformed key");
    my ($ff) = grep { /mallory/ } keys %$copy;
    ok(defined $ff && !utf8::is_utf8($ff) && $ff eq "user:mallory\xff",
        "$name: byte key ending in \\xff stays bytes");
    ok(utf8::is_utf8((grep { /\x{263a}/ } keys %$copy)[0] || ''),
        "$name: UTF-8 key stays UTF-8");
    is(join(',', map { defined $copy->{$_} ? $copy->{$_} : 'undef' } @keys),
        join(',', 0 .. $#keys), "$name: every key finds its own value");
}

# --- tied hash past MAX_DEPTH ---
# Below the limit the tie itself is cloned; past it the hash is read
# through the tie.
{
    tie my %tied, 'Tie::StdHash';
    @tied{@keys} = 0 .. $#keys;

    my $deep = \%tied;
    $deep = [$deep] for 1 .. $DEPTH;
    my $copy = clone($deep);
    $copy = $copy->[0] for 1 .. $DEPTH;

    check($copy, \%tied, 'tied hash past MAX_DEPTH');
}

# --- threads::shared hash ---
SKIP: {
    skip 'perl without ithreads or threads::shared', 5 unless $has_shared;

    # share() at run time, not a ":shared" attribute, so that this file
    # still compiles on a perl without threads.
    my %shared;
    &threads::shared::share(\%shared);
    @shared{@keys} = 0 .. $#keys;

    check(clone(\%shared), \%shared, 'threads::shared hash');
}

# --- a FETCH that rewrites its key argument ---
# The key is read after the value is cloned, so the stored key matches
# the rewritten key SV, bytes and flag together.
{
    package RewriteKeyHash;
    our @ISA = ('Tie::StdHash');
    sub FETCH { my $v = $_[0]->SUPER::FETCH($_[1]); $_[1] = "\x{263a}" x 4096; $v }
}
{
    tie my %rw, 'RewriteKeyHash';
    @rw{"k1", "k2\xff"} = (1, 2);

    my $deep = \%rw;
    $deep = [$deep] for 1 .. $DEPTH;
    my $copy = clone($deep);
    $copy = $copy->[0] for 1 .. $DEPTH;

    is(scalar(grep { !utf8::valid($_) } keys %$copy), 0,
        'FETCH rewriting its key: no malformed key');
}
