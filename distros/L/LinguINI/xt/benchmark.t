use v5.36;

use Test::More;
use Time::HiRes qw(time);

use LinguINI;

my $class = 'LinguINI';

# how to parse a text with each module, how to get the data from the result,
# and how many times as fast LinguINI has to be on byte strings
my %module = (
	'LinguINI' => {
		parse => sub ( $text ) { $class->read_string( $text ) },
		data  => sub ( $config ) { $config->as_hash },
		},
	'Config::Tiny' => {
		times => 2,
		parse => sub ( $text ) { Config::Tiny->read_string( $text ) },
		data  => sub ( $config ) { return +{ map +( $_ => { $config->{$_}->%* } ), keys %$config } },
		},
	'Config::IniFiles' => {
		times => 5,
		# its string support needs a module that isn't in core
		parse => sub ( $text ) {
			open my $fh, '<', \$text or die "Could not open a string: $!";
			return Config::IniFiles->new( -file => $fh );
			},
		data  => sub ( $config ) {
			my %data;
			foreach my $section ( $config->Sections ) {
				$data{$section} = { map +( $_ => scalar $config->val( $section, $_ ) ), $config->Parameters( $section ) };
				}
			return \%data;
			},
		},
	);

my @others = grep eval "require $_; 1", 'Config::Tiny', 'Config::IniFiles';
plan skip_all => 'Config::Tiny or Config::IniFiles required for this test' unless @others;

# only syntax that all three read the same way
sub text ( $lines, $keys, $comments, $value ) {
	my @lines;
	for( my $section = 1; @lines < $lines; $section++ ) {
		push @lines, "[section $section]";
		foreach my $key ( 1 .. $keys ) {
			push @lines, map( "; comment $_ about key$key", 1 .. $comments ), "key$key = $value $key";
			}
		}
	return join '', map "$_\n", @lines[ 0 .. $lines - 1 ];
	}

# IniFiles can't read the decoded text, since an in-memory filehandle can't
# hold wide characters
my @texts = (
	{ name => '20 lines',                 text => text(   20,  9, 0, 'some value' ) },
	{ name => '1000 lines, 10 keys each', text => text( 1000, 10, 0, 'some value' ) },
	{ name => '1000 lines, 1 key each',   text => text( 1000,  1, 0, 'some value' ) },
	{ name => '1000 lines, commented',    text => text( 1000, 10, 2, 'some value' ) },
	{ name => '1000 lines, decoded',      text => text( 1000, 10, 0, "caf\x{E9} \x{2603}" ), decoded => 1 },
	);

sub modules_for ( $row ) {
	return 'LinguINI', grep ! ( $row->{decoded} and $_ eq 'Config::IniFiles' ), @others;
	}

sub median ( @numbers ) {
	my @sorted = sort { $a <=> $b } @numbers;
	return ( $sorted[ $#sorted / 2 ] + $sorted[ @sorted / 2 ] ) / 2;
	}

# the milliseconds for one call, from a sample of at least 10 ms
sub sample ( $code, $text ) {
	my $count = 0;
	my $start = time;
	my $elapsed;
	do {
		$code->( $text );
		$count++;
		$elapsed = time - $start;
		} until $elapsed >= 0.01;
	return 1000 * $elapsed / $count;
	}

subtest 'each module returns the same data' => sub {
	foreach my $row ( @texts ) {
		my( $name, $text ) = @$row{ qw(name text) };
		my( undef, @compare ) = modules_for( $row );
		my $expected = $module{LinguINI}{data}->( $module{LinguINI}{parse}->( $text ) );

		foreach my $module ( @compare ) {
			my $config = $module{$module}{parse}->( $text );
			unless( $config ) {
				fail "$module parses $name";
				diag "$module could not parse $name";
				next;
				}
			is_deeply $module{$module}{data}->( $config ), $expected, "$module and LinguINI agree on $name";
			}
		}
	};

subtest 'parsing speed' => sub {
	my @table = sprintf '%-26s %10s' . ' %24s' x @others, 'milliseconds to parse', 'LinguINI', @others;

	foreach my $row ( @texts ) {
		my( $name, $text ) = @$row{ qw(name text) };
		my @modules = modules_for( $row );

		# rotate the order so that no module always goes first
		my @order = @modules;
		my %samples;
		foreach ( 1 .. 15 ) {
			push $samples{$_}->@*, sample( $module{$_}{parse}, $text ) foreach @order;
			push @order, shift @order;
			}

		my %median = map +( $_ => median( $samples{$_}->@* ) ), @modules;

		push @table, sprintf '%-26s %10.4f' . ' %24s' x @others, $name, $median{LinguINI},
			map $median{$_} ? sprintf( '%.4f (%.2fx)', $median{$_}, $median{$_} / $median{LinguINI} ) : '-', @others;

		foreach my $module ( grep $_ ne 'LinguINI', @modules ) {
			my $ratio = $median{$module} / $median{LinguINI};
			my( $passed, $label ) = $row->{decoded}
				? ( $ratio > 1, "LinguINI is faster than $module on $name" )
				: ( $ratio >= $module{$module}{times}, "LinguINI is at least $module{$module}{times} times as fast as $module on $name" );
			ok $passed, $label or diag sprintf '%s: it is %.2f times as fast (%.4f ms and %.4f ms)',
				$name, $ratio, $median{LinguINI}, $median{$module};
			}
		}

	note join "\n", @table;
	};

subtest 'load time' => sub {
	my @modules = ( 'LinguINI', @others );

	# give each new process the one directory that its module came from
	my %command;
	foreach my $module ( @modules ) {
		my $file = "$module.pm" =~ s{::}{/}gr;
		my $directory = $INC{$file} =~ s{/\Q$file\E\z}{}r;
		$command{$module} = [ $^X, "-I$directory", "-M$module", '-e', '1' ];
		}

	my @order = @modules;
	my %samples;
	foreach ( 1 .. 20 ) {
		foreach my $module ( @order ) {
			my $start = time;
			my $status = system $command{$module}->@*;
			push $samples{$module}->@*, 1000 * ( time - $start );
			unless( $status == 0 ) {
				fail "a new perl loads $module";
				diag "@{ $command{$module} } exited with status $status";
				return;
				}
			}
		push @order, shift @order;
		}

	my %median = map +( $_ => median( $samples{$_}->@* ) ), @modules;
	note join "\n", 'milliseconds to start perl and load',
		map sprintf( '%-18s %8.3f', $_, $median{$_} ), @modules;

	foreach my $module ( @others ) {
		my $over = 100 * ( $median{LinguINI} / $median{$module} - 1 );
		ok $over <= 5, "LinguINI loads no more than 5% slower than $module"
			or diag sprintf 'LinguINI took %.3f ms, which is %.1f%% over the %.3f ms for %s',
				$median{LinguINI}, $over, $median{$module}, $module;
		}
	};

done_testing();
