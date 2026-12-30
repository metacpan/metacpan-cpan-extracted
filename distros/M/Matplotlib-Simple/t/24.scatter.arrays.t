#!/usr/bin/env perl
#
# scatter: "data" and the hashes inside it may be arrays, each index taking
# the place of a key, as in
#
#     data => [ \@x, \@y, \@z ]                    # { 0 => \@x, 1 => \@y, 2 => \@z }
#     data => [ [ \@x, \@sin ], [ \@x, \@cos ] ]   # sets "0" and "1"
#     data => { sin => [ \@x, \@sin ] }            # set "sin", axes 0 and 1
#
# Until 0.3349 scatter took hashes alone, and an array died as "scatter only
# takes 1) hashes of arrays ...".
#
# Each array form is checked against the hash it stands for: the script that
# the one writes must be the script that the other writes, byte for byte, for
# every engine, which needs nothing but Perl. The scaffolding is that of
# t/13.plot.y.only.t; parses_ok needs python3 and run_py matplotlib >= 3.10,
# and each skips without them.
#
require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp 'tempdir';
use File::Spec;
use Capture::Tiny 'capture';
use Matplotlib::Simple;
# The interpreter the module itself runs; see t/07.review.fixes.t.
my @PY = Matplotlib::Simple::Matplotlib::python_command();
my $PY = join ' ', @PY;
use Test::More;

my $TMP = tempdir( CLEANUP => 1 );
my $seq = 0;

