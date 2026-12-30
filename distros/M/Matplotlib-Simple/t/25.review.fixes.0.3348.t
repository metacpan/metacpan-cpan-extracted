#!/usr/bin/env perl
#
# The fixes of 0.3349, one block each, in the form of
# t/22.review.fixes.0.3344.t.
#
# They came from a review of 0.3349 before its release, on 2026-12-22, and
# each was reproduced against the code before it was fixed. Each block also
# checks what the fix had to keep.
#
# Nothing here runs python, gnuplot or R: every figure is execute => 0, and
# the programs run_script is given are this perl, so all of it runs on a
# Windows smoker.
#
require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp 'tempdir';
use File::Spec;
use Capture::Tiny 'capture';
use Matplotlib::Simple;
use Test::More;

my $TMP = tempdir( CLEANUP => 1 );
my $seq = 0;

sub out_file {
	return File::Spec->catfile( $TMP, 'gen' . $seq++ . '.svg' );
}

# The message alone, never the Devel::Confess trace after it, which prints the
# arguments of every frame; see t/20.review.fixes.0.3342.t.
sub message_of {
	my ($code) = @_;
	my $message;
	capture { $message = eval { $code->(); 1 } ? '' : "$@" };
	$message =~ s/\n\t.*\z//s;
	return $message;
}

sub dies_with {
	my ( $code, $like, $name ) = @_;
	my $message = message_of($code);
	return ok( 0, "$name (did not die)" ) unless length $message;
	like( $message, $like, $name ) or diag("  died: $message");
	return;
}

sub figure {
	my (%spec) = @_;
	return sub { plt( output_file => out_file(), execute => 0, %spec ) };
}

# The script plt writes for a figure, not run; '' and a failure if it died.
sub script_of {
	my (%spec) = @_;
	my ( $file, $error );
	capture { $error = eval { $file = figure(%spec)->(); 1 } ? '' : "$@" };
	if ( length $error ) {
		$error =~ s/\n\t.*\z//s;
		ok( 0, 'the script is written' );
		diag("  died: $error");
		return '';
	}
	open my $fh, '<:encoding(UTF-8)', $file or die "can't read $file: $!";
	local $/;
	my $text = <$fh>;
	close $fh or die "can't close $file: $!";
	return $text;
}

my %bar = ( plot_type => 'bar', data => { A => 1, B => 2 } );

#
# 1. An "add" that is not an array, in the first plot of overlaid ones in "p",
#    was read as one before anything checked it, and died as "Not an ARRAY
#    reference".
#
{
	dies_with( figure( p => [ [ { %bar, add => {} }, {%bar} ] ] ), qr/^"add" of the first plot of subplot 0 in "p" must be an array .*a HASH reference/, 'p: an "add" that is a hash is refused by name' );
	dies_with( figure( p => [ {%bar}, [ { %bar, add => 'x' }, {%bar} ] ] ), qr/^"add" of the first plot of subplot 1 in "p" must be an array .*"x"/, 'p: an "add" that is a string is refused by name, in its own subplot' );
	is( message_of( figure( p => [ [ { %bar, add => [ {%bar} ] }, {%bar} ] ] ) ), '', 'p: kept: an "add" that is an array' );
}

#
# 2. A boxplot of a hash of arrays refused columns of different lengths, which
#    hist and violin draw, though no row is read across them. It still needs
#    "y", and says so once: "by" without "y" must not ask for "y" and "y".
#
{
	my %ragged = ( a => [ 1, 2, 3 ], b => [ 4, 5 ] );
	my $script = script_of( plot_type => 'boxplot', df => \%ragged, y => [ 'a', 'b' ] );
	like( $script, qr/^d\.append\(\[1,2,3\]\)\r?$/m, 'boxplot, df: the longer of two columns is whole' );
	like( $script, qr/^d\.append\(\[4,5\]\)\r?$/m, 'boxplot, df: and so is the shorter' );
	dies_with( figure( plot_type => 'boxplot', df => \%ragged, y => 'a', by => 'b' ), qr/must all have the same number of rows/, 'boxplot, df: kept: with "by" the columns must be of one length' );
	dies_with( figure( plot_type => 'boxplot', df => \%ragged, by => 'b' ), qr/needs "y" to name a column of "df"/, 'boxplot, df: "by" without "y" asks for "y" once' );
	dies_with( figure( plot_type => 'boxplot', df => \%ragged ), qr/needs "y" to name a column of "df"/, 'boxplot, df: kept: "y" is needed' );
}

