#!/usr/bin/env perl

require 5.010;
use strict;
use warnings FATAL => 'all';
use autodie ':default';   # ':all' would need IPC::System::Simple, for a system() this never calls
use feature 'say';
use File::Spec;
use File::Temp 'tempfile';
use Matplotlib::Simple;
# The interpreter the module itself runs: "python3", or on MSWin32 the first of
# python, py -3 and python3 that is Python 3. Asking the module, rather than
# naming python3 here, is what lets a Windows smoker that has Python test the
# module with it instead of skipping; the list is empty when there is none.
my @PY = Matplotlib::Simple::Matplotlib::python_command();
my $PY = join ' ', @PY;
use Test::Exception; # die_ok
use Test::More;
# plt prints "temp file is" and "will write" to STDERR for every figure
# (tell_caller in Matplotlib::Simple), which a harness shows, and this file
# draws over fifty. They are left out here; block 7 of t/23.review.fixes.0.3345.t
# checks them. An engine loaded later takes its alias of tell_caller from
# Matplotlib::Simple, and so takes this one.
{
	no warnings qw(once redefine);
	*Matplotlib::Simple::tell_caller = *Matplotlib::Simple::Matplotlib::tell_caller = sub { };
}
#use Digest::SHA 'sha512_base64';

#my $sha_sum_filename = 'sha.sums.tsv';
#die "$sha_sum_filename isn't a file or isn't readable" unless -f -r $sha_sum_filename;

