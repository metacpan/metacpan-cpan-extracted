#!/usr/bin/perl

# Only allowlisted magic reaches a clone: caches, internal pointers and
# interpreter state (collxfrm, rhash, symtab, %^H, %{^HOOK}) are dropped.
# Crash-prone cases run in a child perl so a crash fails the test.

use strict;
use warnings;
use Test::More;
use Config;
use POSIX ();
use B;
use Clone qw(clone);

my @inc = map { "-I$_" } grep { !ref } @INC;

sub magic_types {
    my ($ref) = @_;
    my $obj = B::svref_2object($ref);
    return '' unless $obj->isa('B::PVMG');
    my $types = '';
    for (my $mg = $obj->MAGIC; $mg; $mg = $mg->MOREMAGIC) {
        $types .= $mg->TYPE;
    }
    return $types;
}

# Runs $code in a child perl with Clone loaded; returns (exit status,
# output).  Any warning in the child is printed as "WARN: ...".
sub run_child {
    my ($code) = @_;
    my $prog = 'use strict; use warnings; use Clone qw(clone);'
             . ' $SIG{__WARN__} = sub { print "WARN: $_[0]" };'
             . $code;
    my $pid = open(my $fh, '-|');
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        exec($^X, @inc, '-e', $prog) or POSIX::_exit(99);
    }
    local $/;
    my $out = <$fh>;
    close $fh;
    return ($?, defined $out ? $out : '');
}

# collxfrm ('o'): the locale collation cache is not copied.
SKIP: {
    my $ok = eval {
        require POSIX;
        for my $l (qw(en_US.UTF-8 en_US.utf8 C.UTF-8 en_GB.UTF-8)) {
            last if POSIX::setlocale(POSIX::LC_COLLATE(), $l);
        }
        1;
    };
    skip 'no POSIX locale support', 3 unless $ok;

    my @s = map { "x$_" } 1 .. 20;
    my @first = do { use locale; sort @s };
    skip 'no collation cache under this locale', 3
        unless magic_types(\$s[0]) =~ /o/;

    my $c = clone(\@s);
    unlike(magic_types(\$c->[0]), qr/o/, 'collxfrm: clone element carries no cache');
    my @again = do { use locale; sort @$c };
    is_deeply(\@again, \@first, 'collxfrm: clone sorts like the original');
    is_deeply($c, \@s, 'collxfrm: clone holds the same strings');
}

SKIP: {
    skip 'no fork on this platform', 6 unless $Config{d_fork};

    # rhash ('%'): fields objects and restricted hashes with placeholders.
    my ($st, $out) = run_child(q{
        use Hash::Util qw(lock_keys);
        eval q{ package P; use fields qw(a b c d e);
                sub new { my $s = fields::new(shift); $s->{a} = 1; $s } 1 }
            or die $@;
        my $o = P->new;
        my $c = clone($o);
        print "fields keys=", (scalar(keys %$c) == scalar(keys %$o) ? 'same' : 'differ'), "\n";
        my %h = (a => 1, b => 2, c => 3);
        lock_keys(%h);
        delete @h{qw(a b)};
        my $hc = clone(\%h);
        print "restricted keys=", scalar(keys %$hc), "\n";
        lock_keys(%$hc);
        lock_keys(%$c);
        print "locked\n";
    });
    is($st, 0, 'rhash: clones of fields and restricted hashes exit cleanly');
    like($out, qr/^fields keys=same\nrestricted keys=1\nlocked$/m,
         'rhash: key counts are right and lock_keys works on the clones')
        or diag $out;

    # symtab (':'): a stash with m?? ops; reset in the clone's package.
    ($st, $out) = run_child(q{
        use B;
        eval q{ package Foo; sub f { return "a" =~ m?a? ? 1 : 0 }
                sub new { bless {}, shift } 1 } or die $@;
        my $c = clone(\%Foo::);
        my $o = B::svref_2object($c);
        my $t = '';
        for (my $mg = $o->MAGIC; $mg; $mg = $mg->MOREMAGIC) { $t .= $mg->TYPE }
        print "stash magic=[$t]\n";
        { no strict 'refs'; *{"Bar::"} = $c; }
        { no warnings; undef &Foo::f; delete $Foo::{f}; }
        my @spray = map { [ $_ x 50 ] } 1 .. 2000;
        eval q{ package Bar; reset; 1 } or die $@;
        print "survived\n";
    });
    is($st, 0, 'symtab: reset in a cloned stash exits cleanly');
    like($out, qr/^stash magic=\[\]\nsurvived$/m, 'symtab: cloned stash carries no symtab magic')
        or diag $out;

    # %{^HOOK} ('Z'/'z'), perl 5.38+: a hook stored in the clone never runs.
  SKIP: {
        skip '%{^HOOK} needs perl 5.38', 2 if $] < 5.038;
        ($st, $out) = run_child(q{
            my $c = clone(\%{^HOOK});
            $c->{require__before} = sub { print "HOOK FIRED\n"; return };
            delete $INC{'Text/Abbrev.pm'};
            require Text::Abbrev;
            print "required\n";
        });
        is($st, 0, '%{^HOOK} clone: exits cleanly');
        unlike($out, qr/HOOK FIRED/, '%{^HOOK} clone: a hook stored in the clone does not run')
            or diag $out;
    }
}

