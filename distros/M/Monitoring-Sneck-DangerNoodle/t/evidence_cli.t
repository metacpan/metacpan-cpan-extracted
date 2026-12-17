#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use File::Slurp  qw(read_file write_file);
use MIME::Base64 qw(encode_base64);
use Digest::SHA  qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::App;

# evidence's actions, with the calls to the daemon stood in for.

my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($evidence) = $app->prepare_command('evidence');
isa_ok( $evidence, 'Monitoring::Sneck::DangerNoodle::App::Command::evidence' );

my $dir   = tempdir( CLEANUP => 1 );
my %bytes = ( 1 => "first document\n", 2 => "second document\n" );
my @calls;
my %replies = (
	'evidence.create' => sub {
		my ($args) = @_;
		my @ids = defined( $args->{split} ) ? ( 1, 2 ) : (1);
		return {
			documents => [
				map {
					{
						id        => $_,
						label     => defined( $args->{split} ) ? 'group' . $_ : undef,
						file_name => 'evidence-' . $_ . '.txt',
						sha256    => sha256_hex( $bytes{$_} ),
						content   => encode_base64( $bytes{$_}, '' ),
					}
				} @ids
			]
		};
	},
	'evidence.get' => sub {
		return {
			row        => { id => 1, file_name => 'evidence-1.txt', sha256 => sha256_hex( $bytes{1} ) },
			content    => encode_base64( $bytes{1}, '' ),
			signatures => [ "sig one\n", "sig two\n" ],
		};
	},
	'evidence.verify' => sub {
		my ($args) = @_;
		return {
			sha256     => $args->{sha256},
			matches    => $args->{sha256} eq sha256_hex( $bytes{1} ) ? [ { id => 1, instances => ['a:b:c'] } ] : [],
			signatures => [ map { { valid => 1 } } @{ $args->{signatures} } ],
		};
	},
);
{
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::App::Command::evidence::call = sub {
		my ( $self, $command, $args ) = @_;
		push( @calls, [ $command, $args ] );
		return $replies{$command}->($args);
	};
	local *Monitoring::Sneck::DangerNoodle::App::Command::evidence::print_table = sub { };
	# Kept quiet, it saying the hashes. Test::More has its own copies.
	open( my $stderr, '>&', \*STDERR )            or die($OS_ERROR);
	open( my $stdout, '>&', \*STDOUT )            or die($OS_ERROR);
	open( STDERR,     '>',  File::Spec->devnull ) or die($OS_ERROR);
	open( STDOUT,     '>',  File::Spec->devnull ) or die($OS_ERROR);

	$evidence->action_create(
		{
			group   => ['web'],
			section => ['vulns,jobs'],
			format  => 'text',
			since   => '30d',
			output  => $dir . '/one.txt'
		}
	);
	my $args = $calls[-1][1];
	is_deeply( $args->{sections}, [ 'vulns', 'jobs' ], 'create sends the sections' );
	is( $args->{format}, 'text', 'and the format' );
	like( $args->{since}, qr/\A\d{4}-\d\d-\d\dT/, 'and since as a time' );
	is_deeply( $args->{groups}, ['web'], 'and the filter' );
	is( read_file( $dir . '/one.txt' ), $bytes{1}, 'create writes the document to -o' );

	$evidence->action_create( { split => 'group', output => $dir . '/split' } );
	is( read_file( $dir . '/split/evidence-2.txt' ), $bytes{2}, 'split writes each into the directory' );
	ok( !eval { $evidence->action_create( { split => 'group' } ); 1 }, 'split needs -o' );
	ok( !eval { $evidence->action_create( { sign  => 1 } );       1 }, 'sign needs -o' );

	$evidence->action_get( { output => $dir . '/got.txt' }, 1 );
	is( read_file( $dir . '/got.txt' ),       $bytes{1},   'get writes the kept copy' );
	is( read_file( $dir . '/got.txt.sig' ),   "sig one\n", 'and its first signature' );
	is( read_file( $dir . '/got.txt.2.sig' ), "sig two\n", 'and the next' );

	$evidence->action_verify( {}, $dir . '/got.txt' );
	is( $calls[-1][1]{sha256}, sha256_hex( $bytes{1} ), 'verify sends the hash' );
	is_deeply( $calls[-1][1]{signatures}, ["sig one\n"], 'and FILE.sig' );
	$evidence->action_verify( { signature => [ $dir . '/got.txt.2.sig' ] }, $dir . '/got.txt' );
	is_deeply( $calls[-1][1]{signatures}, ["sig two\n"], 'or those given' );

	open( STDERR, '>&', $stderr ) or die($OS_ERROR);
	open( STDOUT, '>&', $stdout ) or die($OS_ERROR);
}

done_testing;