sub file2string {
	my $file = shift;
	open my $fh, '<', $file;
	return do { local $/; <$fh> };
}
my $python_version_raw = ( scalar @PY ? do { no warnings 'exec'; qx/$PY --version 2>&1/ } // '' : '' );    # 'exec': see t/16.creator.t
my $python_version = '';
my $python_available = 0;

if ($? == 0 && $python_version_raw =~ m/Python\s+3\.\d+/i) {
    # Command succeeded and output looks like a Python 3 version string
    $python_available = 1;
    # Capture the version number
    $python_version = (split(/\s+/, $python_version_raw))[1] // 'Unknown 3.x';
}

unless ($python_available) {
    # plan skip_all is the core module way to gracefully skip the entire file
    plan skip_all => 'SKIP: no Python 3 interpreter found (python3, or on MSWin32 python, py -3 or python3). Matplotlib::Simple requires Python 3.';
}

# Dependency Check 2: Matplotlib

# Command to import matplotlib and print its version.
my $mpl_command = "$PY -c \"import matplotlib; print(matplotlib.__version__)\" 2>&1";
my ($mpl_major, $mpl_minor, $mpl_patch);
my $mpl_version_raw = qx/$mpl_command/;
my $mpl_available = 0;
my $mpl_version = '';

# Check the exit code ($?) and ensure the output looks like a semantic version number
if ($? == 0 && $mpl_version_raw =~ m/^\s*\d+\.\d+\.\d+(\.\d+)?\s*$/) {
    $mpl_available = 1;
    $mpl_version = $mpl_version_raw;
    # Clean up any potential whitespace
    $mpl_version =~ s/^\s*|\s*$//g;
}
if ($mpl_version =~ m/^(\d+)\.(\d+)\.(\d+)/) {
	($mpl_major, $mpl_minor, $mpl_patch) = ($1, $2, $3);
}

my $mpl_version_correct = 0;

unless ($mpl_available) {
    plan skip_all => 'SKIP: Matplotlib Python package not found or import failed. Please install it with "pip install matplotlib" or "python -m pip install matplotlib" or something similar.';
}

my $mpl_version_err_msg = "matplotlib major version = $mpl_major; matplotlib minor version = $mpl_minor; minimum is 3.10;\nFix is something like this: \"python -m pip install --upgrade matplotlib\"";
if (($mpl_major == 3) && ($mpl_minor < 10)) {
	plan skip_all => $mpl_version_err_msg;
} elsif ($mpl_major < 3) {
	plan skip_all => $mpl_version_err_msg;
} elsif (($mpl_major == 3) && ($mpl_minor >= 10)) {
	$mpl_version_correct = 1;
} else {
	$mpl_version_correct = 1;
}

# --- Optional Dependency: matplotlib_venn (only needed by venn_proportional_area) ---
# This is NOT a hard dependency of the module, so the whole file is not skipped when
# it is missing; only the venn_proportional_area test below is skipped.
my $venn_command = "$PY -c \"import matplotlib_venn\" 2>&1";
qx/$venn_command/;
my $venn_available = ($? == 0) ? 1 : 0;

# ----------------------------------------------------
# --- If we reach this point, all dependencies are met ---

# Use Test::More's 'diag' to print the version numbers to the test harness output
# This is equivalent to Test2's 'note' and works with core modules.
diag('Dependencies Found:');
diag("  Python 3 Version: $python_version");
diag("  Matplotlib Version: $mpl_version");
diag($venn_available ? '  matplotlib_venn: found'
	: '  matplotlib_venn: NOT found (venn_proportional_area test skipped; install with "pip install matplotlib-venn")');
# File::Spec->tmpdir(), not a literal "/tmp": MSWin32 has no /tmp, so
# File::Temp dies with "Parent directory (\tmp\) does not exist" there.
# On unix this still resolves to /tmp, so the files land where they always did.
my $tmpdir = File::Spec->tmpdir;

# Where every figure in this file is written. The block below is generated from
# mpl.examples.pl by md2pod.pl, which rewrites that script's two spellings of an
# output file -- "output.images/x.png" and "/tmp/x.svg" -- into outfile('x.svg'),
# and rewrites the @output_files list at the end of the file to match. Before
# that the generated block carried ~50 hardcoded /tmp paths, which is the one
# thing CLAUDE.md forbids outright: they cannot work on Windows, and they were
# invisible on the smokers only because this file skips without python and
# matplotlib, which a Windows smoker rarely has.
sub outfile { return File::Spec->catfile( $tmpdir, $_[0] ) }

sub is_valid_svg { # mostly written by Gemini
	my ($filepath) = @_;
	my $expected_namespace = 'http://www.w3.org/2000/svg';
	# 1. Ensure the file exists
	unless (-f $filepath) {
		die "Error: $filepath either not found or not a file at $filepath\n";
	}
	# 2. Slurp the file content (base Perl method)
	# This reads the entire file into a scalar variable.
	local $/; 
	open my $fh, '<', $filepath or return 0;
	my $content = <$fh>;
	close $fh;
	# Pre-process content: Remove leading/trailing whitespace and collapse internal whitespace
	$content =~ s/^\s+|\s+$//g;
	$content =~ s/\s+/ /g;
	# 3. Check for the mandatory SVG root tag and Namespace
	# We look for: <svg ... xmlns="http://www.w3.org/2000/svg" ... >
	unless ($content =~ /<svg[^>]*xmlns\s*=\s*['"]$expected_namespace['"]/) {
		return 0;
	}
	# 4. Check for the closing root tag
	# This check helps catch files that are prematurely truncated (like the invalid example).
	unless ($content =~ /<\/svg>$/) {
		return 0;
	}
	unless ($content =~ m/\<dc:title\>.+<\/dc\:title\>/) {
		die "comment line not found for $filepath";
	}
	return 1;# All basic checks passed
}
dies_ok {
	plt({
		data => {
			A => 1
		},
		plot_type     => 'bar',
		output_file => "$tmpdir/dies_ok.svg",
		orientation   => 'blah' # should cause failure
	});
} '"plt" barplot dies when bar gets undefined options';
dies_ok {
	plt({
		plot_type => 'bar',
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" barplot dies when no data is defined';
dies_ok {
	plt({
		data => {
			A => 1
		},
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" barplot dies when no "plot_type" is defined';
dies_ok {
	plt({
		data => {
			A => [1,2,3]
		},
		plot_type     => 'hist',
		vmax          => 1,
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" hist dies when undefined option is used';
dies_ok {
	plt({
		data => {
			A => [1,2,3]
		},
		plot_type     => 'hist',
	});
} '"plt" hist dies when "output_file" is omitted';
dies_ok {
	plt({
		data => {
			A => [1,2,3]
		},
		execute       => 0,
		fh            => $python_available,
		plot_type     => 'hist',
	});
} '"plt" dies when it is given a scalar that is not a filehandle';
dies_ok {
	plt({
		plots         => [
			{
				plot_type     => 'violinplot',
			},
		],
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" dies when given a subplot that is missing {data}';
dies_ok {
	plt({
		plots         => [
			{
				data          => {},
				plot_type     => 'violinplot',
			},
		],
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" dies when a subplot is given an empty data hash';
dies_ok {
	plt({
		data => {},
		plot_type => 'violinplot',
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" dies when a single plot is given an empty data hash';
dies_ok {
	plt({
		data => [
			[
				[0,1,'c'],
				[2,3,'x']
			]
		],
		plot_type => 'plot',
		output_file => "$tmpdir/dies_ok.svg"
	});
} '"plt" dies when non-numeric values are given to "plot"';
my ($tfh, $tfname) = tempfile(DIR => $tmpdir, UNLINK => 1);
dies_ok {
	plt({
		data => {A => 1},
		fh          => $tfh,
		plot_type => 'bar',
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" dies when given a non-File::Temp object';
foreach my $numeric_arg ('cbpad', 'ncols', 'nrows', 'scale', 'scalex', 'scaley', 'ncol', 'nrow') {
	dies_ok {
		plt({
			$numeric_arg  => 'A',
			data          => [[0,1], [0,3]],
			plot_type     => 'imshow', # this plot_type actually has all of these options
			output_file => "$tmpdir/dies_ok.svg",
		});
	} '"plt" dies when "' . $numeric_arg . '" is non-numeric';
}
dies_ok {
	plt({
		data          => {A => [0,1], B => [0,3]},
		plot_type     => 'imshow', # this plot_type actually has all of these options
		output_file => "$tmpdir/dies_ok.svg",
	});
} '"plt" dies when "imshow" gets something besides an array (dies with better error)';
# Λέγω οὖν, μὴ ἀπώσατο ὁ θεὸς
sub linspace {    # mostly written by Grok
	my ( $start, $stop, $num, $endpoint ) = @_;   # endpoint means include $stop
	$num      = defined $num      ? int($num) : 50;    # Default to 50 points
	$endpoint = defined $endpoint ? $endpoint : 1; # Default to include endpoint
	return ()       if $num < 0;     # Return empty array for invalid num
	return ($start) if $num == 1;    # Return single value if num is 1
	my ( @result, $step );
	if ($endpoint) {
		$step = ( $stop - $start ) / ( $num - 1 ) if $num > 1;
		for my $i ( 0 .. $num - 1 ) {
			$result[$i] = $start + $i * $step;
		}
	} else {
	  $step = ( $stop - $start ) / $num;
	  for my $i ( 0 .. $num - 1 ) {
		   $result[$i] = $start + $i * $step;
	  }
	}
	return @result;
}

sub generate_normal_dist {
	my ( $mean, $std_dev, $size ) = @_;
	$size = defined $size ? int $size : 100;    # default to 100 points
	my @numbers;
	for ( 1 .. int( $size / 2 ) + 1 ) {         # Box-Muller transform
	  my $u1 = rand();
	  my $u2 = rand();
	  my $z0 = sqrt( -2.0 * log($u1) ) * cos( 2.0 * 3.141592653589793 * $u2 );
	  my $z1 = sqrt( -2.0 * log($u1) ) * sin( 2.0 * 3.141592653589793 * $u2 )
		 ;    # Scale and shift to match mean and std_dev
	  push @numbers, ( $z0 * $std_dev + $mean, $z1 * $std_dev + $mean );
	}    # Trim to exact size if needed
	@numbers = @numbers[ 0 .. $size - 1 ] if @numbers > $size;
	@numbers = map { sprintf '%.1f', $_ } @numbers;
	return \@numbers;
}

sub rand_between {
	my ( $min, $max ) = @_;
	return $min + rand( $max - $min );
}

# generate random numbers for ROC-like distributions
my @xw = linspace( 0.1, 1, 100 );
my @y  = map { 2 - 1 / $_ } @xw;
my $pi = atan2( 0, -1 );
my $x = generate_normal_dist( 100, 15, 3 * 10 );
my $y = generate_normal_dist( 85,  15, 3 * 10 );
my $z = generate_normal_dist( 106, 15, 3 * 10 );
my @x  = linspace( -2 * $pi, 2 * $pi, 100, 1 );
# File::Spec->tmpdir, not a literal "/tmp": this line is copied verbatim into
# t/01.all.tests.t, where a hardcoded /tmp is what took 0.312 down on Windows
# (File::Temp dies with "Parent directory (\tmp\) does not exist" there).
my $fh = File::Temp->new( DIR => File::Spec->tmpdir, SUFFIX => '.py', UNLINK => 0 );
plt({
	output_file => outfile('add.single.svg'),
	plot_type         => 'plot',
	data              => {
		'sin(2x)'       => [
			[@x],
			[map {sin(2*$_)} @x]
		]
	},
	title             => 'Multiple plots',
	set_options       => {
		'sin(2x)' => 'color = "green"'
	},
	add               => [
		{
			data              => {
				'sin(x)'       => [
					[@x],
					[map {sin($_)} @x]
				]
			},
			plot_type => 'plot',
			set_options => {
				'sin(x)'	=>  'color = "red", linestyle = "dashed"'
			}
		},
		{
			data              => {
				'cos(x)'       => [
					[@x],
					[map {cos($_)} @x]
				]
			},
			plot_type => 'plot',
			set_options => {
				'cos(x)'	=>  'color = "blue", linestyle = "dashed"'
			}
		},
	],
	fh => $fh,
	execute      => 0,
});
plt({
	data => {
		Clinical => [
		    [
		        [@xw],    # x
		        [@y]      # y
		    ],
		    [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ],
		    [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ]
		],
		HGI => [
		    [
		        [@xw],                            # x
		        [ map { 1.9 - 1.1 / $_ } @xw ]    # y
		    ],
		    [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ],
		    [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ]
		]
	},
	output_file => outfile('single.wide.svg'),
	plot_type         => 'wide',
	color             => {
		Clinical => 'blue',
		HGI      => 'green'
	},
	title        => 'Visualization of similar lines plotted together',
	fh => $fh,
	execute      => 0,
});
plt({
	data => [
		[
		    [@xw],    # x
		    [@y]      # y
		],
		[ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ],
		[ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ]
	],
	output_file => outfile('single.array.svg'),
	plot_type         => 'wide',
	color             => 'red',
	title             => 'Visualization of similar lines plotted together',
	fh => $fh,
	execute           => 0,
});
plt({
	plots => [
		{ # start first plot
			data => [
			  [
					[@xw],    # x
					[@y]      # y
			  ],
			  [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ],
			  [ [@xw], [ map { $_ + rand_between( -0.5, 0.5 ) } @y ] ]
			],
			plot_type => 'wide',
			color       => 'red',
			title       => 'Visualization of similar lines plotted together'
		}
	],
	output_file => outfile('wide.subplots.svg'),
	suptitle          => 'SubPlots',
	fh => $fh,
	execute           => 0,
});
pie({
	output_file => outfile('single.pie.svg'),
	data              => {                                 # simple hash
		Fri => 76,
		Mon => 73,
		Sat => 26,
		Sun => 11,
		Thu => 94,
		Tue => 93,
		Wed => 77
	},
	title        => 'Single Simple Pie',
	fh => $fh,
	execute      => 0,
});
plt({
	output_file => outfile('pie.svg'),
	plots             => [
		{
		    data => {
		        'Russian' => 106_000_000,    # Primarily European Russia
		        'German'  =>
		          95_000_000,    # Germany, Austria, Switzerland, etc.
		        'English' => 70_000_000,      # UK, Ireland, etc.
		        'French' => 66_000_000, # France, Belgium, Switzerland, etc.
		        'Italian'   => 59_000_000,    # Italy, Switzerland, etc.
		        'Spanish'   => 45_000_000,    # Spain
		        'Polish'    => 38_000_000,    # Poland
		        'Ukrainian' => 32_000_000,    # Ukraine
		        'Romanian'  => 24_000_000,    # Romania, Moldova
		        'Dutch'     => 22_000_000     # Netherlands, Belgium
		    },
		    plot_type => 'pie',
		    title       => 'Top Languages in Europe',
		    suptitle    => 'Pie in subplots',
		},
		{
		    data => {
		        'Russian' => 106_000_000,     # Primarily European Russia
		        'German'  =>
		          95_000_000,    # Germany, Austria, Switzerland, etc.
		        'English' => 70_000_000,      # UK, Ireland, etc.
		        'French' => 66_000_000, # France, Belgium, Switzerland, etc.
		        'Italian'   => 59_000_000,    # Italy, Switzerland, etc.
		        'Spanish'   => 45_000_000,    # Spain
		        'Polish'    => 38_000_000,    # Poland
		        'Ukrainian' => 32_000_000,    # Ukraine
		        'Romanian'  => 24_000_000,    # Romania, Moldova
		        'Dutch'     => 22_000_000     # Netherlands, Belgium
		    },
		    plot_type => 'pie',
		    title       => 'Top Languages in Europe',
		    autopct     => '%1.1f%%',
		},
		{
		    data => {
		        'United States'  => 86,
		        'United Kingdom' => 33,
		        'Germany'        => 29,
		        'France'         => 10,
		        'Japan'          => 7,
		        'Israel'         => 6,
		    },
		    title         => 'Chem. Nobels: swap text positions',
		    plot_type     => 'pie',
		    autopct       => '%1.1f%%',
		    pctdistance   => 1.25,
		    labeldistance => 0.6,
		}
	],
	fh => $fh,
	execute      => 0,
   set_figwidth  => 12,
	ncols        => 3,
});

# single plots are simple
plt({
        output_file => outfile('single.boxplot.svg'),
        data              => {                                     # simple hash
            E => [ 55,    @{$x}, 160 ],
            B => [ @{$y}, 140 ],

            #		A => @a
        },
        plot_type    => 'boxplot',
        title        => 'Single Box Plot: Specified Colors',
        colors       => { E => 'yellow', B => 'purple' },
        fh => $fh,
        execute      => 0,
});
plt({
	output_file => outfile('boxplot.svg'),
	execute           => 0,
	fh => $fh,
	plots             => [
		{
			data => {
			  A => [ 55, @{$z} ],
			  E => [ @{$y} ],
			  B => [ 122, @{$z} ],
			},
			title       => 'Simple Boxplot',
			ylabel      => 'ylabel',
			xlabel      => 'label',
			plot_type => 'boxplot',
			suptitle    => 'Boxplot examples'
		},
		{
			color => 'pink',
			data  => {
			  A => [ 55, @{$z} ],
			  E => [ @{$y} ],
			  B => [ 122, @{$z} ],
			},
			title       => 'Specify single color',
			ylabel      => 'ylabel',
			xlabel      => 'label',
			plot_type => 'boxplot'
		},
		{
		    colors => {
		        A => 'orange',
		        E => 'yellow',
		        B => 'purple'
		    },
		    data => {
		        A => [ 55, @{$z} ],
		        E => [ @{$y} ],
		        B => [ 122, @{$z} ],
		    },
		    title       => 'Specify set-specific color; showfliers = False',
		    ylabel      => 'ylabel',
		    xlabel      => 'label',
		    plot_type => 'boxplot',
		    showmeans   => 'True',
		    showfliers  => 'False',
		},
		{
		    colors => {
		        A => 'orange',
		        E => 'yellow',
		        B => 'purple'
		    },
		    data => {
		        A => [ 55, @{$z} ],
		        E => [ @{$y} ],
		        B => [ 122, @{$z} ],
		    },
		    title       => 'Specify set-specific color; showmeans = False',
		    ylabel      => 'ylabel',
		    xlabel      => 'label',
		    plot_type => 'boxplot',
		    showmeans   => 'False',
		},
		{
		    colors => {
		        A => 'orange',
		        E => 'yellow',
		        B => 'purple'
		    },
		    data => {
		        A => [ 55, @{$z} ],
		        E => [ @{$y} ],
		        B => [ 122, @{$z} ],
		    },
		    title       => 'Set-specific color; orientation = horizontal',
		    ylabel      => 'ylabel',
		    xlabel      => 'label',
		    orientation => 'horizontal',
		    plot_type => 'boxplot',
		},
		{
			colors => {
				A => 'orange',
				E => 'yellow',
				B => 'purple'
			},
			data => {
				A => [ 55, @{$z} ],
				E => [ @{$y} ],
				B => [ 122, @{$z} ],
			},
			title       => 'Notch = True',
			ylabel      => 'ylabel',
			xlabel      => 'label',
			notch       => 'True',
			plot_type => 'boxplot',
		},
		{
			colors => {
				A => 'orange',
				E => 'yellow',
				B => 'purple'
			},
			data => {
				A => [ 55, @{$z} ],
				E => [ @{$y} ],
				B => [ 122, @{$z} ],
			},
			title         => 'showcaps = False',
			ylabel        => 'ylabel',
			xlabel        => 'label',
			showcaps      => 'False',
			plot_type     => 'boxplot',
		},
	],
	ncols => 3,
	nrows => 3,
   set_figheight => 12,
   set_figwidth => 12
});
plt({
	output_file => outfile('single.violinplot.svg'),
	data              => {                                     # simple hash
		A => [ 55, @{$z} ],
		E => [ @{$y} ],
		B => [ 122, @{$z} ],
	},
	plot_type    => 'violinplot',
	title        => 'Single Violin Plot: Specified Colors',
	colors       => { E => 'yellow', B => 'purple', A => 'green' },
	fh => $fh,
	execute      => 0,
});
my @e = generate_normal_dist( 100, 15, 3 * 200 );
my @b = generate_normal_dist( 85,  15, 3 * 200 );
my @a = generate_normal_dist( 105, 15, 3 * 200 );
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('violin.svg'),
	plots             => [
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'violinplot',
		    title        => 'Basic',
		    xlabel       => 'xlabel',
		    set_figwidth => 12,
		    suptitle     => 'Violinplot'
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type => 'violinplot',
		    color       => 'red',
		    title       => 'Set Same Color for All',
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type => 'violinplot',
		    colors      => {
		        E => 'yellow',
		        B => 'black'
		    },
		    title => 'Color by Key',
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    orientation => 'horizontal',
		    plot_type => 'violinplot',
		    colors      => {
		        E => 'yellow',
		        B => 'black'
		    },
		    title => 'Horizontal orientation',
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    whiskers    => 0,
		    plot_type => 'violinplot',
		    colors      => {
		        E => 'yellow',
		        B => 'black'
		    },
		    title => 'Whiskers off',
		},
	],
	ncols => 3,
	nrows => 2,
});
plt({
	data              => { # simple hash
		Fri => 76,
		Mon => 73,
		Sat => 26,
		Sun => 11,
		Thu => 94,
		Tue => 93,
		Wed => 77
	},
	execute      => 0,
	fh           => $fh,
	output_file => outfile('single.barplot.svg'),
	plot_type    => 'bar',
	title        => 'Customer Calls by Days',
	xlabel       => '# of Days',
	ylabel       => 'Count',
});
plt({
	data => {
		E => @e,
		B => @b,
	},
	execute           => 0,
	fh => $fh,
	output_file => outfile('single.hexbin.svg'),
	plot_type         => 'hexbin',
	set_figwidth      => 12,
	title             => 'Simple Hexbin',
});
plt({
	output_file => outfile('single.hist2d.svg'),
	data              => {
		E => @e,
		B => @b
	},
	plot_type    => 'hist2d',
	title        => 'title',
	execute      => 0,
	fh => $fh,
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('hexbin.svg'),
	plots             => [
		{
			data => {
			E => @e,
			B => @b
			},
			plot_type    => 'hexbin',
			title        => 'Simple Hexbin',
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type => 'hexbin',
		    title       => 'colorbar logscale',
		    cb_logscale => 1
		},
		{
		    cmap => 'jet',
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'cmap is jet',
		    xlabel       => 'xlabel',
		},
		 {
		    data => {
		        E => @e,
		        B => @b
		    },
		    key_order    => ['E', 'B'],
		    plot_type    => 'hexbin',
		    title        => 'Switch axes with key_order',
		},
		 {
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'vmax set to 25',
		    vmax         => 25
		},
		 {
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'vmin set to -4',
		    vmin         => -4
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'mincnt set to 7',
		    mincnt       => 7
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'xbins set to 9',
		    xbins        => 9
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'ybins set to 9',
		    ybins        => 9
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'marginals = 1',
		    marginals    => 1
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'xscale_hexbin = 1',
		    xscale_hexbin => 'log'
		},
		{
		    data => {
		        E => @e,
		        B => @b
		    },
		    plot_type    => 'hexbin',
		    title        => 'yscale_hexbin = 1',
		    yscale_hexbin => 'log'
		},
	],
	ncols        => 4,
	nrows        => 3,
	scale        => 5,
	suptitle     => 'Various Changes to Standard Hexbin: All data is the same'
});
my $epsilon = 10**-7;
my (%set_opt, %d);
my $i = 0;
foreach my $interval (
	[-2*$pi, -$pi],
	[-$pi, 0],
	[0, $pi],
	[$pi, 2*$pi]
) {
	my @th = linspace($interval->[0] + $epsilon, $interval->[1] - $epsilon, 99, 0);
	@{ $d{csc}{$i}[0] } = @th;
	@{ $d{csc}{$i}[1] } = map { 1/sin($_) } @th;
	@{ $d{cot}{$i}[0] } = @th;
	@{ $d{cot}{$i}[1] } = map { cos($_)/sin($_) } @th;
	if ($i == 0) {
		$set_opt{csc}{$i} = 'color = "red", label = "csc(θ)"';
		$set_opt{cot}{$i} = 'color = "violet", label = "cot(θ)"';
	} else {
		$set_opt{csc}{$i} = 'color = "red"';
		$set_opt{cot}{$i} = 'color = "violet"';
	}
	$i++;
}
$i = 0;
foreach my $interval (
	[-2 * $pi, -1.5 * $pi],
	[-1.5*$pi, -0.5*$pi],
	[-0.5*$pi, 0.5 * $pi],
	[0.5 * $pi, 1.5 * $pi],
	[1.5 * $pi, 2 * $pi]
) {
	my @th = linspace($interval->[0] + $epsilon, $interval->[1] - $epsilon, 99, 0);
	@{ $d{sec}{$i}[0] } = @th;
	@{ $d{sec}{$i}[1] } = map { 1/cos($_) } @th;
	if ($i == 0) {
		$set_opt{sec}{$i} = 'color = "blue", label = "sec(θ)"';
		$set_opt{tan}{$i} = 'color = "green", label = "tan(θ)"';
	} else {
		$set_opt{sec}{$i} = 'color = "blue"';
		$set_opt{tan}{$i} = 'color = "green"';
	}
	@{ $d{tan}{$i}[0] } = @th;
	@{ $d{tan}{$i}[1] } = map { sin($_)/cos($_) } @th;
	$i++;
}
mkdir 'output.images' unless -d 'output.images';
my $xticks = "[-2 * $pi, -3 * $pi / 2, -$pi, -$pi / 2, 0, $pi / 2, $pi, 3 * $pi / 2, 2 * $pi"
		. '], [r\'$-2\pi$\', r\'$-3\pi/2$\', r\'$-\pi$\', r\'$-\pi/2$\', r\'$0$\', r\'$\pi/2$\', r\'$\pi$\', r\'$3\pi/2$\', r\'$2\pi$\']';
my ($min, $max) = (-9,9);
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('plots.svg'),
	plots         => [
	{ # sin
		data          => {
			'sin(θ)' => [
				[@x],
				[map {sin($_)} @x]
			]
		},
		plot_type     => 'plot',
		set_options => {
			'sin(θ)' => 'color = "orange"'
		},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		xlabel        => 'θ',
		ylabel        => 'sin(θ)',
	},
	{ # sin
		data          => {
			'cos(θ)' => [
				[@x],
				[map {cos($_)} @x]
			]
		},
		plot_type     => 'plot',
		set_options => {
			'cos(θ)' => 'color = "black"'
		},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		xlabel        => 'θ',
		ylabel        => 'cos(θ)',
	},
	{ # csc
		data          => $d{csc},
		plot_type     => 'plot',
		set_options => $set_opt{csc},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		set_ylim      => "$min,$max",
		show_legend => 0,
		vlines        => [ # asymptotes
			"-2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"-$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"0, $min, $max, color = 'gray', linestyle = 'dashed'",
			"$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
		],
		xlabel        => 'θ',
		ylabel        => 'csc(θ)',
	},
	{ # sec
		data          => $d{sec},
		plot_type     => 'plot',
		set_options => $set_opt{sec},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		set_ylim      => "$min,$max",
		show_legend => 0,
		vlines        => [ # asymptotes
			"-1.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"-.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			".5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"1.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
#			"2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
		],
		xlabel        => 'θ',
		ylabel        => 'sec(θ)',
	},
		{ # csc
		data          => $d{cot},
		plot_type     => 'plot',
		set_options => $set_opt{cot},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		set_ylim      => "$min,$max",
		show_legend => 0,
		vlines        => [ # asymptotes
			"-2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"-$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"0, $min, $max, color = 'gray', linestyle = 'dashed'",
			"$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
		],
		xlabel        => 'θ',
		ylabel        => 'cot(θ)',
	},
	{ # sec
		data          => $d{tan},
		plot_type     => 'plot',
		set_options => $set_opt{tan},
		set_xticks    => $xticks,
		set_xlim      => "-2*$pi, 2*$pi",
		set_ylim      => "$min,$max",
		show_legend => 0,
		vlines        => [ # asymptotes
			"-1.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"-.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			".5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
			"1.5*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
#			"2*$pi, $min, $max, color = 'gray', linestyle = 'dashed'",
		],
		xlabel        => 'θ',
		ylabel        => 'tan(θ)',
	},
	], # end
	ncols        => 2,
	nrows        => 3,
	set_figwidth => 8,
	suptitle     => 'Basic Trigonometric Functions'
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('plot.single.svg'),
	data              => {
		'sin(x)' => [
			[@x],                     # x
			[ map { sin($_) } @x ]    # y
		],
		'cos(x)' => [
		 	[@x],                     # x
		 	[ map { cos($_) } @x ]    # y
		],
	},
	plot_type => 'plot',
	title       => 'simple plot',
	set_xticks  =>
	"[-2 * $pi, -3 * $pi / 2, -$pi, -$pi / 2, 0, $pi / 2, $pi, 3 * $pi / 2, 2 * $pi"
	 . '], [r\'$-2\pi$\', r\'$-3\pi/2$\', r\'$-\pi$\', r\'$-\pi/2$\', r\'$0$\', r\'$\pi/2$\', r\'$\pi$\', r\'$3\pi/2$\', r\'$2\pi$\']',
	set_options => {    # set options overrides global settings
		'sin(x)' => 'color="blue", linewidth=2',
		'cos(x)' => 'color="red",  linewidth=2'
	}
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('plot.single.arr.svg'),
	data              => [
		[
			[@x],                     # x
			[ map { sin($_) } @x ]    # y
		],
		[
		 	[@x],                     # x
		 	[ map { cos($_) } @x ]    # y
		],
	],
	plot_type => 'plot',
	title       => 'simple plot',
	set_xticks  =>
	"[-2 * $pi, -3 * $pi / 2, -$pi, -$pi / 2, 0, $pi / 2, $pi, 3 * $pi / 2, 2 * $pi"
	 . '], [r\'$-2\pi$\', r\'$-3\pi/2$\', r\'$-\pi$\', r\'$-\pi/2$\', r\'$0$\', r\'$\pi/2$\', r\'$\pi$\', r\'$3\pi/2$\', r\'$2\pi$\']',
	set_options => [    # set options overrides global settings; indices match data array
		'color="blue", linewidth=2, label = "sin(x)"', # labels aren't added automatically when using array here
		'color="red",  linewidth=2, label = "cos(x)"'
	],
});
plt({
	fh => $fh,
	execute     => 0,
	output_file => outfile('plot.y.only.svg'),
	data        => {    # y values only: x is 0, 1, 2, ... for each
		'1cka' => [ 0.86, 0.85, 0.85, 0.85, 0.85 ],
		'1ckb' => [ 0.81, 0.8,  0.79, 0.78, 0.77 ],
		'1d4t' => [ 0.92, 0.92, 0.92, 0.92, 0.91 ],
	},
	plot_type => 'plot',
	title     => 'y values only',
	xlabel    => 'index',
	ylabel    => 'score',
	set_xticks => '[0, 1, 2, 3, 4]',
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('barplots.svg'),
	plots             => [
		{    # simple plot
			data => {    # simple hash
				Fri => 76,
				Mon => 73,
				Sat => 26,
				Sun => 11,
				Thu => 94,
				Tue => 93,
				Wed => 77
		    },
		    plot_type => 'bar',
		    key_order =>
		      [ 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' ],
		    suptitle => 'Types of Plots',    # applies to all
		    color    => [
		        'red',  'orange', 'yellow', 'green',
		        'blue', 'indigo', 'fuchsia'
		    ],
		    edgecolor     => 'black',
		    set_figwidth  => 40 / 1.5,       # applies to all plots
		    set_figheight => 30 / 2,         # applies to all plots
		    title         => 'bar: Rejections During Job Search',
		    xlabel        => 'Day of the Week',
		    ylabel        => 'No. of Rejections'
		},
		{                                    # grouped bar plot
			 plot_type => 'bar',
			 data        => {
				  1941 => {
				      UK      => 6.6,
				      US      => 6.2,
				      USSR    => 17.8,
				      Germany => 26.6
				  },
				  1942 => {
				      UK      => 7.6,
				      US      => 26.4,
				      USSR    => 19.2,
				      Germany => 29.7
				  },
				  1943 => {
				      UK      => 7.9,
				      US      => 61.4,
				      USSR    => 22.5,
				      Germany => 34.9
				  },
				  1944 => {
				      UK      => 7.4,
				      US      => 80.5,
				      USSR    => 27.0,
				      Germany => 31.4
				  },
				  1945 => {
				      UK      => 5.4,
				      US      => 83.1,
				      USSR    => 25.5,
				      Germany => 11.2    #Rapid decrease due to war's end
				  },
			 },
			 stacked => 0,
			 title   => 'Hash of Hash Grouped Unstacked Barplot',
			 xlabel  => 'r"$\it{anno}$ $\it{domini}$"',             # italic
			 ylabel  => 'Military Expenditure (Billions of $)'
		},
		{    # grouped bar plot
			 plot_type => 'bar',
			 data        => {
				  1941 => {
				      UK      => 6.6,
				      US      => 6.2,
				      USSR    => 17.8,
				      Germany => 26.6
				  },
				  1942 => {
				      UK      => 7.6,
				      US      => 26.4,
				      USSR    => 19.2,
				      Germany => 29.7
				  },
				  1943 => {
				      UK      => 7.9,
				      US      => 61.4,
				      USSR    => 22.5,
				      Germany => 34.9
				  },
				  1944 => {
				      UK      => 7.4,
				      US      => 80.5,
				      USSR    => 27.0,
				      Germany => 31.4
				  },
				  1945 => {
				      UK      => 5.4,
				      US      => 83.1,
				      USSR    => 25.5,
				      Germany => 11.2    #Rapid decrease due to war's end
				  },
			 },
			 stacked => 1,
			 title   => 'Hash of Hash Grouped Stacked Barplot',
			 xlabel  => 'r"$\it{anno}$ $\it{domini}$"',           # italic
			 ylabel  => 'Military Expenditure (Billions of $)'
		},
		{ # grouped barplot: arrays indicate Union, Confederate which must be specified in options hash
			 data =>
				{ # 4th plot: arrays indicate Union, Confederate which must be specified in options hash
				  'Antietam'         => [ 12400, 10300 ],
				  'Gettysburg'       => [ 23000, 28000 ],
				  'Chickamauga'      => [ 16000, 18000 ],
				  'Chancellorsville' => [ 17000, 13000 ],
				  'Wilderness'       => [ 17500, 11000 ],
				  'Spotsylvania'     => [ 18000, 12000 ],
				  'Cold Harbor'      => [ 12000, 5000 ],
				  'Shiloh'           => [ 13000, 10700 ],
				  'Second Bull Run'  => [ 10000, 8000 ],
				  'Fredericksburg'   => [ 12600, 5300 ],
				},
			 plot_type => 'barh',
			 color       => [ 'blue', 'gray' ]
			 ,    # colors match indices of data arrays
			 label => [ 'North', 'South' ]
			 ,    # colors match indices of data arrays
			 xlabel => 'Casualties',
			 ylabel => 'Battle',
			 title  => 'barh: hash of array'
		},
		{        # 5th plot: barplot with groups
			 data => {
				  1942 => [ 109867, 310000,  7700000 ],    # US, Japan, USSR
				  1943 => [ 221111, 440000,  9000000 ],
				  1944 => [ 318584, 610000,  7000000 ],
				  1945 => [ 318929, 1060000, 3000000 ],
			 },
			 color => [ 'blue', 'pink', 'red' ]
			 ,    # colors match indices of data arrays
			 label => [ 'USA', 'Japan', 'USSR' ]
			 ,    # colors match indices of data arrays
			 'log'       => 1,
			 title       => 'grouped bar: Casualties in WWII',
			 ylabel      => 'Casualties',
			 plot_type => 'bar'
		},
		{        # nuclear weapons barplot
			 plot_type => 'bar',
			 color       => 'red',
			 data        => {
				  'USA'         => 5277,    # FAS Estimate
				  'Russia'      => 5449,    # FAS Estimate
				  'UK'          => 225,     # Consistent estimate
				  'France'      => 290,     # Consistent estimate
				  'China'       => 600,     # FAS Estimate
				  'India'       => 180,     # FAS Estimate
				  'Pakistan'    => 130,     # FAS Estimate
				  'Israel'      => 90,      # FAS Estimate
				  'North Korea' => 50,      # FAS Estimate
			 },
			 edgecolor => 'blue',
			 label     => 'labelXXX',
			 title     => 'Simple hash for barchart with yerr',
			 xlabel    => 'Country',
			 yerr      => {
				  'USA'         => [ 15,  29 ],
				  'Russia'      => [ 199, 1000 ],
				  'UK'          => [ 15,  19 ],
				  'France'      => [ 19,  29 ],
				  'China'       => [ 200, 159 ],
				  'India'       => [ 15,  25 ],
				  'Pakistan'    => [ 15,  49 ],
				  'Israel'      => [ 90,  50 ],
				  'North Korea' => [ 10,  20 ],
			 },
			 ylabel    => '# of Nuclear Warheads',
			 linewidth => 2,
			 'log'     => 'True',                    #	linewidth				=> 1,
		}
	],
	ncols => 3,
	nrows => 4
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('single.hist.svg'),
	data              => {
		E => @e,
		B => @b,
		A => @a,
	},
	plot_type         => 'hist'
});
plt({
	fh => $fh,
	execute           => 0,
	output_file => outfile('histogram.svg'),
   set_figwidth => 15,
   suptitle          => 'hist Examples',
	plots             => [
		{ # 1st subplot
		    data => {
		        E => @e,
		        B => @b,
		        A => @a,
		    },
		    plot_type => 'hist',
		    alpha       => 0.25,
		    bins        => 50,
		    title       => 'alpha = 0.25',
		    color       => {
		        B => 'Black',
		        E => 'Orange',
		        A => 'Yellow',
		    },
		    scatter => '['
		      . join( ',', 22 .. 44 ) . '],['  # x coords
		      . join( ',', 22 .. 44 )          # y coords
		      . '], label = "scatter"',
		    xlabel   => 'Value',
		    ylabel   => 'Frequency',
		},
		{ # 2nd subplot
		    data => {
				E => @e,
				B => @b,
				A => @a,
		    },
		    plot_type => 'hist',
		    alpha       => 0.75,
		    bins        => 50,
		    title       => 'alpha = 0.75',
		    color       => {
		        B => 'Black',
		        E => 'Orange',
		        A => 'Yellow',
		    },
		    xlabel   => 'Value',
		    ylabel   => 'Frequency',
		},
		{ # 3rd subplot
			add               => [ # add secondary plots/graphs/methods
			{ # 1st additional plot/graph
				data              => {
					'Gaussian'       => [
						[40..150],
						[map {150 * exp(-0.5*($_-100)**2)} 40..150]
					]
				},
				plot_type => 'plot',
				set_options => {
					'Gaussian' =>  'color = "red", linestyle = "dashed"'
				}
			}
			],
		   data => {
		        E => @e,
		        B => @b,
		        A => @a,
		    },
		    plot_type => 'hist',
		    alpha       => 0.75,
		    bins        => {
		        A => 10,
		        B => 25,
		        E => 50
		    },
		    title => 'Varying # of bins',
		    color => {
		        B => 'Black',
		        E => 'Orange',
		        A => 'Yellow',
		    },
		    xlabel       => 'Value',
		    ylabel       => 'Frequency',
		},
		{# 4th subplot
		    data => {
		        E => @e,
		        B => @b,
		        A => @a,
		    },
		    plot_type => 'hist',
		    alpha       => 0.75,
		    color       => {
		        B  => 'Black',
		        E => 'Orange',
		        A => 'Yellow',
		    },
		    orientation  => 'horizontal',    # assign x and y labels smartly
		    title        => 'Horizontal orientation',
		    ylabel       => 'Value',
		    xlabel       => 'Frequency',
		},
	],
	ncols => 3,
	nrows => 2,
});
scatter({
	fh            => $fh,
	data          => {
		X => [@x],
		Y => [map {sin($_)} @x]
	},
	execute       => 0,
	output_file => outfile('single.scatter.svg'),
});
plt({
	fh                => $fh,
	output_file     => outfile('scatterplots.svg'),
	execute           => 0,
	nrows             => 2,
	ncols             => 3,
	set_figheight     => 8,
	set_figwidth      => 16,
	suptitle          => 'Scatterplot Examples',            # applies to all
	plots             => [
		{    # single-set scatter; no label
			data => {
				X => @e,    # x-axis
				Y => @b,    # y-axis
				Z => @a     # color
			},
			title     => '"Single Set Scatterplot: Random Distributions"',
			color_key => 'Z',
			set_options => 'marker = "v"'
			, # arguments to ax.scatter: there's only 1 set, so "set_options" is a scalar
			text        => [ '100, 100, "text1"', '100, 100, "text2"', ],
			plot_type => 'scatter',
		},
		{     # multiple-set scatter, labels are "X" and "Y"
			data => {
				X => {    # 1st data set; label is "X"
					A => @a,    # x-axis
					B => @b,    # y-axis
				},
				W => {    # 2nd data set; label is "Y"
					A => generate_normal_dist( 100, 15, 210 ),    # x-axis
					B => generate_normal_dist( 100, 15, 210 ),    # y-axis
				}
			},
			plot_type     => 'scatter',
			title         => 'Multiple Set Scatterplot',
			set_options =>
			{    # arguments to ax.scatter, for each set in data
			  X => 'marker = ".", color = "red"',
			  W => 'marker = "d", color = "green"'
			},
		},
		{ # multiple-set scatter, labels are "X" and "Y"
			data => {    # 8th plot,
				X => {    # 1st data set; label is "X"
					A => @e,    # x-axis
					B => @b,    # y-axis
				},
				Y => {    # 2nd data set; label is "Y"
					A => generate_normal_dist( 100, 15, 210 ),    # x-axis
					B => generate_normal_dist( 100, 15, 210 ),    # y-axis
				},
			},
			plot_type     => 'scatter',
			title         => 'Multiple Set Scatter w/ colorbar',
			set_options => {    # arguments to ax.scatter, for each set in data
				X => 'marker = "."',
				Y => 'marker = "d"'     # diamond
			},
		}
	]
});
my @imshow_data;
foreach my $i (0..360) {
	foreach my $j (0..360) {
		push @{ $imshow_data[$i] }, sin($i * $pi/180)*cos($j * $pi/180);
	}
}
imshow(
	data          => \@imshow_data,
	execute       => 0,
   fh            => $fh,
	output_file => outfile('imshow.single.svg'),
	set_xlim      => '0, ' . scalar @imshow_data,
	set_ylim      => '0, ' . scalar @imshow_data,
);
plt({
	plots  => [
		{
			data => \@imshow_data,
			plot_type         => 'imshow',
			set_xlim          => '0, ' . scalar @imshow_data,
			set_ylim          => '0, ' . scalar @imshow_data,
			title             => 'basic',
		},
		{
			cblabel           => 'sin(x) * cos(x)',
			data => \@imshow_data,
			plot_type         => 'imshow',
			set_xlim          => '0, ' . scalar @imshow_data,
			set_ylim          => '0, ' . scalar @imshow_data,
			title             => 'cblabel',
		},
		{
			cblabel           => 'sin(x) * cos(x)',
			cblocation        => 'left',
			data              => \@imshow_data,
			plot_type         => 'imshow',
			set_xlim          => '0, ' . scalar @imshow_data,
			set_ylim          => '0, ' . scalar @imshow_data,
			title             => 'cblocation = left',
		},
		{
			cblabel           => 'sin(x) * cos(x)',
			data              => \@imshow_data,
			add               => [ # add secondary plots
			{ # 1st additional plot
				data              => {
					'sin(x)'       => [
						[0..360],
						[map {180 + 180*sin($_ * $pi/180)} 0..360]
					],
					'cos(x)'       => [
						[0..360],
						[map {180 + 180*cos($_ * $pi/180)} 0..360]
					],
				},
				plot_type => 'plot',
				set_options => {
					'sin(x)'	=>  'color = "red", linestyle = "dashed"',
					'cos(x)'	=>  'color = "blue", linestyle = "dashed"',
				}
			}
			],
			plot_type         => 'imshow',
			set_xlim          => '0, ' . scalar @imshow_data,
			set_ylim          => '0, ' . scalar @imshow_data,
			title             => 'auxiliary plots',
		},
	],
	execute         => 0,
   fh              => $fh,
	output_file   => outfile('imshow.multiple.svg'),
	ncols           => 2,
	nrows           => 2,
	set_figheight   => 6*3,# 4.8
	set_figwidth    => 6*4 # 6.4
});
# https://labs.chem.ucsb.edu/zakarian/armen/11---bonddissociationenergy.pdf
my %bond_dissociation = (
	Br =>  {
	  Br =>  193
	},
	C  =>  {
		Br =>  276,	C  =>  347,	Cl =>  339,	F   => 485,	H  =>  413,	I  =>  240,
		N  =>  305,	O  =>  358,	S  =>  259
	},
	Cl =>  {
		Br =>  218,	Cl =>  239
	},
	F =>   {
		I => 280, Br =>  237, Cl  => 253, F   => 154
	},
	H  =>  {
		Br =>  363,	Cl =>  427,	F  =>  565,	H   => 432,	I   => 295
	},
	I  =>  {
		Br  => 175,	Cl =>  208,	I  =>  149
	},
	N  =>  {
		Br =>  243,	Cl  => 200,	F   => 272,	H  =>  391,	N  =>  160, O  =>  201
	},
	O =>   {
		Cl =>  203, F  =>  190,	H  =>  467,	I  =>  234,	O  =>  146
	},
	S  =>  {
		Br => 218,	Cl => 253,	F  => 327,	H  => 347,	S  => 266
	},
	Si => {
		C  => 360, H  => 393, O  => 452,	Si => 340
	}
);
colored_table({
	'cblabel'     => 'kJ/mol',
	col_labels    => ['H', 'F', 'Cl', 'Br', 'I'],
	data          => \%bond_dissociation,
	execute       => 0,
	fh            => $fh,
	mirror        => 1,
	output_file => outfile('single.tab.svg'),
	row_labels    => ['H', 'F', 'Cl', 'Br', 'I'],
	show_numbers=> 1,
	set_title     => 'Bond Dissociation Energy'
});
plt({
	execute       => 0,
	fh            => $fh,
	output_file => outfile('single.bonds.svg'),
	plots         => [
		{
			data          => \%bond_dissociation,
			plot_type     => 'colored_table',
			set_title     => 'No other options'
		},
		{
			data          => \%bond_dissociation,
			cblabel       => 'Average Dissociation Energy (kJ/mol)',
			col_labels    => ['H', 'C', 'N', 'O', 'F', 'Si', 'S', 'Cl', 'Br', 'I'],
			mirror        => 1,
			plot_type     => 'colored_table',
			row_labels    => ['H', 'C', 'N', 'O', 'F', 'Si', 'S', 'Cl', 'Br', 'I'],
			show_numbers=> 1,
			set_title     => 'Showing numbers and mirror with defined order'
		},
		{
			data          => \%bond_dissociation,
			cblabel       => 'Average Dissociation Energy (kJ/mol)',
			col_labels    => ['H', 'C', 'N', 'O', 'F', 'Si', 'S', 'Cl', 'Br', 'I'],
			mirror        => 1,
			plot_type     => 'colored_table',
			row_labels    => ['H', 'C', 'N', 'O', 'F', 'Si', 'S', 'Cl', 'Br', 'I'],
			show_numbers=> 1,
			set_title     => 'Set undefined color to white',
			undef_color => 'white'
		}
	],
	ncols         => 3,
	set_figwidth  => 14,
	suptitle      => 'Colored Table options'
});
plt({
	plot_type     => 'plot',
	data          => {
		'expo' => [
			[@x],
			[map { 1 + 1 / ( $_**2 + 1) } @x]
		]
	},
	execute       => 0,
	fh            => $fh,
	hlines        => "1,$x[0],$x[-1], linestyles = 'dashed'",
	output_file => outfile('hlines.svg'),
	set_xlim      => "$x[0],$x[-1]",
	show_legend => 0
});
plt({
	cbpad       => 0.01,          # default 0.05 is too big
	data        => [              # imshow gets a 2D array
		[' ', ' ', ' ', ' ', 'G'], # bottom
		['S', 'I', 'T', 'E', 'H'], # top
	],
	execute     => 0,
	fh          => $fh,
	plot_type => 'imshow',
	stringmap   => {
		'H' => 'Alpha helix',
		'B' => 'Residue in isolated β-bridge',
		'E' => 'Extended strand, participates in β ladder',
		'G' => '3-helix (3/10 helix)',
		'I' => '5 helix (pi helix)',
		'T' => 'hydrogen bonded turn',
		'S' => 'bend',
		' ' => 'Loops and irregular elements'
	},
	output_file => outfile('dssp.single.svg'),
	scalex        => 2.4,
	set_ylim      => '0, 1',
	title         => 'Dictionary of Secondary Structure in Proteins (DSSP)',
	xlabel        => 'xlabel',
	ylabel        => 'ylabel'
});
plt({
	cbpad       => 0.01,          # default 0.05 is too big
	plots       => [
		{ # 1st plot
			data 	=> [
				[' ', ' ', ' ', ' ', 'G'], # bottom
				['S', 'I', 'T', 'E', 'H'], # top
			],
			plot_type => 'imshow',
			set_xticklabels=> '[]', # remove x-axis labels
			set_ylim    => '0, 1',
			stringmap   => {
				'H' => 'Alpha helix',
				'B' => 'Residue in isolated β-bridge',
				'E' => 'Extended strand, participates in β ladder',
				'G' => '3-helix (3/10 helix)',
				'I' => '5 helix (pi helix)',
				'T' => 'hydrogen bonded turn',
				'S' => 'bend',
				' ' => 'Loops and irregular elements'
			},
			title         => 'top plot',
			ylabel        => 'ylabel'
		},
		{ # 2nd plot
			data 	=> [
				[' ', ' ', ' ', ' ', 'G'], # bottom
				['S', 'I', 'T', 'E', 'H'], # top
			],
			plot_type => 'imshow',
			set_ylim    => '0, 1',
			stringmap   => {
				'H' => 'Alpha helix',
				'B' => 'Residue in isolated β-bridge',
				'E' => 'Extended strand, participates in β ladder',
				'G' => '3-helix (3/10 helix)',
				'I' => '5 helix (pi helix)',
				'T' => 'hydrogen bonded turn',
				'S' => 'bend',
				' ' => 'Loops and irregular elements'
			},
			title         => 'bottom plot',
			xlabel        => 'xlabel',
			ylabel        => 'ylabel'
		}
	],
	execute           => 0,
	fh                => $fh,
	nrows             => 2,
	output_file     => outfile('dssp.multiple.svg'),
	scalex            => 2.4,
	shared_colorbar => [0,1], # plots 0 and 1 share a colorbar
	suptitle          => 'Dictionary of Secondary Structure in Proteins (DSSP)',
});
my @plots = ({
	data => {
			'sin' => [map {sin($_ * 3.14159265/180)} 0..360],
			'cos' => [map {cos($_ * 3.14159265/180)} 0..360]
		},
	plot_type => 'hist2d',
	cbpad       => 0.001,
	title       => 'pad = 0.001'
});
for (my $pad = 0.01; $pad <= 0.09; $pad += 0.03) {
	push @plots, {
		data => {
			'sin' => [map {sin($_ * 3.14159265/180)} 0..360],
			'cos' => [map {cos($_ * 3.14159265/180)} 0..360]
		},
		plot_type => 'hist2d',
		cbpad       => $pad,
		title       => "pad = $pad"
	};
}
plt(
	execute       => 0,
	fh            => $fh,
	output_file => outfile('hist2d.pads.svg'),
	plots         => \@plots,
	ncols         => 2,
	nrows         => 2,
	scale         => 2
);

my @t;
for (my $t = 0.01; $t <= 10; $t += 0.01) {
	push @t, $t;
}
plt(
	execute       => 0,
	fh            => $fh,
	data          => [
		[ # plot 0
			[@t],              # x coordinates
			[map {sin($_)} @t] # y coordinates
		],
		[ # plot 1
			[@t],
			[map {exp($_)} @t]
		]
	],
	output_file => outfile('twinx.arr.svg'),
	plot_type     => 'plot',
	set_options => [
		'color = "blue"', # plot 0
		'color = "red"'   # plot 1
	],
	tick_params => 'axis = "y", labelcolor = "blue"',
	ylabel      => '"sin", color="blue"', # applies to base ax object
	twinx_args    => {
		1 => { # automatically knows that plot 1 is twinned on x
			tick_params => 'axis = "y", labelcolor = "red"',
			ylabel      => '"exp", color="red"',
		}
	},
);
plt(
	execute       => 0,
	fh            => $fh,
	data          => {
		'sin' => [ # plot 0
			[@t],              # x coordinates
			[map {sin($_)} @t] # y coordinates
		],
		'exp' => [ # plot 1
			[@t],
			[map {exp($_)} @t]
		]
	},
	output_file => outfile('twinx.hash.svg'),
	plot_type     => 'plot',
	set_options => {
		'sin' => 'color = "blue"',
		'exp' => 'color = "red"'
	},
	tick_params => 'axis = "y", labelcolor = "blue"',
	ylabel      => '"sin", color="blue"', # applies to base ax object
	twinx_args    => {
		'exp' => { # automatically knows that plot is twinx
			tick_params => 'axis = "y", labelcolor = "red"',
			ylabel      => '"exp", color="red"',
		}
	},
);
plt({
	fh                => $fh,
	execute           => 0,
	plots => [
		{
			color        => {
				A => 'red', B => 'green', C => 'blue'
			},
			data => {
				A => 1, B => 2, C => 3
			},
			plot_type     => 'bar'
		},
		{
			color        => {
				A => 'red', B => 'green', C => 'blue'
			},
			data => {
				A => 1, B => 2, C => 3
			},
			plot_type     => 'barh'
		},
	],
	ncols         => 2,
	output_file => outfile('key.colors.bar.svg'),
});
bar({
	execute => 0,
	fh      => $fh,
	data => {
		A => 1, B => 2,
	},
	output_file => outfile('bar.sub.svg')
});
bar({
	execute => 0,
	fh      => $fh,
	data => {
		C => 3, D => 4
	},
	output_file => outfile('bar.sub.self.svg')
});
barh({
	execute => 0,
	fh      => $fh,
	data => {
		A => 1, B => 2,
	},
	output_file => outfile('barh.sub.svg')
});
boxplot({
	execute => 0,
	fh      => $fh,
	data => {
		A => [0..9]
	},
	output_file => outfile('boxplot.sub.svg')
});
hexbin({
	execute => 0,
	fh      => $fh,
	data => {
		A => [0..9],
		B => [0..9]
	},
	output_file => outfile('hexbin.sub.svg')
});
hist({
	execute => 0,
	fh      => $fh,
	data => {
		A => [0..9]
	},
	output_file => outfile('hist.sub.svg')
});
hist2d({
	execute => 0,
	fh      => $fh,
	data => {
		A => [0..9],
		B => [0..9]
	},
	output_file => outfile('hist2d.sub.svg')
});
plot({
	execute => 0,
	fh      => $fh,
	data => [
		[
			[0,1],
			[2,3]
		]
	],
	output_file => outfile('plot.sub.svg')
});
bar({
	output_file => outfile('newline_fail.svg'),
	execute       => 0,
	fh            => $fh,
	data          => {
		'P A'  => 10,
		"P\nB" => 20, # <--- This newline breaks the Python script
	},
});
plt({
	data          => {
		A => [1..9],
		B => [1..9]
	},
	execute       => 0,
	fh            => $fh,
	logscale      => ['x'],
	output_file => outfile('hist2d.logscale.svg'),
	plot_type     => 'hist2d',
});
scatter(
	add           => [
	{
		plot_type => 'plot',
		show_legend => 0,
		data        => {
			A => [
				[1..9],
				[1..9]
			]
		}
	}
	],
	execute       => 0,
	fh            => $fh,
	output_file => outfile('scatter.logscale.svg'),
	data        => {
		A => [1..9],
		B => [1..9]
	},
	logscale => ['x', 'y']
);
hist({
	execute       => 0,
	fh            => $fh,
	data          => [0..9],
	output_file => outfile('hist.arr.svg'),
});
plt({
	execute => 0,
	fh      => $fh,
	ncol    => 3,
	plots   => [
		{
			plot_type => 'violin',
			data        => [0..3]
		},
		{
			plot_type => 'hist',
			data        => [0..3]
		},
		{
			plot_type => 'boxplot',
			data        => [0..3]
		},
	],
	output_file => outfile('simple.arr.not.hash.svg')
});
plt({
	data => {
		rf => {
		     MSE => [
		         59709365.9463344, 59654498.901993,
		         59735999.6104052, 59432384.4879875, 58988506.3229073,
		     ],
		     R2 => [
		         0.0611943940556245, 0.0620570642245824,
		         0.0607756350763545, 0.0655493514683765,
		         0.0725284125106284,
		     ],
		     Spearman_rho => [
		         0.295576700910224, 0.295879819192539,
		         0.293366727260099, 0.298729938578399,
		         0.29986932439962,
		     ]
		 },
		 xgb => {
		     MSE => [
		         63731484.7389403, 66398497.7766184,
		         66684906.4779721, 64244385.4014047,
		         64190258.9460872,
		     ],
		     R2 => [
		         -0.00204505942754252, -0.043978293036979,
		         -0.0484814742408084,  -0.0101093556997043,
		         -0.00925832975299401,
		     ],
		     Spearman_rho => [
		         0.249657682686612, 0.210122890976946,
		         0.212149227834186, 0.242231388004253,
		         0.242916384549555,
		     ]
		 }
    },
	fh          => $fh,
	execute     => 0,
	plot_type => 'scatter',
	color_key   => 'MSE',
	output_file => outfile('scatter.multiset.colorkey.svg')
});
plt(
	p => [
		{
			plot_type => 'bar',
			data        => {
				A => 1, B => 2, C => 3
			}
		},
		{
			plot_type => 'plot',
			data        => {
				A => [
					[0,1,2],
					[0,1,2]
				]
			},
			set_options => {
				A => 'color = "black"'
			}
		}
	],
	execute       => 0,
	fh            => $fh,
	output_file => outfile('p.arg.svg')
);
plt({
	fh                => $fh,
	execute           => 1,
	ncols             => 3,
	nrows             => 3,
	suptitle          => 'Types of hist2d plots: all of the data is identical',
	plots => [
		{
			data => {
			X => $x,    # x-axis
			Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'Simple hist2d',
		},
		{
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'cmap = terrain',
			cmap        => 'terrain'
		},
		{
			cmap => 'ocean',
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title => 'cmap = ocean and set colorbar range with vmin/vmax',
			set_figwidth => 15,
			vmin         => -2,
			vmax         => 14
		},
		{
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'density = True',
			cmap        => 'terrain',
			density     => 'True'
		},
		{
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'key_order flips axes',
			cmap        => 'terrain',
			key_order => [ 'Y', 'X' ]
		},
		{
			cb_logscale => 1,
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'cb_logscale = 1',
		},
		{
			cb_logscale => 1,
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type => 'hist2d',
			title       => 'cb_logscale = 1 with vmax set',
			vmax        => 2.1,
			vmin        => 1
		},
		{
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type       => 'hist2d',
			show_colorbar => 0,
			title           => 'no colorbar',
		},
		{
			data => {
				X => $x,    # x-axis
				Y => $y,    # y-axis
			},
			plot_type       => 'hist2d',
			title           => 'xbins = 9',
			xbins           => 9
		},
	],
	output_file => outfile('hist2d.svg'),
});
# σὺ δὲ τῇ πίστει ἕστηκας. μὴ ὑψηλὰ φρόνει, ἀλλὰ φοβοῦ
my @output_files = map { outfile($_) } ('add.single.svg', 'single.wide.svg', 'single.array.svg', 'wide.subplots.svg', 'single.pie.svg', 'pie.svg', 'single.boxplot.svg', 'boxplot.svg', 'single.violinplot.svg', 'violin.svg', 'single.barplot.svg', 'single.hexbin.svg', 'single.hist2d.svg', 'hexbin.svg', 'plots.svg', 'plot.single.svg', 'plot.single.arr.svg', 'plot.y.only.svg', 'barplots.svg', 'single.hist.svg', 'histogram.svg', 'single.scatter.svg', 'scatterplots.svg', 'imshow.single.svg', 'imshow.multiple.svg', 'single.tab.svg', 'single.bonds.svg', 'hlines.svg', 'dssp.single.svg', 'dssp.multiple.svg', 'hist2d.pads.svg', 'twinx.arr.svg', 'twinx.hash.svg', 'key.colors.bar.svg', 'bar.sub.svg', 'bar.sub.self.svg', 'barh.sub.svg', 'boxplot.sub.svg', 'hexbin.sub.svg', 'hist.sub.svg', 'hist2d.sub.svg', 'plot.sub.svg', 'newline_fail.svg', 'hist2d.logscale.svg', 'scatter.logscale.svg', 'hist.arr.svg', 'simple.arr.not.hash.svg', 'scatter.multiset.colorkey.svg', 'p.arg.svg', 'hist2d.svg');
#my %file2SHA;
#open my $tsv, '<', $sha_sum_filename;
#while (<$tsv>) {
#	chomp;
#	my @line = split;
#	$file2SHA{$line[0]} = $line[1];
#}
#close $tsv;
#sub check_SHA_sum {
#	my ($sum, $file) = @_;
##	say "Testing $file";
#	die "$file has no defined sum" unless defined $sum;
#	my $text = file2string($file);
#	my @text = split /\n/, $text;
#	@text = grep {$_ !~ m/^\h*\<dc:title\>.+\<\/dc:title\>$/} @text;
#	@text = grep {$_ !~ m/^\h*\<dc:date\>/}          @text;
#	@text = grep {$_ !~ m/^\h*\<path\h+id="/}        @text;
#	@text = grep {$_ !~ m/^\h*\<use\h*xlink:href="/} @text;
#	@text = grep {$_ !~ m/clipPath/}                 @text;
#	@text = grep {$_ !~ m/clip\-path="/}             @text;
#	foreach my $line (@text) {
#		$line =~ s/\h+id="image[a-z\d]+"//;
#	}
##	printf("$file has %u lines.\n", scalar @text);
#	$text = join ("\n", @text);
#	my $test_sum = sha512_base64($text);
#	if ($sum eq $test_sum) {
#		return 1;
#	} else {
#		die "$file:\ntest:\t$test_sum\n!=\n$sum";
#	}
#}
#my %check_files = map {'/tmp/' . "$_.svg" => 1} ('imshow.multiple',
#'imshow.single', 'plot.single', 'plots', 'hlines',
#'dssp.single', 'dssp.multiple', 'plot.single.arr', 'hist2d.pads',
#'twinx.arr', 'twinx.hash', 'key.colors.bar', 'newline_fail', 'barh.sub',
#'bar.sub', 'bar.sub.self', 'boxplot.sub', 'hexbin.sub', 'hist2d.sub', 'plot.sub', 'hist2d.logscale', 'scatter.logscale', );

foreach my $file (@output_files) {
#	if (defined $check_files{$file}) {
#		ok(check_SHA_sum($file2SHA{$file}, $file), "$file matches verified file SHA sum");
#	} else {
	ok(is_valid_svg($file), "$file is likely a valid SVG file");
#	}
#	unlink $file;
}

# --- venn_proportional_area (requires the optional matplotlib_venn library) ---
SKIP: {
	skip 'matplotlib_venn not installed (pip install matplotlib-venn)', 3 unless $venn_available;
	my $venn2_file = "$tmpdir/venn2.svg";
	my $venn3_file = "$tmpdir/venn3.svg";
	lives_ok {
		venn_proportional_area({
			output_file => $venn2_file,
			title         => 'Two-set proportional-area Venn',
			data          => {
				Gospels  => [qw(Matthew Mark Luke John)],
				Synoptic => [qw(Matthew Mark Luke)],
			},
		});
	} 'venn_proportional_area renders a 2-set diagram';
	ok(is_valid_svg($venn2_file), "$venn2_file is likely a valid SVG file");
	lives_ok {
		venn_proportional_area({
			output_file => $venn3_file,
			title         => 'Three-set proportional-area Venn',
			set_colors    => [qw(skyblue lightgreen salmon)],
			alpha         => 0.5,
			data          => {
				A => [qw(1 2 3 4 5)],
				B => [qw(4 5 6 7)],
				C => [qw(2 5 8 9)],
			},
		});
	} 'venn_proportional_area renders a 3-set diagram with colors and alpha';
	unlink $venn2_file, $venn3_file;
}
done_testing();