#
# 3. A column of an array of arrays named from the end, as -1, was not known
#    for the one it counts back to: a colored_table labelled by it drew it as
#    data too, and naming one column twice was not refused.
#
{
	my @rows = ( [ 1, 2, 30 ], [ 4, 5, 60 ] );
	my $script = script_of( plot_type => 'colored_table', df => \@rows, x => -1 );
	like( $script, qr/^d\.append\(\[1,2\]\)\r?$/m, 'colored_table, df: x => -1 is not drawn as data as well' );
	like( $script, qr/^norm = plt\.Normalize\(1, 5\)\r?$/m, 'colored_table, df: nor counted in the color scale' );
	dies_with( figure( plot_type => 'plot', df => \@rows, x => 1, y => -2 ), qr/"-2" is named more than once among the columns of "df"/, 'plot, df: 1 and -2 of three columns are one column' );
	is( message_of( figure( plot_type => 'plot', df => \@rows, x => 0, y => -1 ) ), '', 'plot, df: kept: 0 and -1 of three columns are two' );
	# a hash's key may be "-1", which counts back from nothing
	is( message_of( figure( plot_type => 'plot', df => { 1 => [ 1, 2 ], -1 => [ 3, 4 ] }, x => 1, y => -1 ) ), '', 'plot, df: kept: "1" and "-1" are two columns of a hash of arrays' );
}

#
# 4. A NaN in the x column of a plot left the rows around it out of order, as
#    "<=>" answers undef for one. The rows with a NaN x now come last.
#
{
	my $inf = 9**9**9;
	my $nan = $inf / $inf;
	my $script = script_of( plot_type => 'plot', df => { x => [ 5, $nan, 3, 1, $nan, 2 ], y => [ 1 .. 6 ] }, x => 'x', y => 'y' );
	like( $script, qr/^x = \[1,2,3,5,float\('nan'\),float\('nan'\)\]\r?$/m, 'plot, df: the x values are in order, NaN last' );
	like( $script, qr/^y = \[4,6,3,1,2,5\]\r?$/m, 'plot, df: each y is still beside its own x' );
}

#
# 5. colored_tables sharing a colorbar each kept a "cb_min" or "cb_max" of
#    their own, so the one colorbar was true of one of them. All now run from
#    the lowest bottom of any to the highest top, as README.md says and as
#    shared_color_scale does for an imshow, where a table's own ends are those
#    it gives, or else those of its cells.
#
{
	my $scales = sub {
		my ( $first, $second ) = @_;
		my $script = script_of(
			ncols           => 2,
			shared_colorbar => [ 0, 1 ],
			plots           => [
				{ plot_type => 'colored_table', data => { r => { a => 1,  b => 9 } },  %{$first} },
				{ plot_type => 'colored_table', data => { r => { a => 11, b => 19 } }, %{$second} },
			],
		);
		return join ' ', $script =~ m/^norm = plt\.Normalize\(([^)]*)\)/mg;
	};
	is( $scales->( {}, {} ), '1, 19 1, 19', 'shared colorbar: kept: neither table gives an end' );
	is( $scales->( { cb_min => 0 }, {} ), '0, 19 0, 19', 'shared colorbar: "cb_min" on one table is the bottom of both' );
	is( $scales->( { cb_min => 0 }, { cb_min => -5 } ), '-5, 19 -5, 19', 'shared colorbar: the lower of two' );
	is( $scales->( {}, { cb_max => 30 } ), '1, 30 1, 30', 'shared colorbar: "cb_max" on one table is the top of both' );
	is( $scales->( { cb_max => 5 }, {} ), '1, 19 1, 19', 'shared colorbar: a "cb_max" below the other table\'s cells does not cut them off' );
	is( $scales->( {}, { cb_min => 12 } ), '1, 19 1, 19', 'shared colorbar: nor a "cb_min" above them' );
	is( $scales->( { cb_min => 2, cb_max => 8 }, { cb_min => 2, cb_max => 8 } ), '2, 8 2, 8', 'shared colorbar: kept: ends given for both' );
	dies_with(
		figure( ncols => 2, shared_colorbar => [ 0, 1 ], plots => [ map { { plot_type => 'colored_table', data => { r => { a => 1, b => 9 } }, cb_min => $_ } } ( 'inf', 0 ) ] ),
		qr/"cb_min" = inf must be a finite number/, 'shared colorbar: kept: an end that is not finite is refused by name'
	);
}

