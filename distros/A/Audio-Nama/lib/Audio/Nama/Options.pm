# --------- Command line options ----------

package Audio::Nama;
use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);


sub process_command_line_options {

	my %options = (
		'gui' => 'g',
		'create-project' => 'c',
		'sample-rate=s' => 'z',
		'help' => 'h',
		'log=s' => 'L',
		'regenerate-effects-cache' => 'r',
		'project-root=s' => 'd',
		'config=s' => 'f',
		'net-eci' => 'n',
		'libecasoundc' => 'l',
		'save-alsa' => 'a',
		'fake-ecasound' => 'E',
		'no-state' => 'M',
		'no-static-effects-data' => 'S',
		'no-static-effects-cache' => 'C',
		'no-reconfigure-engine' => 'R',
		'no-terminal' => 'T',
		'no-fade-on-transport-start' => 'F',
		'fake-jack' => 'J',
		'fake-alsa' => 'A',
		'execute-command=s' => 'X',
		'text' => 't',
		'debugging-output' => 'D',
		'no-latency' => 'O',
		'latency' => 'Q',
	);

	$config->{opts}->{$_} = '' for values %options;

	# long options

	Getopt::Long::Configure ("bundling");	
	my $getopts = 'GetOptions( ';
	map{ $getopts .= qq("$options{$_}|$_" => \\\$config->{opts}->{$options{$_}}, \n)} keys %options;
	$getopts .= ' )' ;

	#say $getopts;

	eval $getopts or die "Stopped.\n";
	
	if ($config->{opts}->{h}){ Audio::Nama::notify($help->{usage}); exit; }

}
BEGIN {
$help->{usage} = <<'HELP';
USAGE: nama [options] [project_name]

--gui, -g                         Enable GUI (basic recording and mixing)
--create-project, -c              Create project if not existing
--sample-rate, -z                 Set sample rate for project
--help, -h                        This help display

Advanced and diagnostic options

--log, -L                         Log comma separated categories; SUB logs calls, ALL logs all categories, NOISY includes trace output
--regenerate-effects-cache, -r    Regenerate effects data cache

See nama(1) for additional options.

HELP
}

1;
__END__
	