my $python_raw = ( scalar @PY ? do { no warnings 'exec'; qx/$PY --version 2>&1/ } // '' : '' );    # 'exec': see t/16.creator.t
my $python_available = ( $? == 0 && $python_raw =~ m/Python\s+3\.\d+/i ) ? 1 : 0;
my $mpl_available = 0;
if ($python_available) {
	# 3.10 is the floor t/01 and t/03 gate on; see t/13.plot.y.only.t.
	my $raw = qx/$PY -c "import matplotlib; print(matplotlib.__version__)" 2>&1/;
	if ( $? == 0 && $raw =~ m/^\s*(\d+)\.(\d+)/ ) {
		$mpl_available = ( $1 > 3 || ( $1 == 3 && $2 >= 10 ) ) ? 1 : 0;
	}
}
diag( $python_available ? "Python 3 found as \"$PY\" (parser gate ON)" : 'no Python 3 (parser gate skipped)' );
diag( $mpl_available ? 'matplotlib >= 3.10 found (render checks ON)' : 'no matplotlib >= 3.10 (render checks skipped)' );

my $PARSE = q{import ast, sys; ast.parse(open(sys.argv[1], encoding='utf-8').read())};
my @ENGINES = ( 'matplotlib', 'gnuplot', 'ggplot2' );

sub slurp {
	my ($file) = @_;
	open my $in, '<:encoding(UTF-8)', $file or die "can't read $file: $!";
	local $/;
	my $text = <$in>;
	close $in;
	return $text;
}

# Build one figure with execute => 0 and return the generated script as text.
# Every figure is given the same output_file, which execute => 0 never
# writes, so that two scripts differ only by what was drawn.
sub gen {
	my (%spec) = @_;
	$spec{output_file} = File::Spec->catfile( $TMP, 'figure.svg' );
	$spec{execute} = 0;
	my ( $out, $err, $file ) = capture { plt( \%spec ) };
	return ( slurp($file), $file );
}

# Only the message, never the Devel::Confess trace that follows it, is matched.
sub dies_with {
	my ( $spec, $like, $name ) = @_;
	my ( $out, $err, $file ) = capture { eval { gen( %{$spec} ) } };
	my $died = $@;
	return ok( 0, "$name (did not die)" ) unless length $died;
	my $message = "$died";
	$message =~ s/\n\t.*\z//s;
	if ( !like( $message, $like, $name ) ) {
		diag("  died: $message");
	}
	return;
}

# The result is taken inside the capture block: "$@" read after capture()
# returns can still hold an earlier test's error.
sub lives {
	my ( $spec, $name ) = @_;
	my ( @r, $died );
	capture { $died = eval { @r = gen( %{$spec} ); 1 } ? '' : "$@" };
	$died =~ s/\n\t.*\z//s;
	ok( !length $died, $name ) or diag("  died: $died");
	return @r;
}

# The array form and the hash form it stands for write the same script under
# every engine, or each of @{$engines} where only those draw it. gen gives
# both the same output_file, so nothing else can tell them apart.
sub same_script {
	my ( $array_spec, $hash_spec, $name, $engines ) = @_;
	foreach my $engine ( @{ $engines // \@ENGINES } ) {
		my ($from_array) = lives( { plot_type => 'scatter', engine => $engine, %{$array_spec} }, "$engine: $name: the array form is accepted" );
		my ($from_hash)  = lives( { plot_type => 'scatter', engine => $engine, %{$hash_spec} },  "$engine: $name: the hash form is accepted" );
		ok( ( defined $from_array ) && ( defined $from_hash ) && ( $from_array eq $from_hash ), "$engine: $name: both write the same script" );
	}
	return;
}

sub parses_ok {
	my ( $pyfile, $name ) = @_;
	SKIP: {
		skip( 'no Python 3 interpreter found', 1 ) unless $python_available;
		my ( $out, $err, $status ) = capture {
			system( @PY, '-c', $PARSE, $pyfile );
		};
		ok( $status == 0, $name ) or diag( '  ' . ( $err . $out ) );
	}
	return;
}

# Run a generated script with $tail appended, returning what it printed. The
# caller has already skipped unless matplotlib is present.
sub run_py {
	my ( $pyfile, $tail ) = @_;
	my $script = File::Spec->catfile( $TMP, 'run' . $seq++ . '.py' );
	open my $o, '>:encoding(UTF-8)', $script or die "can't write $script: $!";
	print {$o} slurp($pyfile), "\n", $tail, "\n";
	close $o or die "can't close $script: $!";
	local $ENV{MPLBACKEND} = 'Agg';
	my ( $out, $err, $status ) = capture { system( @PY, $script ) };
	diag("  python: $err") if $status != 0;
	return $out;
}

my @x = ( 1, 2, 3, 4 );
my @y = ( 10, 20, 15, 5 );
my @z = ( 0.5, 0.25, 1, 0 );

# 1. One set as an array: 0 is x, 1 is y, 2 the color, and no axis is
# labelled with an index.
{
	my $no_labels = { xlabel => '', ylabel => '', cblabel => '' };
	same_script( { data => [ \@x, \@y ] }, { data => { 0 => \@x, 1 => \@y }, %{$no_labels} }, 'x and y' );
	same_script( { data => [ \@x, \@y, \@z ] }, { data => { 0 => \@x, 1 => \@y, 2 => \@z }, %{$no_labels} }, 'x, y and color' );
	same_script(
		{ data => [ \@x, \@y, \@z ], keys => [ 1, 0 ], color_key => 2, xlabel => 'Y here' },
		{ data => { 0 => \@x, 1 => \@y, 2 => \@z }, keys => [ 1, 0 ], color_key => 2, xlabel => 'Y here', ylabel => '', cblabel => '' },
		'"keys" and "color_key" by index, and a label of the caller\'s'
	);
	my $data = [ \@x, \@y, \@z ];
	my ( $py, $file ) = lives( { plot_type => 'scatter', data => $data }, 'matplotlib: one array set' );
	like( $py, qr/^x = \[1,2,3,4\]\ny = \[10,20,15,5\]$/m, 'index 0 is x and index 1 is y' );
	like( $py, qr/^z = \[0\.5,0\.25,1,0\]$/m, 'index 2 is the color' );
	unlike( $py, qr/set_xlabel\('0'\)|set_ylabel\('1'\)|label = '2'/, 'no axis is labelled with its index' );
	is( scalar @{$data}, 3, "the caller's array is left as it was given" );
	is( ref $data->[0], 'ARRAY', "and its axes are still arrays" );
	parses_ok( $file, 'the script parses' );
	SKIP: {
		skip( 'needs matplotlib >= 3.10', 2 ) unless $mpl_available;
		my $out = run_py( $file, 'print("XY", [[float(v) for v in p] for p in ax0.collections[0].get_offsets()])' . "\n" . 'print("LABELS", repr(ax0.get_xlabel()), repr(ax0.get_ylabel()))' );
		like( $out, qr/^XY \[\[1\.0, 10\.0\], \[2\.0, 20\.0\], \[3\.0, 15\.0\], \[4\.0, 5\.0\]\]$/m, 'matplotlib draws each point at its x and y' );
		like( $out, qr/^LABELS '' ''$/m, 'and labels neither axis' );
	}
}

# 2. Sets as arrays, inside an array or a hash.
{
	same_script(
		{ data => [ [ \@x, \@y ], [ \@y, \@x ] ] },
		{ data => { 0 => { 0 => \@x, 1 => \@y }, 1 => { 0 => \@y, 1 => \@x } }, key_order => [ 0, 1 ], xlabel => '', ylabel => '', cblabel => '' },
		'an array of array sets'
	);
	same_script(
		{ data => { up => [ \@x, \@y, \@z ], down => [ \@y, \@x, \@z ] } },
		{ data => { up => { 0 => \@x, 1 => \@y, 2 => \@z }, down => { 0 => \@y, 1 => \@x, 2 => \@z } }, xlabel => '', ylabel => '', cblabel => '' },
		'a hash of array sets'
	);
	same_script(
		{ data => [ { A => \@x, B => \@y }, { A => \@y, B => \@x } ] },
		{ data => { 0 => { A => \@x, B => \@y }, 1 => { A => \@y, B => \@x } }, key_order => [ 0, 1 ] },
		'an array of hash sets, whose axes keep their names as labels'
	);
	same_script(
		{ data => [ { MAE => 0.4, R2 => 0.8 }, { MAE => 0.6, R2 => 0.6 } ] },
		{ data => { 0 => { MAE => 0.4, R2 => 0.8 }, 1 => { MAE => 0.6, R2 => 0.6 } }, key_order => [ 0, 1 ] },
		'an array of one-point sets'
	);
	# Eleven sets: drawn 0, 1, 2 ... 10, where sorted keys put 10 after 1.
	my @sets = map { [ [$_], [$_] ] } 0 .. 10;
	my ($py) = lives( { plot_type => 'scatter', data => \@sets }, 'eleven array sets' );
	my @order = $py =~ m/label = '(\d+)'/g;
	is_deeply( \@order, [ 0 .. 10 ], 'the sets are drawn in the order of the array' );
	($py) = lives( { plot_type => 'scatter', data => \@sets, key_order => [ 10, 0 .. 9 ] }, 'eleven array sets and a "key_order"' );
	@order = $py =~ m/label = '(\d+)'/g;
	is_deeply( \@order, [ 10, 0 .. 9 ], 'and in the order of "key_order" where it is given' );
}

# 3. "set_options" and "tooltips" as arrays, one entry per set of an array.
{
	same_script(
		{ data => [ [ \@x, \@y ], [ \@y, \@x ] ], tooltips => [ undef, [ 'a', 'b', 'c', 'd' ] ] },
		{ data => { 0 => { 0 => \@x, 1 => \@y }, 1 => { 0 => \@y, 1 => \@x } }, key_order => [ 0, 1 ], tooltips => { 1 => [ 'a', 'b', 'c', 'd' ] }, xlabel => '', ylabel => '', cblabel => '' },
		'"tooltips" as an array',
		['matplotlib']    # the only engine that draws tooltips
	);
	my ($py) = lives(
		{ plot_type => 'scatter', data => [ [ \@x, \@y ], [ \@y, \@x ] ], set_options => [ 'marker = "v"', 'marker = "s"' ] },
		'"set_options" as an array'
	);
	like( $py, qr/^ax0\.scatter\(x, y, marker = "v", label = '0'\)$/m, 'the first entry reaches set 0' );
	like( $py, qr/^ax0\.scatter\(x, y, marker = "s", label = '1'\)$/m, 'the second reaches set 1' );
	# A single set's options are still one string, and its tooltips one array.
	($py) = lives( { plot_type => 'scatter', data => [ \@x, \@y ], set_options => 'marker = "v"', tooltips => [ 'a', 'b', 'c', 'd' ] }, 'a single array set with options and tooltips' );
	like( $py, qr/^ax0\.scatter\(x, y , marker = "v"/m, 'its "set_options" reach it' );
	dies_with( { plot_type => 'scatter', data => [ \@x, \@y ], set_options => [ 'marker = "v"' ] }, qr/"set_options" is one string of options/, 'an array of options for a single set is refused, as a hash is' );
}

# 4. The array forms in a subplot and an "add" graph, and what is refused.
{
	my ($py) = lives( { plots => [ { plot_type => 'scatter', data => [ \@x, \@y ] }, { plot_type => 'scatter', data => { Height => \@x, Weight => \@y } } ], ncols => 2 }, 'an array set in a subplot' );
	like( $py, qr/^x = \[1,2,3,4\]\ny = \[10,20,15,5\]$/m, 'is drawn' );
	like( $py, qr/'Height'/, 'beside a hash set that keeps its labels' );
	($py) = lives( { plot_type => 'scatter', data => { Height => \@x, Weight => \@y }, add => [ { data => [ \@y, \@x ] } ] }, 'an array set in an "add" graph' );
	like( $py, qr/^x = \[10,20,15,5\]\ny = \[1,2,3,4\]$/m, 'is drawn' );
	like( $py, qr/set_xlabel\('Height'\)/, 'and leaves the label its plot draws' );
	dies_with( { plot_type => 'scatter', data => [ \@x ] }, qr/2 or 3 keys/, 'one axis is refused' );
	dies_with( { plot_type => 'scatter', data => [ \@x, \@y, \@z, \@x ] }, qr/2 or 3 keys/, 'four axes are refused' );
	dies_with( { plot_type => 'scatter', data => [ \@x, [ 1, 2 ] ] }, qr/same number of values/, 'axes of different lengths are refused' );
	dies_with( { plot_type => 'scatter', data => [ \@x, [ 1, 'a', 3, 4 ] ] }, qr/"1" is undefined or not a number/, 'a word in an axis is refused, naming its index' );
	dies_with( { plot_type => 'scatter', data => [ \@x, \@y ], color_key => 3 }, qr/"3" isn't defined/, 'a "color_key" past the last index is refused' );
}

done_testing();
