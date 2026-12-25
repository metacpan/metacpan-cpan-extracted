#!/usr/bin/env perl
require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp 'tempdir';
use Test::More;
use Stats::LikeR qw(:all);

# next, last, redo and goto out of a sub that LikeR.xs calls.
#
# Up to 0.3507 perl looked for the loop past the C function running the sub,
# found the caller's (or one of the module's own) and unwound to it, leaving
# that C function to go on with what had just been freed.  filter(), csort(),
# agg() and the rest crashed, or went on with a corrupt stack.  Each sub now
# runs on a context stack of its own (call_user_sv() in LikeR.xs), as perl runs
# a sort block or a tied method, and perl refuses in the words it uses there.
#
# assign() has its own cases in t/assign.edges.t.  None of this has an R or
# Python counterpart; the expected messages are perl's.

BEGIN {
	if (eval { require Test::LeakTrace; 1 }) {
		Test::LeakTrace->import('no_leaks_ok');
	} else {
		*no_leaks_ok = sub (&;$) { SKIP: { skip 'Test::LeakTrace not installed', 1 } };
	}
}
{ package TiedOut; sub TIEHANDLE { return bless { sub => $_[1] }, $_[0] } sub PRINT { return $_[0]{sub}->() } }
{ package Dies; sub new { return bless { why => $_[1] }, $_[0] } }

my $dir = tempdir(CLEANUP => 1);
my $csv = "$dir/t.csv";
open my $fh, '>:raw', $csv or die "cannot write $csv: $!";
print {$fh} "a,b\n1,x\n2,y\n3,z\n";
close $fh or die "cannot write $csv: $!";
my $xlsx = "$dir/t.xlsx";
my $have_xlsx = eval { write_table([ [qw(a b)], [1, 'x'], [2, 'y'], [3, 'z'] ], $xlsx, quiet => 1); -s $xlsx };

my $aoh = [ { a => 3, g => 'p' }, { a => 1, g => 'q' }, { a => 2, g => 'p' } ];
my $hoa = { a => [3, 1, 2], g => [qw(p q p)] };
my $hoh = { r1 => { a => 3, g => 'p' }, r2 => { a => 1, g => 'q' }, r3 => { a => 2, g => 'p' } };
my $aoa = [ [3, 'p'], [1, 'q'], [2, 'p'] ];
my $num = { x => [1, 2, 3], y => [2, 4, 7] };

# name => a call that runs its argument as the callback, and what a well-behaved
# callback returns to it
my %call = (
	'filter AoH'            => [ sub { filter($aoh, $_[0]) }, 1 ],
	'filter AoH to HoA'     => [ sub { filter($aoh, $_[0], output_type => 'hoa') }, 1 ],
	'filter HoA'            => [ sub { filter($hoa, $_[0]) }, 1 ],
	'filter HoA to AoH'     => [ sub { filter($hoa, $_[0], output_type => 'aoh') }, 1 ],
	'filter HoH'            => [ sub { filter($hoh, $_[0]) }, 1 ],
	'filter HoH to AoH'     => [ sub { filter($hoh, $_[0], output_type => 'aoh') }, 1 ],
	'filter AoA'            => [ sub { filter($aoa, $_[0]) }, 1 ],
	'csort AoH'             => [ sub { csort($aoh, $_[0]) }, 0 ],
	'csort HoA'             => [ sub { csort($hoa, $_[0]) }, 0 ],
	'csort AoA'             => [ sub { csort($aoa, $_[0]) }, 0 ],
	'agg'                   => [ sub { agg($aoh, by => 'g', agg => { a => $_[0] }) }, 1 ],
	'pivot_table'           => [ sub { pivot_table($aoh, columns => 'g', values => 'a', aggfunc => $_[0]) }, 1 ],
	'cfilter'               => [ sub { cfilter($num, keep => $_[0]) }, 1 ],
	'cfilter, against'      => [ sub { cfilter($num, keep => $_[0], against => 'x') }, 1 ],
	'col2col'               => [ sub { col2col($num, $_[0], undef, skip_errors => 0) }, 1 ],
	'group_by AoH'          => [ sub { group_by($aoh, 'a', 'g', { a => $_[0] }) }, 1 ],
	'group_by HoA'          => [ sub { group_by($hoa, 'a', 'g', { a => $_[0] }) }, 1 ],
	'group_by HoH'          => [ sub { group_by($hoh, 'a', 'g', { a => $_[0] }) }, 1 ],
	'read_table filter'     => [ sub { read_table($csv, filter => { a => $_[0] }) }, 1 ],
	'read_table skiprows'   => [ sub { read_table($csv, skiprows => $_[0]) }, 0 ],
	'view to a tied handle' => [ sub { tie local *OUT, 'TiedOut', $_[0]; view($aoh, to => \*OUT) }, 1 ],
	'summary to a tied handle' => [ sub { tie local *OUT, 'TiedOut', $_[0]; summary($num, to => \*OUT) }, 1 ],
);
if ($have_xlsx) {
	$call{'read_table filter, .xlsx'}   = [ sub { read_table($xlsx, filter => { a => $_[0] }) }, 1 ];
	$call{'read_table skiprows, .xlsx'} = [ sub { read_table($xlsx, skiprows => $_[0]) }, 0 ];
}

