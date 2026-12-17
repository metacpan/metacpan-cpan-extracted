#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Users::Keys;

my $K = 'System::InvAndConf::Users::Keys';

# An ed25519 public key blob is its type and 32 bytes, each length prefixed.
my $blob_of = sub {
	my ( $type, $byte ) = @_;
	return encode_base64( pack( 'N/a* N/a*', $type, $byte x 32 ), '' );
};
my $one = $blob_of->( 'ssh-ed25519', 'a' );
my $two = $blob_of->( 'ssh-ed25519', 'b' );

my $key = $K->can('parse')->( 'ssh-ed25519 ' . $one . ' jdoe@laptop' );
is( $key->{type},    'ssh-ed25519', 'type' );
is( $key->{blob},    $one,          'blob' );
is( $key->{comment}, 'jdoe@laptop', 'comment' );
is( $key->{options}, undef,         'no options' );

$key = $K->can('parse')->( 'from="192.0.2.0/24",command="echo a b" ssh-ed25519 ' . $one );
is( $key->{options}, 'from="192.0.2.0/24",command="echo a b"', 'options with quoted spaces' );
is( $key->{comment}, undef,                                    'no comment' );

foreach my $bad (
	[ '',                                         'blank' ],
	[ '# ssh-ed25519 ' . $one,                    'comment line' ],
	[ 'ssh-foo ' . $one,                          'unknown type' ],
	[ 'ssh-rsa ' . $one,                          'blob of another type' ],
	[ 'ssh-ed25519 !!!',                          'not base64' ],
	[ "ssh-ed25519 $one\nssh-ed25519 $two",       'newlines' ],
	[ 'ssh-ed25519 ' . encode_base64( 'xx', '' ), 'too short' ],
	)
{
	ok( !$K->can('valid')->( $bad->[0] ), 'not a key: ' . $bad->[1] );
} ## end foreach my $bad ( [ '', 'blank' ], [ '# ssh-ed25519 '...])

# The same fingerprint ssh-keygen gives, if it is here to compare with.
SKIP: {
	my $keygen = grep { -x $_ . '/ssh-keygen' } split( /:/, $ENV{PATH} // '' );
	skip( 'no ssh-keygen', 1 ) if !$keygen;
	my $dir = tempdir( CLEANUP => 1 );
	system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'test', '-f', $dir . '/id' ) == 0
		or skip( 'ssh-keygen failed', 1 );
	my $line = read_file( $dir . '/id.pub' );
	chomp($line);
	my $from_keygen = `ssh-keygen -l -f $dir/id.pub`;
	my ($print) = $from_keygen =~ /(SHA256:\S+)/;
	is( $K->can('fingerprint')->( $K->can('parse')->($line)->{blob} ), $print, 'fingerprint matches ssh-keygen' );
} ## end SKIP:

my @prints = $K->can('fingerprints')->("# keys\nssh-ed25519 $one a\nssh-ed25519 $one b\nssh-ed25519 $two\n");
is( scalar(@prints), 2, 'fingerprints are unique' );
like( $prints[0], qr/\Assh-ed25519 SHA256:[A-Za-z0-9+\/]{43}\z/, 'type and fingerprint' );

# merging
my @current = ( '# managed elsewhere', 'ssh-ed25519 ' . $one . ' old', 'ssh-rsa-junk' );
is_deeply(
	[ $K->can('merge')->( \@current, [ 'ssh-ed25519 ' . $one . ' new', 'ssh-ed25519 ' . $two ], 0 ) ],
	[ '# managed elsewhere', 'ssh-ed25519 ' . $one . ' new', 'ssh-rsa-junk', 'ssh-ed25519 ' . $two ],
	'not exclusive, current lines kept, the same key replaced, new ones added'
);
is_deeply(
	[ $K->can('merge')->( \@current, [ ' ssh-ed25519 ' . $two . ' ' ], 1 ) ],
	[ 'ssh-ed25519 ' . $two ],
	'exclusive, only those wanted'
);
is_deeply(
	[ $K->can('merge')->( [ 'ssh-ed25519 ' . $one, 'ssh-ed25519 ' . $one ], [ 'ssh-ed25519 ' . $one ], 0 ) ],
	[ 'ssh-ed25519 ' . $one ],
	'a key there twice is kept once'
);

is( $K->can('content')->(),           '',       'no lines, empty' );
is( $K->can('content')->( 'a', 'b' ), "a\nb\n", 'lines end in newlines' );
is_deeply( [ $K->can('lines')->("a\r\nb\n") ], [ 'a', 'b' ], 'lines split' );
is_deeply( [ $K->can('lines')->(undef) ],      [],           'undef has no lines' );

done_testing;
