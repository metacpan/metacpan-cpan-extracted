# The help text, and the suggestions for misspelled words.
require 5.014;
use strict;
use warnings FATAL => 'all';
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use Cn::Maps 'plot_states';

my $file = File::Spec->catfile(tempdir(CLEANUP => 1), 'x.svg');
# what plot_states prints to STDOUT and STDERR, and what it dies with
sub run {
	my @args = @_;
	my ($out, $err) = ('', '');
	{
		open my $out_fh, '>', \$out or die $!;
		open my $err_fh, '>', \$err or die $!;
		local (*STDOUT, *STDERR) = ($out_fh, $err_fh);
		eval { plot_states(@args) };
	}
	return ($out, $err, $@);
}

my ($help, $err, $died) = run(help => 1);
is("$err$died", '', 'help => 1 is no error');
like($help, qr/\AHelp on function plot_states in module Cn::Maps:\n\nplot_states\(df => /, 'it starts as Python\'s help does');
is((run({ help => 1 }))[0], $help, 'the same in a hash reference');
is(scalar(grep { length > 79 } split /\n/, $help), 0, 'no line is over 79 characters');

# the POD and the help list the same arguments
open my $fh, '<', $INC{'Cn/Maps.pm'} or die "can't read $INC{'Cn/Maps.pm'}: $!";
my $source = do { local $/; <$fh> };
close $fh;
my ($pod) = $source =~ /^=head2 Required arguments\n(.*?)^=head2 Maps\n/ms;
my ($list) = $help =~ /hash reference\.\n\n(.*?)\n    Maps:\n/s;
is_deeply([ sort $list =~ /^    (\w+)/mg ], [ sort $pod =~ /^=item \* C<(\w+)>/mg ], 'the POD has the same arguments');
like($help, qr/^        \Q$_\E +\w/m, "color type $_") foreach qw(d1 d2 d3 d4 d5 s1 s2 s3 s4 c1 c2 c3 g1 gray none unread);

my %ok = (df => { Answered => ['ID'] }, color => { Answered => 's4' }, output_file => $file);
my @wrong = (	# [ what is wrong, arguments, what the message ends with ]
	['a misspelled argument', { colour => {} }, qr/"colour" isn't a defined argument, perhaps you meant one of these: \(color\)/],
	['another separator', { 'Output.File' => 'x' }, qr/perhaps you meant one of these: \(output_file\)/],
	['two of them', { undef_colr => 's1', titel => 'x' }, qr/"titel" .*\(title\)\n"undef_colr" .*\(undef_color[,)]/],
	['a misspelled state', { df => { Answered => ['Idahoo'] } }, qr/\(Idaho\)/],
	['a postal code in lower case', { df => { Answered => ['id'] } }, qr/\(ID\)/],
	['a misspelled map', { map => 'usa_county' }, qr/\(usa-counties, usa\)/],
	['a FIPS code without its zero', { map => 'usa-counties', df => { Answered => [1001] } }, qr/\(01001\)/],
	['a color type off by a digit', { color => { Answered => 'd6' } }, qr/\("d1" for dark red, /],
	['a misspelled color', { color => { Answered => 'bleu' } }, qr/"bleu" isn't a defined color type, .*"s3" for blue/],
	['a name with two colors', { color => { Answered => 'pale green' } }, qr/different colors; give the type instead: \("d5", "c3"\)/],
	['a type with its color', { color => { Answered => 's3 blue' } }, qr/\("s3" for blue\)/],
	['a misspelled group', { color => { Answerd => 's4' } }, qr/'Answerd' is not in df, perhaps you meant one of these: \(Answered\)/],
);
foreach my $case (@wrong) {
	my ($what, $args, $message) = @{ $case };
	my ($o, $e, $d) = run(%ok, %{ $args });
	like($d, $message, $what);
	is($o, '', "$what: nothing on STDOUT");
	is($e, "$help\n", "$what: the help on STDERR");
}
foreach my $case (['foo', { foo => 1 }], ['PR', { df => { Answered => ['PR'] } }]) {
	my ($word, $args) = @{ $case };
	unlike((run(%ok, %{ $args }))[2], qr/perhaps/, "nothing resembles $word");
}
done_testing;