no warnings qw(exiting once); # once: $a and $b, on a perl before 5.18
my @only = @ARGV ? grep { $_ eq "@ARGV" } keys %call : sort keys %call; # one name: that case alone
for my $name (@only) {
	my ($run, $value) = @{ $call{$name} };
	my $good = eval { $run->(sub { $value }) };
	ok(ref $good || !$@, "$name: runs") or diag $@;
	my $ran = 0;
	my %leave = (
		next => [ sub { $ran++; next }, qr/^Can't "next" outside a loop block at \Q$0\E line / ],
		last => [ sub { $ran++; last }, qr/^Can't "last" outside a loop block at \Q$0\E line / ],
		redo => [ sub { $ran++; redo }, qr/^Can't "redo" outside a loop block at \Q$0\E line / ],
		'next LABEL' => [ sub { $ran++; next OUTER }, qr/^Label not found for "next OUTER" at \Q$0\E line / ],
		# not on the first call, when some of the output is built already
		'a later next' => [ sub { next if $ran++; $value }, qr/^Can't "next" outside a loop block at \Q$0\E line / ],
	);
	for my $how (sort keys %leave) {
		my ($sub, $want) = @{ $leave{$how} };
		my ($rounds, $died) = (0, '');
		$ran = 0;
		OUTER: for my $round (1, 2) {
			last if $rounds > 5; # a redo that got through
			$rounds++;
			$ran = 0;
			$died = eval { $run->($sub); 1 } ? '' : $@;
		}
		# a callback that is asked only once has no later call
		next if $how eq 'a later next' && $ran < 2;
		like($died, $want, "$name: $how dies");
		is($rounds, 2, "$name: ...in the call, not in the caller's loop ($how)");
	}
	is_deeply(eval { $run->(sub { $value }) }, $good, "$name: and the next call is unharmed");

	# What the separate stack must not change
	my $e = eval { $run->(sub { die "mine\n" }); 1 } ? '' : $@;
	like($e, qr/mine$/m, "$name: a die reaches the caller");
	$e = eval { $run->(sub { die Dies->new('x') }); 1 } ? '' : $@;
	is(ref $e, 'Dies', "$name: ...with its object") unless $name =~ /^read_table/ && !ref $e;
	$ran = 0;
	my @file;
	my $again = eval { $run->(sub {
		unless ($ran++) {
			my $f = 0;
			while (my @c = caller($f++)) { push @file, $c[1] }
			my @grow = map { ($_, $_) } 1 .. 20_000; # moves the argument stack
			my $n = () = @grow;
			for my $i (1 .. 3) { next if $i == 1; last if $i == 2 }
			my $in = filter([ { q => 1 }, { q => 2 } ], sub { $_->{q} > 1 });
			die "nested call\n" unless @$in == 1;
		}
		$value;
	}) };
	is_deeply($again, $good, "$name: a loop, a nested call and a long list inside it") or diag $@;
	ok((grep { $_ eq __FILE__ } @file), "$name: caller() sees out of it");
}

unless (@ARGV) {
	# col2col's skip_errors keeps the message as the cell, whatever died
	my $r = col2col($num, sub { next }, undef, skip_errors => 1);
	like($r->{x}{y}, qr/^Can't "next" outside a loop block at /, 'col2col, skip_errors: next is an error like another');

	# A predicate that leaves an object in $_: its DESTROY saw freed memory there
	{
		package SeesTopic;
		our @seen;
		sub DESTROY { push @seen, defined $_ ? ref \$_ : 'undef' }
	}
	{
		local $_ = 'mine';
		filter($aoh, sub { $_ = bless {}, 'SeesTopic'; 1 });
		is_deeply(\@SeesTopic::seen, [('SCALAR') x 3], 'filter: $_ is the caller\'s while an object left in it is destroyed');
		is($_, 'mine', 'filter: ...and afterwards');
	}
	SKIP: {
		skip 'Devel::Cover holds SVs', 4 if $INC{'Devel/Cover.pm'};
		no_leaks_ok { my $r = eval { filter($hoa, sub { next }); 1 } } 'no leak: next in a filter';
		no_leaks_ok { my $r = eval { csort($aoh, sub { next }); 1 } } 'no leak: next in a comparator';
		no_leaks_ok { my $r = eval { read_table($csv, filter => { a => sub { next } }); 1 } } 'no leak: next in a read_table filter';
		no_leaks_ok { my $r = csort($aoh, sub { $a->{a} <=> $b->{a} }) } 'no leak: a comparator that returns';
	}
}
done_testing();