#
# 6. Keywords of the whole figure in a subplot or an "add" graph were dropped
#    without a word.
#
{
	foreach my $keyword ( 'show', 'scale', 'scalex', 'scaley', 'ncol', 'ncols', 'nrow', 'nrows' ) {
		dies_with( figure( plots => [ {%bar}, { %bar, $keyword => 1 } ], ncols => 2 ), qr/^plt: "$keyword" at subplot 1: .*give "$keyword" once, beside "plots" or "p"/, "\"$keyword\" in a subplot is refused by name" );
		dies_with( figure( %bar, add => [ { %bar, $keyword => 1 } ] ), qr/^plt: "$keyword" in an "add" graph: .*give "$keyword" once, at the top level/, "\"$keyword\" in an \"add\" graph is refused by name" );
	}
	is( message_of( figure( plots => [ {%bar}, {%bar} ], ncols => 2, nrows => 1, scale => 2, scalex => 2, scaley => 2, show => 0 ) ), '', 'kept: each beside "plots"' );
	is( message_of( figure( %bar, scale => 2, show => 0 ) ), '', 'kept: and beside a single plot\'s own' );
}

#
# 7. In a program that ignores SIGCHLD the system reaps the script's process,
#    system() returns -1, and a figure that was drawn was reported as "failed
#    to start: No child processes".
#
{
	local $SIG{CHLD} = 'IGNORE';
	is( message_of( sub { Matplotlib::Simple::run_script( [ $^X, '-e', 'exit 0' ] ) } ), '', 'SIGCHLD ignored: a script that ran is not a failure' );
	dies_with( sub { Matplotlib::Simple::run_script( [ $^X, '-e', 'exit 3' ] ) }, qr/unexpectedly returned exit value 3/, 'SIGCHLD ignored: one that failed says how' );
	is( $SIG{CHLD}, 'IGNORE', 'SIGCHLD ignored: and still is, afterwards' );
}

#
# 8. With STDOUT encoding UTF-8 and STDERR not, what a failed script printed
#    died as "Wide character in say", in place of the script's own error.
#
{
	my $message;
	my ( undef, $stderr ) = capture {
		binmode( STDOUT, ':encoding(UTF-8)' ) or die "can't set the layer of STDOUT: $!";
		# 207, 129: U+03C1 in UTF-8
		$message = eval { Matplotlib::Simple::run_script( [ $^X, '-e', 'print chr(207), chr(129); exit 1' ] ); 1 } ? '' : "$@";
	};
	like( $message, qr/unexpectedly returned exit value 1/, 'a failed script that printed a wide character: its own failure is what is reported' );
	like( $stderr, qr/^STDOUT = \xcf\x81\r?$/m, 'and what it printed is shown, in UTF-8' );
}

#
# 9. "plot_type" without "data" printed the example of several subplots, which
#    also lacked the "]" that closes "plots".
#
{
	my $message;
	my ( undef, $stderr ) = capture { $message = eval { figure( plot_type => 'bar' )->(); 1 } ? '' : "$@" };
	like( $message, qr/^plt: single plots need "data" and "plot_type", see the first example above/, '"plot_type" without "data" is refused' );
	my ( $single, $multi ) = split /^or, for several subplots:\r?\n/m, $stderr;
	foreach my $example ( [ 'a single plot', $single ], [ 'several subplots', $multi ] ) {
		my ( $name, $text ) = @{$example};
		# only parsed: the sub around it is never called
		ok( ( defined $text ) && ( $text =~ m/(plt\(\{.*?^\s*\}\);)/ms ) && ( defined eval "sub { $1 }" ), "the example of $name is Perl that parses" ) or diag($@);
	}
}

done_testing();
