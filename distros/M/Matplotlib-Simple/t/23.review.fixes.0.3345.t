#!/usr/bin/env perl
#
# The fixes of 0.3346 (blocks 1 to 5) and of 0.3347 (blocks 6 to 13), one block
# each, in the form of t/22.review.fixes.0.3344.t.
#
# Blocks 1 to 5 came from a code review of 0.3345 on 2026-11-24, and blocks 6
# to 13 from a second one on 2026-11-28. Each was reproduced against 0.3345
# before it was fixed. Each block also checks what the fix had to keep.
#
# What each block checks of the script, or through a stand-in for run_script,
# runs on nothing but Perl, so on a Windows smoker. Each block then renders,
# where the engine is installed: matplotlib >= 3.10, as t/20 gates on; gnuplot
# >= 5.2, as t/17 does; ggplot2 at $Matplotlib::Simple::Ggplot2::min_ggplot2,
# as t/18 does. Without one, its renders skip.
#
require 5.010;
use strict;
use warnings FATAL => 'all';
use File::Temp 'tempdir';
use File::Spec;
use Capture::Tiny 'capture';
use MIME::Base64 'decode_base64';
use JSON::MaybeXS ();
use Encode ();
use Matplotlib::Simple;
use Matplotlib::Simple::Gnuplot ();
use Matplotlib::Simple::Ggplot2 ();    # loaded by the first figure that asks for it, and $min_ggplot2 is read before
use Test::More;

my $TMP = tempdir( CLEANUP => 1 );
my $seq = 0;

