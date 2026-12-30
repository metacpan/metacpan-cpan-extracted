#!/usr/bin/env perl
# No function leaks when the FETCH of a tied value dies part of the way through.
#
# Up to 0.3508 most frame functions did.  select_cols(), drop_cols() and
# rename_cols() lost the result they were building, on every perl.  The rest lost
# one or two values a call before perl 5.18, where perl's own copy of a tied
# value leaks when its FETCH dies, and so does a tied hash's walk that is cut
# short.  Leaks have no reference to compare with: R and Python have no tied
# variables.
#
# Every function below is called on a frame of each shape it takes, tied in each
# of four places, with the FETCH dying at the 1st, 2nd, 4th or 9th value: the
# first, a value of the first row, one in a later row, and one past the first
# pass over the frame.  A call that makes fewer FETCHes than that is skipped.
require 5.010;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Stats::LikeR qw(:all);
BEGIN {
	plan skip_all => 'Test::LeakTrace is not installed' unless eval { require Test::LeakTrace; 1 };
	plan skip_all => 'Devel::Cover keeps SVs of its own' if $INC{'Devel/Cover.pm'};
}
require Tie::Hash;
require Tie::Array;

our $die = 0; # the FETCH that dies, counted down to 1; 0 = none
sub count { die "no\n" if $die && !--$die; return }
{ package DieH; our @ISA = ('Tie::StdHash');  sub FETCH { main::count(); return $_[0]{ $_[1] } } }
{ package DieA; our @ISA = ('Tie::StdArray'); sub FETCH { main::count(); return $_[0][ $_[1] ] } }
{
	package DieS;
	sub TIESCALAR { my ($c, $v) = @_; return bless \$v, $c }
	sub FETCH { main::count(); return ${ $_[0] } }
	sub STORE { ${ $_[0] } = $_[1]; return }
}
sub tied_hash  { my %v = @_; tie my %h, 'DieH'; %h = %v; return \%h }
sub tied_array { tie my @a, 'DieA'; @a = @_; return \@a }
sub tied_cells { # a plain container of tied scalars
	my ($r) = @_;
	if (ref $r eq 'HASH') { for my $k (keys %$r) { my $v = $r->{$k}; tie $r->{$k}, 'DieS', $v } }
	else                  { for my $i (0 .. $#$r) { my $v = $r->[$i]; tie $r->[$i], 'DieS', $v } }
	return $r;
}
my %col  = (x => [ 1, 2, 3, 5 ], y => [ 2, 1, 4, 3 ], g => [qw(a a b b)]);
my @name = qw(x y g);
sub rows { return map { my $i = $_; +{ map { ($_ => $col{$_}[$i]) } @name } } 0 .. 3 }
sub named { my $i = 0; return map { ('r' . $i++ => $_) } @_ }

# {shape}{where the tie is}
my %frame = (
	HoA => {
		'the frame'     => sub { tied_hash(map { ($_ => [ @{ $col{$_} } ]) } @name) },
		'its values'    => sub { tied_cells({ map { ($_ => [ @{ $col{$_} } ]) } @name }) },
		'a column'      => sub { +{ map { ($_ => tied_array(@{ $col{$_} })) } @name } },
		'the cells'     => sub { +{ map { ($_ => tied_cells([ @{ $col{$_} } ])) } @name } },
	},
	AoH => {
		'the frame'     => sub { tied_array(rows()) },
		'its values'    => sub { tied_cells([ rows() ]) },
		'a row'         => sub { [ map { tied_hash(%$_) } rows() ] },
		'the cells'     => sub { [ map { tied_cells($_) } rows() ] },
	},
	HoH => {
		'the frame'     => sub { tied_hash(named(rows())) },
		'its values'    => sub { tied_cells({ named(rows()) }) },
		'a row'         => sub { +{ named(map { tied_hash(%$_) } rows()) } },
		'the cells'     => sub { +{ named(map { tied_cells($_) } rows()) } },
	},
	AoA => {
		'the frame'     => sub { tied_array(map { [ @$_{@name} ] } rows()) },
		'its values'    => sub { tied_cells([ map { [ @$_{@name} ] } rows() ]) },
		'a row'         => sub { [ map { tied_array(@$_{@name}) } rows() ] },
		'the cells'     => sub { [ map { tied_cells([ @$_{@name} ]) } rows() ] },
	},
	hash => {
		'the hash'      => sub { tied_hash(a => 1, b => 2, c => 3) },
		'its values'    => sub { tied_cells({ a => 1, b => 2, c => 3 }) },
	},
	vector => {
		'the array'     => sub { tied_array(1, 2, 3, 5) },
		'its values'    => sub { tied_cells([ 1, 2, 3, 5 ]) },
	},
);
my $right  = [ { g => 'a', z => 1 }, { g => 'b', z => 2 } ];
my $by_x   = col('x') > 1;
my $by_g   = col('g')->match(qr/^a/);
my $plain  = { x => [ 1, undef, 3, 5 ], y => [ 2, 1, 4, 3 ] };
my $fit    = aov(\%col, 'x ~ g');
my $one    = sub { 1 };
my $cell   = map_cell { 1 };
my @hashed = qw(HoA AoH HoH); # the shapes with column names
my @call   = (
	[ 'agg',             \@hashed,          sub { agg($_[0], by => 'g', agg => { x => 'mean' }) } ],
	[ 'aoh2hoa',         ['AoH'],           sub { aoh2hoa($_[0]) } ],
	[ 'aoh2hoh',         ['AoH'],           sub { aoh2hoh($_[0], 'x') } ],
	[ 'assign',          \@hashed,          sub { assign($_[0], z => $one) } ],
	[ 'assign map_cell', \@hashed,          sub { assign($_[0], x => $cell) } ],
	[ 'bfill',           [ @hashed, 'AoA' ], sub { bfill($_[0]) } ],
	[ 'cfilter',         \@hashed,          sub { cfilter($_[0], keep => $one) } ],
	[ 'cohen_d',         ['vector'],        sub { cohen_d($_[0], [ 1, 4, 6 ]) } ],
	[ 'colnames',        [ @hashed, 'AoA' ], sub { my @c = colnames($_[0]) } ],
	[ 'concat',          [ @hashed, 'AoA' ], sub { concat($_[0]) } ],
	[ 'cramers_v',       ['vector'],        sub { cramers_v([ 1, 1, 2, 2 ], $_[0]) } ],
	[ 'csort',           \@hashed,          sub { csort($_[0], 'x') } ],
	[ 'drop_cols',       \@hashed,          sub { my $r = drop_cols($_[0], 'x') } ],
	[ 'drop_duplicates', [qw(HoA AoH AoA)], sub { my $r = drop_duplicates($_[0]) } ],
	[ 'dropna rows',     \@hashed,          sub { dropna($_[0], rows => [ 1, 'r1' ]) } ],
	[ 'dropna rows list', ['vector'],       sub { dropna($plain, rows => $_[0]) } ],
	[ 'eta_squared',     ['vector'],        sub { eta_squared($_[0], [qw(a a b b)]) } ],
	[ 'filter',          \@hashed,          sub { filter($_[0], $by_x) } ],
	[ 'filter ->match',  \@hashed,          sub { filter($_[0], $by_g) } ],
	[ 'group_by',        \@hashed,          sub { group_by($_[0], 'x', 'g') } ],
	[ 'h2aoh',           ['hash'],          sub { h2aoh($_[0]) } ],
	[ 'hoa2aoh',         ['HoA'],           sub { hoa2aoh($_[0]) } ],
	[ 'hoh2hoa',         ['HoH'],           sub { hoh2hoa($_[0]) } ],
	[ 'hosmer_lemeshow', ['vector'],        sub { hosmer_lemeshow([ 0, 1, 1, 0 ], $_[0], g => 3) } ],
	[ 'interpolate',     ['HoA'],           sub { interpolate($_[0]) } ],
	[ 'interpolate x',   ['vector'],        sub { interpolate($plain, x => $_[0], cols => ['x']) } ],
	[ 'mean',            ['vector'],        sub { mean($_[0]) } ],
	[ 'merge',           \@hashed,          sub { merge($_[0], $right, on => 'g') } ],
	[ 'ncol',            [ @hashed, 'AoA' ], sub { ncol($_[0]) } ],
	[ 'nrow',            [ 'HoA', 'HoH' ],  sub { nrow($_[0]) } ],
	[ 'qcut',            ['vector'],        sub { my $r = qcut($_[0], 2, codes => 1) } ],
	[ 'rename_cols',     \@hashed,          sub { my $r = rename_cols($_[0], x => 'q') } ],
	[ 'select_cols',     \@hashed,          sub { my $r = select_cols($_[0], 'x') } ],
	[ 'smd',             ['vector'],        sub { smd([ 1, 4, 6 ], $_[0]) } ],
	[ 'transpose',       ['HoH'],           sub { transpose($_[0]) } ],
	[ 'TukeyHSD',        \@hashed,          sub { TukeyHSD($fit, data => $_[0], response => 'x') } ],
	[ 'uniq',            ['vector'],        sub { uniq($_[0]) } ],
	[ 'vals',            \@hashed,          sub { vals($_[0], 'x') } ],
	[ 'value_counts',    \@hashed,          sub { value_counts($_[0], 'g') } ],
);
for my $c (@call) {
	my ($fn, $shapes, $f) = @$c;
	my $died = 0;
	for my $shape (@$shapes) {
		for my $where (sort keys %{ $frame{$shape} }) {
			my $d = $frame{$shape}{$where}->();
			for my $at (1, 2, 4, 9) {
				my $run = sub { $die = $at; eval { $f->($d); 1 }; $die = 0; return };
				# run once first: a perl or this module may fill a cache on the way
				$die = $at;
				my $err = eval { $f->($d); 1 } ? '' : $@;
				$die = 0;
				next if $err eq '';
				$died++;
				is($err, "no\n", "$fn, $shape, $where: FETCH $at dies with its own message") or next;
				my $n = &Test::LeakTrace::leaked_count($run);
				$n = &Test::LeakTrace::leaked_count($run) if $n > 0;
				cmp_ok($n, '<=', 0, "... and leaks nothing");
			}
		}
	}
	ok($died, "$fn: some FETCH died");
}
# the walk of a tied hash that the caller's own each() had begun
{
	my $d = tied_hash(map { ($_ => [ @{ $col{$_} } ]) } @name);
	my $run = sub { my ($k) = each %$d; csort($d, 'x'); return };
	$run->();
	cmp_ok(&Test::LeakTrace::leaked_count($run), '<=', 0, 'a tied frame whose each() had begun');
	$run = sub { my $n = 0; while (my ($k) = each %$d) { $n++ } return $n };
	keys %$d;
	is($run->(), 3, '... and each() can walk it again');
}
# what the copies made for a tied frame must not change
{
	my $d = tied_hash(map { ($_ => [ @{ $col{$_} } ]) } @name);
	is(assign($d, z => sub { $_->{x} + 1 }), $d, 'assign() returns the tied frame it was given');
	is_deeply($d->{z}, [ 2, 3, 4, 6 ], '... which has the new column');
	assign($d, w => sub { $_->{z} * 2 }, x => map_cell { $_ += 10 });
	is_deeply([ @$d{qw(w x)} ], [ [ 4, 6, 8, 12 ], [ 11, 12, 13, 15 ] ], '... and a later pair sees an earlier one');
	my $r = tied_array(rows());
	is(assign($r, z => sub { $_->{x} * 2 }), $r, 'assign() returns the tied array it was given');
	is_deeply([ map { $_->{z} } @$r ], [ 2, 4, 6, 10 ], '... whose rows have the new column');
	rename_cols($r, x => 'q');
	is_deeply([ map { $_->{q} } @$r ], $col{x}, 'rename_cols() in void context renames the tied frame itself');
	my $b = bless tied_cells([ rows() ]), 'SomeFrame';
	is(ncol($b), 3, 'ncol() of a blessed array of tied rows');
	is(ref $b, 'SomeFrame', '... which stays blessed');
}
done_testing();