# %^H ('H'/'h'): a store in a clone during compilation changes no hint.
SKIP: {
    skip 'caller() hints hash needs perl 5.10', 2 if $] < 5.010;
    skip 'no fork on this platform', 2 unless $Config{d_fork};
    my ($st, $out) = run_child(q{
        BEGIN { $^H{clone_t_pragma} = 'orig'; }
        BEGIN { my $h = clone(\%^H); $h->{clone_t_pragma} = 'via-clone'; $h->{clone_t_other} = 1; }
        sub hints { (caller(0))[10] }
        my $hh = hints();
        print "pragma=$hh->{clone_t_pragma} other=", (exists $hh->{clone_t_other} ? 'leaked' : 'none'), "\n";
    });
    is($st, 0, '%^H clone: exits cleanly');
    like($out, qr/^pragma=orig other=none$/m, '%^H clone: a store does not reach the compile hints')
        or diag $out;
}

# @ISA ('I'/'i'): the clone is a plain array.
{
    no strict 'refs';
    @{"Clone::T::Kid::ISA"} = ('Clone::T::Base');
    my $c = clone(\@{"Clone::T::Kid::ISA"});
    is(magic_types($c), '', '@ISA clone carries no isa magic');
    is_deeply($c, ['Clone::T::Base'], '@ISA clone holds the parents');
}

# Allowed types still reach the clone.
{
    my $v = v1.2.3;
    my $cv = clone(\$v);
    like(magic_types($cv), qr/V/, 'vstring magic is kept');
    is(sprintf('%vd', $$cv), '1.2.3', 'vstring value is kept');

    my $s = "x\x{e9}\x{2603}y";
    $s =~ /\x{2603}/g;
    my $cs = clone(\$s);
    is(pos($$cs), pos($s), 'pos() of a UTF-8 string is kept in characters');

    my $z = "abc";
    $z =~ /x*/g;
    my $cz = clone(\$z);
    my $next_orig  = ($z   =~ /x*/g) ? pos($z)   : -1;
    my $next_clone = ($$cz =~ /x*/g) ? pos($$cz) : -1;
    is($next_clone, $next_orig, 'pos() after a zero-length match: the clone moves on like the original');

    my $q = clone(qr/a(b)c/i);
    ok("xABCx" =~ $q && $1 eq 'B', 'qr clone still matches');
}

# Taint ('t'): a tainted value stays tainted in the clone (child perl -T).
SKIP: {
    skip 'no fork on this platform', 2 unless $Config{d_fork};
    skip 'perl built without taint support', 2
        if exists $Config{taint_support} && !$Config{taint_support};

    my $code = q{
        use strict; use warnings; use Clone qw(clone);
        use Scalar::Util qw(tainted);
        my $t = $ARGV[0];
        my $c = clone({ h => $t, l => [ $t, "x" ], s => \$t });
        print "src=", (tainted($t) ? 1 : 0),
              " hash=", (tainted($c->{h}) ? 1 : 0),
              " list=", (tainted($c->{l}[0]) ? 1 : 0),
              " clean=", (tainted($c->{l}[1]) ? 1 : 0),
              " scalar=", (tainted(${ $c->{s} }) ? 1 : 0),
              " leaf=", (tainted(clone($t)) ? 1 : 0), "\n";
    };
    my $pid = open(my $fh, '-|');
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        open(STDERR, '>&', \*STDOUT);
        exec($^X, '-T', @inc, '-e', $code, 'from-argv') or POSIX::_exit(99);
    }
    my $out = do { local $/; <$fh> };
    close $fh;
    is($?, 0, 'taint: child perl -T exits cleanly') or diag $out;
    like($out, qr/^src=1 hash=1 list=1 clean=0 scalar=1 leaf=1$/m,
         'taint: cloned values stay tainted') or diag $out;
}

done_testing;