sub out_file {
	return File::Spec->catfile( $TMP, 'gen' . $seq++ . ( $_[0] // '.svg' ) );
}

sub slurp {
	my ($file) = @_;
	open my $fh, '<:raw', $file or die "can't read $file: $!";
	local $/;
	my $text = <$fh>;
	close $fh or die "can't close $file: $!";
	return $text;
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

# The script plt writes for a figure, not run.
sub script_of {
	my (%spec) = @_;
	my ( undef, undef, $file ) = capture { plt( output_file => out_file(), execute => 0, %spec ) };
	return slurp($file);
}

# A figure run by its engine: what it printed to STDERR, and its error if it
# died, which is '' if it did not and the output file holds something.
sub rendered {
	my (%spec) = @_;
	my $file = out_file( $spec{output_suffix} // '.svg' );
	delete $spec{output_suffix};
	my $error;
	my ( undef, $stderr ) = capture { $error = eval { plt( output_file => $file, %spec ); 1 } ? '' : "$@" };
	$error =~ s/\n\t.*\z//s;
	$error = "nothing was written to $file" if ( $error eq '' ) && ( not -s $file );    # -s as a plausibility check only; see CLAUDE.md
	return ( $error, $stderr );
}

# Each engine, as the module finds it: see t/17.gnuplot.t, t/18.ggplot2.t and
# t/20.review.fixes.0.3342.t. Single quotes only in the arguments: see
# CLAUDE.md on list-form system on Win32.
my @PY = Matplotlib::Simple::Matplotlib::python_command();
my $mpl_available = 0;
if ( scalar @PY ) {
	my ( $out, undef, $status ) = capture {
		no warnings 'exec';    # a missing python is a skip, not a failure
		system( @PY, '-c', 'import matplotlib; print(matplotlib.__version__)' );
	};
	# 3.10: the floor t/01 and t/03 gate on; see CLAUDE.md
	$mpl_available = ( ( $status == 0 ) && ( $out =~ m/^\s*(\d+)\.(\d+)/ ) && ( $1 > 3 || ( $1 == 3 && $2 >= 10 ) ) ) ? 1 : 0;
}
my $GP = Matplotlib::Simple::program_from_env('MATPLOTLIB_SIMPLE_GNUPLOT') // 'gnuplot';
my ( $gp_out, undef, $gp_status ) = capture {
	no warnings 'exec';
	system( $GP, '--version' );
};
# 5.2: what t/17 gates its renders on, for "reset session" and "bins"
my $gp_available = ( ( $gp_status == 0 ) && ( $gp_out =~ m/^gnuplot\s+(\d+)\.(\d+)/ ) && ( $1 > 5 || ( $1 == 5 && $2 >= 2 ) ) ) ? 1 : 0;
my @R = ( Matplotlib::Simple::program_from_env('MATPLOTLIB_SIMPLE_RSCRIPT') // 'Rscript' );
my ( $r_out, undef, $r_status ) = capture {
	no warnings 'exec';
	system( @R, '-e', q{cat(if (requireNamespace('ggplot2', quietly = TRUE)) as.character(utils::packageVersion('ggplot2')) else 'none')} );
};
my $gg_available = 0;
if ( ( $r_status == 0 ) && ( $r_out =~ m/^(\d+)\.(\d+)/ ) ) {
	my ( $major, $minor ) = ( $1, $2 );
	my ( $want_major, $want_minor ) = $Matplotlib::Simple::Ggplot2::min_ggplot2 =~ m/^(\d+)\.(\d+)/;
	$gg_available = ( $major > $want_major || ( $major == $want_major && $minor >= $want_minor ) ) ? 1 : 0;
}
diag( 'render checks: matplotlib ' . ( $mpl_available ? 'ON' : 'OFF' ) . ', gnuplot ' . ( $gp_available ? 'ON' : 'OFF' ) . ', ggplot2 ' . ( $gg_available ? 'ON' : 'OFF' ) );

#
# 1. A native gnuplot boxplot whose sets all had fewer than 4 values died in
#    gnuplot as "x range is invalid": gnuplot 6.0 draws such a set as its
#    points alone, with no box, so it had no x range to autoscale. The range
#    is now given, and such a set drawn as gnuplot draws it. Under
#    "showfliers" => 0 gnuplot draws it not at all, so that is refused by name.
#
{
	my $script = script_of( engine => 'gnuplot', plot_type => 'boxplot', data => { A => [ 1, 2, 3 ], B => [1], C => [ 1 .. 10 ] } );
	like( $script, qr/^set xrange \[0\.5:3\.5\]\r?$/m, 'gnuplot boxplot: the x range is given, half a place either side of 3 boxes' );
	like(
		message_of( sub { plt( engine => 'gnuplot', plot_type => 'boxplot', data => { A => [ 1, 2 ], B => [ 1 .. 5 ] }, showfliers => 0, output_file => out_file(), execute => 0 ) } ),
		qr/^"A" has 2 value\(s\), and gnuplot's boxplot draws a set of fewer than 4 as its points alone, which "showfliers" => 0 hides/,
		'gnuplot boxplot: a set of fewer than 4 under "showfliers" => 0 is refused by name'
	);
	# kept: "showfliers" => 0 with 4 or more values, and with an empty set;
	# style => 'matplotlib', which draws its own boxes
	is( message_of( sub { plt( engine => 'gnuplot', plot_type => 'boxplot', data => { A => [ 1 .. 4 ], B => [] }, showfliers => 0, output_file => out_file(), execute => 0 ) } ), '', 'gnuplot boxplot: kept: "showfliers" => 0 with 4 values, and an empty set' );
	is( message_of( sub { plt( engine => 'gnuplot', style => 'matplotlib', plot_type => 'boxplot', data => { A => [ 1, 2 ] }, showfliers => 0, output_file => out_file(), execute => 0 ) } ), '', 'gnuplot boxplot: kept: style => \'matplotlib\' takes a set of 2 under "showfliers" => 0' );
	SKIP: {
		skip( 'no gnuplot >= 5.2', 3 ) unless $gp_available;
		foreach my $data ( { A => [ 1, 2, 3 ] }, { A => [ 1, 2, 3 ], B => [ 1, 2, 3 ] }, { A => [1], B => [ 1, 2, 3 ] } ) {
			my ($error) = rendered( engine => 'gnuplot', plot_type => 'boxplot', data => $data );
			is( $error, '', 'gnuplot boxplot: drawn: ' . join( ', ', map { "$_ has " . scalar( @{ $data->{$_} } ) } sort keys %{$data} ) );
		}
	}
}

#
# 2. gnuplot died as "Can't plot with an empty cb range!" when every value of
#    an imshow, a colored_table, a scatter's "color_key" or a hist2d was the
#    same. The scale is now widened as matplotlib widens it: by 0.1 of the
#    value either side where matplotlib's colorbar widens the norm it colors
#    by, and up from the value where it colors by the norm before that.
#
{
	my %cbrange = (
		'imshow, with a colorbar'      => [ { plot_type => 'imshow', data => [ [ 1, 1 ], [ 1, 1 ] ] }, '0.9:1.1' ],
		'imshow, below 0'              => [ { plot_type => 'imshow', data => [ [ -3, -3 ], [ -3, -3 ] ] }, '-3.3:-2.7' ],
		'imshow, at 0'                 => [ { plot_type => 'imshow', data => [ [ 0, 0 ], [ 0, 0 ] ] }, '-0.1:0.1' ],
		'imshow, without a colorbar'   => [ { plot_type => 'imshow', data => [ [ 1, 1 ], [ 1, 1 ] ], colorbar_on => 0 }, '1:1.2' ],
		'imshow, "vmin" == "vmax"'     => [ { plot_type => 'imshow', data => [ [ 1, 2 ], [ 3, 4 ] ], vmin => 2, vmax => 2 }, '1.8:2.2' ],
		'colored_table'                => [ { plot_type => 'colored_table', data => { A => { x => 1, y => 1 }, B => { x => 1, y => 1 } } }, '1:1.2' ],
		'scatter by a "color_key"'     => [ { plot_type => 'scatter', data => { x => [ 1, 2 ], y => [ 1, 2 ], z => [ 4, 4 ] }, keys => [ 'x', 'y', 'z' ], color_key => 'z' }, '3.6:4.4' ],
		'kept: imshow of 4 values'     => [ { plot_type => 'imshow', data => [ [ 1, 2 ], [ 3, 4 ] ] }, '1:4' ],
	);
	foreach my $name ( sort keys %cbrange ) {
		my ( $spec, $range ) = @{ $cbrange{$name} };
		foreach my $style ( 'native', 'matplotlib' ) {
			like( script_of( engine => 'gnuplot', style => $style, %{$spec} ), qr/^set cbrange \[\Q$range\E\]\r?$/m, "gnuplot, $style, $name: cbrange [$range]" );
		}
	}
	SKIP: {
		skip( 'no gnuplot >= 5.2', 2 * scalar( keys %cbrange ) + 2 ) unless $gp_available;
		foreach my $name ( sort keys %cbrange ) {
			foreach my $style ( 'native', 'matplotlib' ) {
				my ($error) = rendered( engine => 'gnuplot', style => $style, %{ $cbrange{$name}[0] } );
				is( $error, '', "gnuplot, $style, $name: drawn" );
			}
		}
		foreach my $style ( 'native', 'matplotlib' ) {
			my ($error) = rendered( engine => 'gnuplot', style => $style, plot_type => 'hist2d', data => { x => [ 1, 2 ], y => [ 1, 2 ] }, xbins => 1, ybins => 1 );
			is( $error, '', "gnuplot, $style, hist2d of one bin: drawn" );
		}
	}
}

#
# 3. gnuplot's "with image" draws nothing for a matrix of one row or one
#    column, and says only "Image grid must be at least 4 points", which
#    went unseen (block 5), so a one-row colored_table or imshow was written
#    as an empty frame. Such a matrix is now drawn as boxes colored by the
#    palette.
#
{
	my %thin = (
		'imshow of one row'           => { plot_type => 'imshow', data => [ [ 1, 2, 3 ] ] },
		'imshow of one column'        => { plot_type => 'imshow', data => [ [1], [2] ] },
		'imshow of one cell'          => { plot_type => 'imshow', data => [ [1] ] },
		'imshow of one row of words'  => { plot_type => 'imshow', data => [ [ 'a', 'b' ] ], stringmap => { a => 'A', b => 'B' } },
		'colored_table of one row'    => { plot_type => 'colored_table', data => { A => { x => 1, y => 2 } } },
	);
	foreach my $name ( sort keys %thin ) {
		my $script = script_of( engine => 'gnuplot', %{ $thin{$name} } );
		like( $script, qr/ with boxxyerror fs solid 1\.0 noborder lc palette /, "gnuplot, $name: drawn as boxes" );
		unlike( $script, qr/ with image /, "gnuplot, $name: not as an image" );
	}
	# kept: an image of 2 by 2 or more stays one
	like( script_of( engine => 'gnuplot', plot_type => 'imshow', data => [ [ 1, 2 ], [ 3, 4 ] ] ), qr/ matrix using 1:2:3 with image notitle/, 'gnuplot, imshow of 2 by 2: kept: an image' );
	SKIP: {
		skip( 'no gnuplot >= 5.2', 2 * scalar( keys %thin ) ) unless $gp_available;
		foreach my $name ( sort keys %thin ) {
			my ( $error, $stderr ) = rendered( engine => 'gnuplot', %{ $thin{$name} } );
			is( $error, '', "gnuplot, $name: drawn" );
			unlike( $stderr, qr/Image grid/, "gnuplot, $name: without gnuplot's warning" );
		}
	}
}

#
# 4. A matplotlib hist set of NaN alone died in Python as "autodetected range
#    of [nan, nan] is not finite". It is written as the empty set it bins to.
#
{
	my $script = script_of( plot_type => 'hist', data => { A => [ 'NaN', 'NaN' ], B => [ 'NaN', 1 ] } );
	my @d = $script =~ m/^d = (.*)$/mg;
	is_deeply( \@d, [ '[]', "[float('nan'),1]" ], 'matplotlib hist: a set of NaN alone is written empty; kept: NaN beside a number is written for matplotlib to bin around' );
	SKIP: {
		skip( 'no matplotlib >= 3.10', 3 ) unless $mpl_available;
		foreach my $spec ( [ { A => [ 'NaN', 'NaN' ], B => [ 1, 2, 3 ] } ], [ { A => ['NaN'] } ], [ { A => [ 'NaN', 1 ], B => ['NaN'] }, bins => [ 0, 1, 2 ] ] ) {
			my ( $data, @options ) = @{$spec};
			my ($error) = rendered( plot_type => 'hist', data => $data, @options );
			is( $error, '', 'matplotlib hist: drawn: ' . join( ', ', map { "$_ = [" . join( ', ', @{ $data->{$_} } ) . ']' } sort keys %{$data} ) );
		}
	}
}

#
# 5. The gnuplot and ggplot2 engines dropped what their script wrote to
#    STDERR when it succeeded, so R's and gnuplot's warnings never reached
#    the caller, as 0.3343 had made matplotlib's do. Each now prints it, less
#    the gnuplot script's line giving its version.
#
{
	my $through = sub {
		my ( $engine, $returns, %spec ) = @_;
		my ( undef, $stderr ) = capture {
			no warnings qw(once redefine);
			no strict 'refs';    # the engine named by $engine
			local *{"Matplotlib::Simple::${engine}::run_script"} = sub { return $returns };
			plt( output_file => out_file('.png'), %spec );
		};
		$stderr =~ s/^(?:temp file is|will write) .*\n//mg;    # plt's own notes, on STDERR since block 7
		return $stderr;
	};
	my $warning = "Warning: empty x range [1:1], adjusting to [0.99:1.01]\n";
	is( $through->( 'Gnuplot', "Matplotlib::Simple gnuplot 6.0.0\n$warning", engine => 'gnuplot', plot_type => 'bar', data => { A => 1 } ), $warning, 'gnuplot: a warning is printed to STDERR, and the version line is not' );
	is( $through->( 'Gnuplot', "Matplotlib::Simple gnuplot 6.0.0\r\n", engine => 'gnuplot', plot_type => 'bar', data => { A => 1 } ), '', 'gnuplot: kept: the version line alone, ended with CRLF, prints nothing' );
	$warning = "Warning message:\nIn ggplot2::scale_x_continuous(transform = \"log10\") :\n  log-10 transformation introduced infinite values.\n";
	is( $through->( 'Ggplot2', $warning, engine => 'ggplot2', plot_type => 'bar', data => { A => 1 } ), $warning, 'ggplot2: a warning is printed to STDERR' );
	is( $through->( 'Ggplot2', '', engine => 'ggplot2', plot_type => 'bar', data => { A => 1 } ), '', 'ggplot2: kept: nothing, when the script printed nothing' );
	SKIP: {
		skip( 'no gnuplot >= 5.2', 3 ) unless $gp_available;
		my ( $error, $stderr ) = rendered( engine => 'gnuplot', plot_type => 'plot', data => { A => [ [1], [2] ] } );
		is( $error, '', 'gnuplot: a plot of one point: drawn' );
		like( $stderr, qr/^Warning: empty x range/m, 'gnuplot: a plot of one point: gnuplot\'s warning reaches STDERR' );
		( $error, $stderr ) = rendered( engine => 'gnuplot', plot_type => 'bar', data => { A => 1, B => 2 } );
		unlike( $stderr, qr/Matplotlib::Simple gnuplot/, 'gnuplot: the version line does not' );
	}
	SKIP: {
		skip( "no ggplot2 >= $Matplotlib::Simple::Ggplot2::min_ggplot2", 2 ) unless $gg_available;
		my ( $error, $stderr ) = rendered( engine => 'ggplot2', plot_type => 'scatter', logscale => ['x'], data => { x => [ 0, 1, 2 ], y => [ 1, 2, 3 ] }, keys => [ 'x', 'y' ] );
		is( $error, '', 'ggplot2: a log x axis with a 0 on it: drawn' );
		like( $stderr, qr/infinite values/, 'ggplot2: R\'s warning reaches STDERR' );
	}
}

#
# 6. gnuplot ran a command in backquotes anywhere in a label: gp_str wrote
#    every label, key, title and the output path as a double-quoted string,
#    and gnuplot substitutes `...` everywhere but inside single quotes
#    ("help substitution backquotes", gnuplot 6.0). So a data key or a df
#    column named "`rm -rf ~`" ran as gnuplot read the script. Every text is
#    now single-quoted, an apostrophe doubled, and a newline joined on as
#    "\n", which single quotes cannot hold.
#
{
	is( Matplotlib::Simple::Gnuplot::gp_str('a `b` c'), q{'a `b` c'}, 'gp_str: a backquote is inside single quotes' );
	is( Matplotlib::Simple::Gnuplot::gp_str(q{it's}), q{'it''s'}, 'gp_str: an apostrophe is doubled' );
	is( Matplotlib::Simple::Gnuplot::gp_str(qq{a\nb\tc}), q{'a'."\n".'b'."\t".'c'}, 'gp_str: a newline and a tab are joined on, double-quoted alone' );
	is( Matplotlib::Simple::Gnuplot::gp_str(q{C:\new\b}), q{'C:\new\b'}, 'gp_str: a backslash is written as it is, since single quotes read no escape' );
	is( Matplotlib::Simple::Gnuplot::gp_str(''), q{''}, 'gp_str: the empty string' );
	# Every text a script can hold, each with a backquote in it. Outside
	# single-quoted strings, no line but a comment may hold one. A comment
	# and a datablock line are read without substitution (checked with
	# gnuplot 6.0).
	my $bq = '`echo x`';
	my @figures = (
		[ 'bar keys, title, labels', plot_type => 'bar', data => { "k$bq" => 1, "two\nlines$bq" => 2 }, title => "t$bq", xlabel => "x$bq", ylabel => "y$bq" ],
		[ 'hist series', plot_type => 'hist', data => { "h$bq" => [ 1, 2, 3 ], "i$bq" => [ 2, 3 ] } ],
		[ 'pie labels and autopct', plot_type => 'pie', data => { "p$bq" => 1, q => 3 }, autopct => "%1.0f%%$bq" ],
		[ 'imshow cblabel', plot_type => 'imshow', data => [ [ 1, 2 ], [ 3, 4 ] ], cblabel => "c$bq" ],
		[ 'suptitle and subplot titles', plots => [ { plot_type => 'bar', data => { A => 1 }, title => "s$bq" } ], suptitle => "u$bq" ],
	);
	foreach my $figure (@figures) {
		my ( $name, @spec ) = @{$figure};
		my $script = script_of( engine => 'gnuplot', @spec );
		my @exposed;
		foreach my $line ( split /\r?\n/, $script ) {
			next if $line =~ m/^\s*#/;
			( my $bare = $line ) =~ s/'(?:[^']|'')*'//g;
			push @exposed, $line if $bare =~ m/`/;
		}
		is_deeply( \@exposed, [], "gnuplot, $name: no backquote outside single quotes" );
	}
	my $script = script_of( engine => 'gnuplot', plot_type => 'bar', data => { A => 1 }, output_file => File::Spec->catfile( $TMP, "o`echo x`.svg" ) );
	like( $script, qr/^set output '[^\n]*o`echo x`\.svg'$/m, 'gnuplot: the output path is single-quoted' );
	SKIP: {
		skip( 'no gnuplot >= 5.2', 3 ) unless $gp_available;
		my $ran = File::Spec->catfile( $TMP, 'label.ran' );
		my ($error) = rendered( engine => 'gnuplot', plot_type => 'bar', data => { "`echo x > $ran`" => 1, "it's\nme" => 2 }, title => "`echo x > $ran`" );
		is( $error, '', 'gnuplot: a figure whose labels hold backquotes, an apostrophe and a newline: drawn' );
		SKIP: {
			# The control: whether this gnuplot runs a backquote in a
			# double-quoted string, as 6.0 does. Where it does not -- a build
			# without a shell, or a temporary directory the shell's "echo"
			# cannot write to -- the check below could not fail, and is
			# skipped rather than passed.
			my $control = File::Spec->catfile( $TMP, 'control.ran' );
			my $gp_file = File::Spec->catfile( $TMP, 'control.gp' );
			open my $gp_fh, '>', $gp_file or die "can't write $gp_file: $!";
			print {$gp_fh} qq{set title "`echo x > $control`"\n};
			close $gp_fh or die "can't close $gp_file: $!";
			capture {
				no warnings 'exec';    # a gnuplot that cannot start is a skip, not a failure
				system( $GP, $gp_file );
			};
			skip( 'this gnuplot ran no backquote even in a double-quoted string, so there is nothing to check', 1 ) unless -e $control;
			ok( !-e $ran, 'gnuplot: and the command in its backquotes did not run' );
		}
		( my $file = out_file() ) =~ s/\.svg\z/ it's.svg/;
		capture { plt( engine => 'gnuplot', plot_type => 'bar', data => { A => 1 }, output_file => $file ) };
		ok( -s $file, 'gnuplot: kept: an output path with an apostrophe and a space is written' );    # -s as a plausibility check only
	}
}

#
# 7. Every call printed "temp file is ..." and an ANSI-colored "will write
#    ..." to STDOUT, and Data::Printer, set to output => 'STDOUT', dumped
#    there before a death, which corrupted the output of a caller whose
#    STDOUT is data, such as a pipe or a CGI script. Each now goes to STDERR,
#    in color only to a terminal. A non-ASCII output_file died as "Wide
#    character in say" on the way.
#
{
	foreach my $engine ( 'matplotlib', 'gnuplot', 'ggplot2' ) {
		my ( $stdout, $stderr ) = capture { plt( engine => $engine, plot_type => 'bar', data => { A => 1 }, output_file => out_file(), execute => 0 ) };
		is( $stdout, '', "$engine: nothing is printed to STDOUT" );
		like( $stderr, qr/^temp file is \S/m, "$engine: the script's name is printed to STDERR" );
		like( $stderr, qr/^will write \S/m, "$engine: and the figure's" );
		unlike( $stderr, qr/\e\[/, "$engine: with no color, since STDERR is not a terminal" );
		my $error;
		( $stdout, $stderr ) = capture { $error = eval { plt( engine => $engine, plot_type => 'bar', data => { A => 1 }, output_file => out_file("\x{3c1}.svg"), execute => 0 ); 1 } ? '' : "$@" };
		is( $error, '', "$engine: an output_file named in Greek is not a death" );
		like( Encode::decode( 'UTF-8', $stderr ), qr/^will write .*\x{3c1}\.svg$/m, "$engine: and its name is printed in UTF-8" );
	}
	# A caller whose STDERR already has a UTF-8 layer: encoded once, by it
	my ( undef, $layered ) = capture {
		binmode( STDERR, ':encoding(UTF-8)' ) or die "can't binmode STDERR: $!";
		plt( plot_type => 'bar', data => { A => 1 }, output_file => out_file("\x{3c1}.svg"), execute => 0 );
	};
	like( Encode::decode( 'UTF-8', $layered ), qr/^will write .*\x{3c1}\.svg$/m, 'a STDERR with a UTF-8 layer: the name is encoded once' );
	# Through a stand-in for run_script, so that this runs without Python:
	# what is printed after the script has run. render asks python_command()
	# for an interpreter before it calls run_script, and dies if there is
	# none, as on a Windows smoker without Python, where 0.3347 failed here;
	# so it is given one, which the stand-in never runs.
	{
		no warnings qw(once redefine);
		local $Matplotlib::Simple::Matplotlib::python_command = [$^X];
		local *Matplotlib::Simple::Matplotlib::run_script = sub { return '' };
		my ($stdout) = capture { plt( plot_type => 'bar', data => { A => 1 }, output_file => out_file() ) };
		is( $stdout, '', 'matplotlib: nothing is printed to STDOUT after the script runs' );
	}
	# A dump before a death: a color hash that leaves out a bar
	my ( $stdout, $stderr ) = capture { eval { plt( plot_type => 'bar', data => { A => 1, B => 2 }, color => { A => 'red' }, output_file => out_file(), execute => 0 ) } };
	is( $stdout, '', 'Data::Printer dumps nothing to STDOUT before a death' );
	$stderr =~ s/\e\[[\d;]*m//g;    # Data::Printer's colors
	like( $stderr, qr/"B"/, 'Data::Printer dumps to STDERR' );
}

#
# 8. The keywords of an "add" graph were drawn by ggplot2 alone. The
#    matplotlib engine called plot_args on the plot's hash only, and gnuplot
#    read the plot's, so an "add" graph's "title", "xlabel", "axhline" or
#    "set_xlim", which both accept, was dropped without a word. Each is now
#    written, before the plot's own, which wins where both give one.
#
{
	my @base = ( plot_type => 'plot', data => { A => [ [ 1, 2 ], [ 3, 4 ] ] } );
	my $add = { data => { B => [ [ 1, 2 ], [ 2, 3 ] ] }, title => 'added title', xlabel => 'added x', set_xlim => '0, 7', axhline => 2.5 };
	my $script = script_of( @base, add => [$add] );
	like( $script, qr/^ax0\.set_title\('added title'\)/m,  'matplotlib: an "add" graph\'s title is written' );
	like( $script, qr/^ax0\.set_xlabel\('added x'\)/m,     'matplotlib: and its xlabel' );
	like( $script, qr/^ax0\.set_xlim\(0, 7\)/m,             'matplotlib: and its set_xlim' );
	like( $script, qr/^plt\.sca\(ax0\)[^\n]*\nplt\.axhline\(2\.5\)/m, 'matplotlib: and its axhline, on its own axes' );
	$script = script_of( @base, title => 'own title', add => [$add] );
	like( $script, qr/set_title\('added title'\).*set_title\('own title'\)/s, 'matplotlib: the plot\'s own title is written last, and wins' );
	$script = script_of( plots => [ { @base, add => [$add] }, { @base, title => 'second' } ], ncols => 2 );
	like( $script, qr/^ax0\.set_title\('added title'\)/m, 'matplotlib: an "add" graph\'s title at a subplot is written on its axes' );
	$script = script_of( @base, add => [ { %{$add}, legend => q{loc = 'upper left'} } ] );
	like( $script, qr/^\tax0\.legend\(loc = 'upper left'\)/m, 'matplotlib: an "add" graph\'s legend is the axes\' one legend' );
	is( scalar( () = $script =~ m/\.legend\(/g ), 1, 'matplotlib: drawn once' );
	like(
		message_of( sub { plt( @base, legend => q{loc = 'best'}, add => [ { %{$add}, legend => q{loc = 'upper left'} } ], output_file => out_file(), execute => 0 ) } ),
		qr/^"legend" is given in an "add" graph and in the plot it is added to/,
		'matplotlib: a legend in both an "add" graph and its plot is refused by name'
	);
	my %caller_add = %{$add};
	script_of( @base, add => [ \%caller_add ] );
	is_deeply( \%caller_add, $add, 'matplotlib: kept: the caller\'s "add" graph is left as it was' );
	# gnuplot: each keyword it draws, given in an "add" graph alone
	my %value = ( set_xlim => '0, 7', set_ylim => '1, 9', ylim => '1, 9', xscale => 'log', set_xscale => 'log', yscale => 'log', set_yscale => 'log' );
	my %expect = (
		set_xlim => qr/^set xrange \[0:7\]$/m, set_ylim => qr/^set yrange \[1:9\]$/m, ylim => qr/^set yrange \[1:9\]$/m,
		xscale => qr/^set logscale x$/m, set_xscale => qr/^set logscale x$/m, yscale => qr/^set logscale y$/m, set_yscale => qr/^set logscale y$/m,
	);
	foreach my $keyword (@Matplotlib::Simple::Gnuplot::plot_keywords) {
		my $gp = script_of( engine => 'gnuplot', @base, add => [ { data => $add->{data}, $keyword => $value{$keyword} // "added $keyword" } ] );
		my $want = $expect{$keyword} // qr/^set (?:title|xlabel|ylabel) 'added \Q$keyword\E'/m;
		like( $gp, $want, "gnuplot: an \"add\" graph's \"$keyword\" is drawn" );
	}
	my $gp = script_of( engine => 'gnuplot', @base, set_title => 'own', add => [ { data => $add->{data}, title => 'added' } ] );
	like( $gp, qr/^set title 'own'/m, 'gnuplot: the plot\'s own title wins, as under matplotlib, even as "set_title" against an "add" graph\'s "title"' );
	SKIP: {
		skip( 'no matplotlib >= 3.10', 1 ) unless $mpl_available;
		my ($error) = rendered( @base, add => [$add] );
		is( $error, '', 'matplotlib: a plot with an "add" graph\'s keywords: drawn' );
	}
}

#
# 9. A simple bar's labels went through write_data as given, so a key from
#    "key_order" given as a number, or from a df column built in Perl, was a
#    JSON number to JSON::PP and Cpanel::JSON::XS (see CLAUDE.md), and
#    matplotlib drew the bars at x = 2019 and 2020 rather than as two
#    labels. A pie's labels and a cblabel went the same way. Each is text.
#
foreach my $backend ( [ 'Cpanel::JSON::XS', 0 ], [ 'JSON::XS', 3.0 ], [ 'JSON::PP', 0 ] ) {    # as block 29 of t/12.review.fixes.0.319.t tries them
	my ( $class, $min_version ) = @{$backend};
	SKIP: {
		skip( "no $class $min_version", 4 ) unless eval "require $class; $class->VERSION($min_version); 1";
		local $JSON::MaybeXS::JSON_Class = $class;
		skip( 'JSON::MaybeXS no longer reads $JSON_Class in new()', 4 ) unless JSON::MaybeXS->new->isa($class);
		foreach my $type ( 'bar', 'barh', 'pie' ) {
			my $script = script_of( plot_type => $type, data => { 2019 => 1, 2020 => 2 }, key_order => [ 2019, 2020 ] );
			my ($b64) = $script =~ m/^labels_b64 = '([^']*)'$/m;
			is( decode_base64( $b64 // '' ), '["2019","2020"]', "$type: $class writes labels from a numeric key_order as text" );
		}
		my $script = script_of( plot_type => 'hexbin', data => { x => [ 1, 2, 3 ], y => [ 3, 4, 5 ] }, cblabel => 2019 );
		my ($b64) = $script =~ m/^cblabel_b64 = '([^']*)'$/m;
		is( decode_base64( $b64 // '' ), '"2019"', "hexbin: $class writes a numeric cblabel as text" );
	}
}
SKIP: {
	skip( 'no matplotlib >= 3.10', 1 ) unless $mpl_available;
	my ( $error, $stderr ) = rendered( plot_type => 'bar', data => { 2019 => 1, 2020 => 2 }, key_order => [ 2019, 2020 ], output_suffix => '.svg' );
	is( $error, '', 'bar: a numeric key_order: drawn' );
}

#
# 10. A grouped bar plot drew the same error bars on every series: "xerr" and
#     "yerr" were checked against the number of keys, and the same values
#     went into each series' call. Errors may now be given a series at a
#     time, in a hash shaped like "data".
#
{
	my %hoa = ( plot_type => 'bar', data => { A => [ 1, 2 ], B => [ 3, 4 ] } );
	my $script = script_of( %hoa, yerr => { A => [ 0.5, [ 0.1, 0.9 ] ], B => [ 1, 2 ] } );
	my @calls = $script =~ m/^(ax0\.bar\(.*)$/mg;
	is( scalar @calls, 2, 'grouped, a hash of arrays: two series' );
	like( $calls[0] // '', qr/yerr = \[\[0\.5,1\],\[0\.5,1\]\]/, 'grouped, a hash of arrays: the first series has its own errors' );
	like( $calls[1] // '', qr/yerr = \[\[0\.1,2\],\[0\.9,2\]\]/, 'grouped, a hash of arrays: and the second its own, one a [ lower, upper ] pair' );
	my %hoh = ( plot_type => 'barh', data => { A => { s => 1, t => 2 }, B => { s => 3, t => 4 } }, label => [ 't', 's' ] );
	$script = script_of( %hoh, xerr => { A => { s => 0.5, t => [ 0.1, 0.9 ] }, B => { s => 1, t => 2 } } );
	@calls = $script =~ m/^(ax0\.barh\(.*)$/mg;
	like( $calls[0] // '', qr/xerr = \[\[0\.1,2\],\[0\.9,2\]\].*label = 't'/, 'grouped, a hash of hashes: each series\' errors by its name, in "label"\'s order' );
	like( $calls[1] // '', qr/xerr = \[\[0\.5,1\],\[0\.5,1\]\].*label = 's'/, 'grouped, a hash of hashes: the second series' );
	$script = script_of( %hoh, stacked => 1, xerr => { A => { s => 1, t => 2 }, B => { s => 3, t => 4 } } );
	like( $script, qr/xerr = \[\[2,4\],\[2,4\]\], label = 't', left = \[0,0\]/, 'grouped and stacked: each series its own errors' );
	$script = script_of( plot_type => 'bar', data => { A => { s => 1 }, B => { s => 3, t => 4 } }, yerr => { A => { s => 1 }, B => { s => 3, t => 4 } } );
	like( $script, qr/yerr = \[\[0,4\],\[0,4\]\], label = 't'/, 'grouped: a series with no bar at a key needs no error there' );
	# refused by name
	my @refused = (
		[ { %hoa, yerr => { A => [ 1, 2, 3 ], B => [ 1, 2, 3 ] } }, qr/^"yerr" of "A" has 3 errors, but barplot_helper has 2 series/, 'an array of the wrong number of errors' ],
		[ { %hoa, yerr => { A => [ 1, 2 ], B => 3 } }, qr/^"yerr" gives "A" an array of errors, one per series, but "B" something else/, 'errors per series for one key and not another' ],
		[ { %hoa, yerr => { A => [ 1, 2 ] } }, qr/^"yerr" gives no errors for "B"/, 'a key left out' ],
		[ { %hoh, xerr => { A => { s => 1, u => 2 }, B => { s => 1, t => 1 } } }, qr/^"xerr" of "A" names "u" in barplot_helper, which no hash in "data" has/, 'a series that is not an inner key' ],
		[ { %hoh, xerr => { A => { s => 1 }, B => { s => 1, t => 1 } } }, qr/^"xerr" of "A" has no error for series 0 in barplot_helper, which has a bar there/, 'a series left out where it has a bar' ],
		[ { %hoh, xerr => { A => { s => 1, t => 1 }, B => 2 } }, qr/^"xerr" gives "A" an error per series, as a hash keyed by the inner keys of "data", but not "B"/, 'a hash of hashes: a hash per key for one and not another' ],
	);
	foreach my $case (@refused) {
		my ( $spec, $message, $name ) = @{$case};
		like( message_of( sub { plt( %{$spec}, output_file => out_file(), execute => 0 ) } ), $message, "grouped: refused by name: $name" );
	}
	# kept: every form that is not per series is drawn on each series alike
	foreach my $kept ( [ 0.5, 'yerr = 0.5' ], [ [ 1, 2 ], 'yerr = [1,2]' ], [ { A => 1, B => 2 }, 'yerr = [[1,2],[1,2]]' ] ) {
		my ( $err, $text ) = @{$kept};
		$script = script_of( %hoa, yerr => $err );
		is( scalar( () = $script =~ m/\Q$text\E/g ), 2, "grouped: kept: \"$text\" on each series alike" );
	}
	$script = script_of( plot_type => 'bar', data => { A => 1, B => 2 }, yerr => { A => [ 1, 2 ], B => 3 } );
	like( $script, qr/yerr = \[\[1,3\],\[2,3\]\]/, 'simple: kept: a hash value of two is [ lower, upper ]' );
	SKIP: {
		skip( 'no matplotlib >= 3.10', 1 ) unless $mpl_available;
		my ($error) = rendered( %hoh, xerr => { A => { s => 0.5, t => [ 0.1, 0.9 ] }, B => { s => 1, t => 2 } } );
		is( $error, '', 'grouped: errors per series: drawn' );
	}
}

#
# 11. "scale", "scalex" and "scaley" were written into the script as given,
#     so "scale => '02'", which looks_like_number passes, was a SyntaxError
#     in Python 3. Each goes through py_num.
#
{
	my $script = script_of( plot_type => 'bar', data => { A => 1 }, scale => '02', scalex => ' 1.5 ', scaley => '003' );
	like( $script, qr/^fig\.set_figwidth\(plt\.rcParams\['figure\.figsize'\]\[0\] \* 2\)/m, '"scale" => \'02\' is written as 2' );
	like( $script, qr/^fig\.set_figwidth\(plt\.rcParams\['figure\.figsize'\]\[0\] \* +1\.5 *\)/m, '"scalex" => \' 1.5 \' is a number' );
	like( $script, qr/^fig\.set_figheight\(plt\.rcParams\['figure\.figsize'\]\[1\] \* 3\)/m, '"scaley" => \'003\' is written as 3' );
	SKIP: {
		skip( 'no matplotlib >= 3.10', 1 ) unless $mpl_available;
		my ($error) = rendered( plot_type => 'bar', data => { A => 1 }, scale => '02' );
		is( $error, '', '"scale" => \'02\': drawn' );
	}
}

#
# 12. bar(...) and every other wrapper called plt, which read its own name
#     from caller(), so the wrappers' errors said "plt:" and the creator note
#     said called using "plt". Each now says the name it was called by.
#
{
	like( message_of( sub { bar( data => [ 1, 2 ], output_file => out_file(), execute => 0 ) } ), qr/^bar: "data" must be a hash for bar/, 'bar: its error names bar' );
	like( message_of( sub { hist( data => [], output_file => out_file(), execute => 0 ) } ), qr/^hist: "data" is an empty array/, 'hist: its error names hist' );
	like( message_of( sub { plt( plot_type => 'bar', data => [ 1, 2 ], output_file => out_file(), execute => 0 ) } ), qr/^plt: "data" must be a hash/, 'kept: plt\'s error names plt' );
	my ( undef, undef, $file ) = capture { scatter( data => { x => [ 1, 2 ], y => [ 3, 4 ] }, output_file => out_file(), execute => 0 ) };
	like( slurp($file), qr/called using \\?"scatter\\?"/, 'scatter: the creator note says it was called using scatter' );
	foreach my $engine ( 'gnuplot', 'ggplot2' ) {
		( undef, undef, $file ) = capture { pie( engine => $engine, data => { A => 1, B => 2 }, output_file => out_file(), execute => 0 ) };
		like( slurp($file), qr/called using \\?"pie\\?"/, "$engine: pie: the creator note says it was called using pie" );
	}
}

#
# 13. README.md said any "cb_logscale" above 0 turns hexbin's log scale on,
#     where bool_option takes "True" or "False", or any number but 0, as the
#     list of switches says.
#
SKIP: {
	my $readme = File::Spec->catfile( 'README.md' );
	skip( 'README.md is not in the working directory', 2 ) unless -f $readme;
	my $text = slurp($readme);
	unlike( $text, qr/any value > 0 enables/, 'README.md: no "cb_logscale" is said to need a value above 0' );
	is( Matplotlib::Simple::bool_option( -1, 'cb_logscale', 'test' ), 1, 'and bool_option takes -1 as on, as the README says of every switch' );
}

done_testing();
