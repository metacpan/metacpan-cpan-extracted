# plot_states draws what it is asked to, and refuses what it cannot draw.
require 5.014;
use strict;
use warnings FATAL => 'all';
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
my $status;	# what system() returns without running anything; undef = it runs the command
BEGIN {	# before Cn::Maps is compiled, so that its system() is this one
	no warnings 'exec';	# as in Cn::Maps, which says itself that Inkscape is missing
	*CORE::GLOBAL::system = sub { return defined $status ? $status : CORE::system(@_) };
}
use Cn::Maps 'plot_states';

my $dir = tempdir(CLEANUP => 1);
sub in_dir { return File::Spec->catfile($dir, $_[0]) }
sub slurp {
	my ($file, $layer) = @_;
	open my $fh, "<$layer", $file or die "can't read $file: $!";
	local $/;
	return scalar <$fh>;
}
# plot_states, with its "wrote FILE" kept off the test's STDERR
sub draw {
	open my $null, '>', File::Spec->devnull or die $!;
	local *STDERR = $null;
	return plot_states(@_);
}
# the fill of the outline with this tooltip
sub fill_of {
	my ($svg, $tip) = @_;
	return $svg =~ /<path d="[^"]*" fill="([^"]*)"><title>\Q$tip\E<\/title>/ ? $1 : undef;
}

my %two = (
	df    => { 'Sent & waiting' => [qw(ID WA MA)], Answered => ['Oregon'] },
	color => { 'Sent & waiting' => 's1', Answered => 's4' },
);

subtest 'states' => sub {
	my $file = in_dir('a.svg');
	is(draw({ %two, output_file => $file, notes => ['A note.'] }), $file, 'returns the file name');
	my $svg = slurp($file, ':utf8');
	is(fill_of($svg, 'Idaho: Sent &amp; waiting'), '#b6d2ed', 'a state given by postal code');
	is(fill_of($svg, 'Oregon: Answered'), '#0d3b66', 'a state given by name');
	is(fill_of($svg, 'Texas: No data'), '#ffffff', 'a state in no group');
	my @outlines = $svg =~ /<path d="[^"]*" fill="[^"]*"><title>/g;
	is(scalar @outlines, 51, '50 states and DC');
	# ok, not like, which would print the whole SVG on a failure
	ok(index($svg, ">$_<") >= 0, "legend: $_") foreach 'Answered (1)', 'Sent &amp; waiting (3)', 'No data (47)';
	ok($svg =~ />A note\.</, 'the note');
	ok($svg !~ /Small states/, 'no heading over the tiles');
};

subtest 'a list or a hash reference' => sub {
	my $file = in_dir('same.svg');
	is(draw(%two, output_file => $file), $file, 'a list: returns the file name');
	my $list = slurp($file, ':raw');
	unlink $file or die "can't remove $file: $!";
	draw({ %two, output_file => $file });
	ok($list eq slurp($file, ':raw'), 'both draw the same map');
};

subtest 'legend order and undefined states' => sub {
	draw({ %two, output_file => in_dir('b.svg'), order => ['Sent & waiting', 'Answered'], undef_color => 'unread',
		undef_label => 'Not asked' });
	my $svg = slurp(in_dir('b.svg'), ':utf8');
	ok($svg =~ />Sent &amp; waiting \(3\)<.*>Answered \(1\)<.*>Not asked \(47\)</s, 'order');
	is(fill_of($svg, 'Texas: Not asked'), 'url(#unread)', 'dots');
};

subtest 'colors by name' => sub {
	my %color = ('Sent & waiting' => 'Pale Blue', Answered => 'dark blue');
	my $file = in_dir('name.svg');
	draw({ %two, output_file => $file, undef_color => 'gray dots' });
	my $by_type = slurp($file, ':raw');
	draw({ %two, output_file => $file, undef_color => 'unread', color => \%color });
	ok($by_type eq slurp($file, ':raw'), 'the same map as by type');
	is_deeply(\%color, { 'Sent & waiting' => 'Pale Blue', Answered => 'dark blue' }, "the caller's hash is left alone");
	draw({ %two, output_file => $file, undef_color => 'White', color => { 'Sent & waiting' => 'gray', Answered => 'blue' } });
	my $svg = slurp($file, ':utf8');
	is(fill_of($svg, 'Oregon: Answered'), '#256faa', 'blue');
	is(fill_of($svg, 'Idaho: Sent &amp; waiting'), '#adadad', 'gray');
};

subtest 'counties' => sub {
	draw({ map => 'usa-counties', df => { x => ['16057', '35013'] }, color => { x => 'd1' }, output_file => in_dir('c.svg') });
	my $svg = slurp(in_dir('c.svg'), ':utf8');
	is(fill_of($svg, 'Latah: x'), '#72131b', 'a county');
	is(fill_of($svg, "Do\x{f1}a Ana: x"), '#72131b', 'a county with a letter outside ASCII');
	ok($svg =~ />x \(2\)</, 'legend');
};

subtest 'provenance' => sub {
	my $input = in_dir('in.txt');
	open my $fh, '>:raw', $input or die $!;
	print {$fh} 'abc';
	close $fh or die $!;
	draw({ %two, output_file => in_dir('d.svg'), input_files => [$input] });
	my ($note) = slurp(in_dir('d.svg'), ':utf8') =~ /<dc:title>(.*)<\/dc:title>/;
	like($note, qr/plot_states\.t called using &quot;plot_states&quot; in .*Maps\.pm version \Q$Cn::Maps::VERSION\E /, 'script and module');
	like($note, qr/in\.txt \(sha256 ba7816bf8f01cfea\)/, 'input file');	# SHA-256 of "abc", FIPS 180-4's example
	like($note, qr/states-albers-10m\.json \(sha256 6e7bb086a3c79149\)/, 'outlines');
	like($note, qr/ with Perl \Q@{[ sprintf '%vd', $^V ]}\E, by .+ on /, 'perl, user and host');
};

subtest 'the "wrote" message' => sub {
	is(Cn::Maps::_wrote_line('a.svg', 0, 0), "wrote a.svg\n", 'plain when STDERR is not a terminal');
	is(Cn::Maps::_wrote_line('a.svg', 1, 0), "wrote \e[36;103ma.svg\e[0m\n", 'cyan on bright yellow on a terminal');
	is(Cn::Maps::_wrote_line("\x{3c1}.svg", 0, 0), "wrote \xcf\x81.svg\n", 'a Greek name is encoded');
	is(Cn::Maps::_wrote_line("\x{3c1}.svg", 0, 1), "wrote \x{3c1}.svg\n", 'but not twice');
	my $message = '';
	{
		open my $fh, '>', \$message or die $!;
		local *STDERR = $fh;
		plot_states(%two, output_file => in_dir('m.svg'));
	}
	is($message, 'wrote ' . in_dir('m.svg') . "\n", 'plot_states prints it');
};

subtest 'refusals' => sub {
	my @bad = (	# [ what is wrong, arguments, message ]
		['unknown argument', { foo => 1 }, qr/"foo" isn't a defined argument/],
		['no output_file', { output_file => undef }, qr/needs output_file/],
		['other file type', { output_file => in_dir('x.png') }, qr/must end in \.pdf or \.svg/],
		['unknown map', { map => 'mars' }, qr/"mars" isn't a defined map/],
		['unknown color', { color => { %{ $two{color} }, Answered => 'zz' } }, qr/"zz" isn't a defined color type/],
		['group without a color', { color => { Answered => 's4' } }, qr/'Sent & waiting' has no color/],
		['color without a group', { color => { %{ $two{color} }, Other => 's2' } }, qr/'Other' is not in df/],
		['colors alike in gray', { color => { 'Sent & waiting' => 's1', Answered => 'd5' } }, qr/apart in lightness/],
		['names alike in gray', { color => { 'Sent & waiting' => 'yellow', Answered => 'light blue' } }, qr/s2 \(light blue\) and d4 \(yellow\) are/],
		['state off the map', { df => { 'Sent & waiting' => ['PR'], Answered => [] } }, qr/'PR' in group .* is not on the map/],
		['state listed twice', { df => { 'Sent & waiting' => ['ID'], Answered => ['Idaho'] } }, qr/listed twice/],
		['group left out of order', { order => ['Answered'] }, qr/must be in order once/],
		['df not a hash', { df => ['ID'] }, qr/df must be a hash reference/],
		['order not an array', { order => 'Answered' }, qr/order must be an array reference/],
		['a reference for text', { map => ['usa'] }, qr/map must be text/],
		['an undefined state', { df => { 'Sent & waiting' => [undef], Answered => [] } }, qr/holds undef/],
		['states not an array', { df => { 'Sent & waiting' => 'ID', Answered => [] } }, qr/must be an array reference/],
		['missing input file', { input_files => [in_dir('nope')] }, qr/cannot find/],
	);
	foreach my $case (@bad) {
		my ($what, $args, $message) = @{ $case };
		my $file = in_dir('bad.svg');
		ok(!eval { draw({ %two, output_file => $file, %{ $args } }); 1 }, "$what: dies");
		like($@, $message, "$what: says why");
		like($@, qr/plot_states\.t line/, "$what: names the caller's line");
		ok(!-e $file, "$what: writes no file");
	}
	foreach my $case (['an odd list', 'df'], ['a hash reference and more', { %two }, 1], ['an undefined name', undef, 1],
		['two hash references', { %two }, { %two }]) {
		my ($what, @args) = @{ $case };
		ok(!eval { draw(@args); 1 }, "$what: dies");
		like($@, qr/takes name => value pairs, or one hash reference/, "$what: says why");
	}
	ok(!eval { draw(); 1 }, 'no arguments: dies');
	like($@, qr/needs df color output_file/, 'no arguments: says why');
	ok(!eval { draw(%two, output_file => in_dir('bad.svg'), foo => 1); 1 }, 'unknown argument in a list: dies');
	like($@, qr/"foo" isn't a defined argument/, 'unknown argument in a list: says why');
};

subtest 'PDF' => sub {
	{
		local $ENV{PATH} = $dir;	# a directory without Inkscape
		ok(!eval { draw({ %two, output_file => in_dir('e.pdf') }); 1 }, 'dies without Inkscape');
		like($@, qr/needs Inkscape/, 'says that it needs Inkscape');
	}
	foreach my $case (['MSWin32', 255 << 8, qr/needs Inkscape/, 'a program that Windows cannot start'],
		['linux', 255 << 8, qr/inkscape failed: 65280/, 'an Inkscape that fails']) {
		my ($os, $returns, $message, $what) = @{ $case };
		local $^O = $os;
		$status = $returns;
		ok(!eval { draw({ %two, output_file => in_dir('e.pdf') }); 1 }, "$what: dies");
		like($@, $message, "$what: says why");
		undef $status;
	}
	my ($inkscape) = grep { -x } map { my $d = $_; map { File::Spec->catfile($d, $_) } qw(inkscape inkscape.exe) } File::Spec->path;
	SKIP: {
		# Whether another program works is its computer's business: one before 1.0 has no --export-type,
		# and one in a sandbox cannot read the temporary directory.
		skip 'set AUTHOR_TESTING to run Inkscape', 1 unless $ENV{AUTHOR_TESTING};
		skip 'Inkscape is not installed', 1 unless defined $inkscape;
		draw({ %two, output_file => in_dir('f.pdf') });
		is(substr(slurp(in_dir('f.pdf'), ':raw'), 0, 5), '%PDF-', 'writes a PDF');
	}
};
done_testing;
