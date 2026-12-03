package TestDemos;

# The demos of the tests. TFDEMO_TEST_DEMOS names the directory of
# libtfdemo's test data demos (process-6v6.dem); tests that need a demo
# skip without it. Demos made up here need nothing.

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Exporter 'import';
use Games::TF2::Demo;
use Object::Pad 0.800;
use Test2::V0;

our @EXPORT_OK = qw(process_6v6_demo read_bytes made_up_header);

# A handler without methods, to step without callbacks.
class TestDemos::Quiet :does(Games::TF2::Demo::Handler) { }

# The path of process-6v6.dem, or skip_all.
sub process_6v6_demo () {
	my $directory = $ENV{TFDEMO_TEST_DEMOS};
	skip_all('set TFDEMO_TEST_DEMOS to the directory of process-6v6.dem') unless defined $directory && length $directory;
	my $path = "$directory/process-6v6.dem";
	skip_all("no $path") unless -f $path;
	return $path;
}

sub read_bytes ($path) {
	open my $handle, '<:raw', $path or die "cannot read $path: $!";
	my $bytes = do { local $/; <$handle> };
	close $handle;
	return $bytes;
}

# A demo header of 1072 bytes and no frames, with the given strings.
sub made_up_header (%strings) {
	my %fields = ( server_name => 'server', client_name => 'client', map_name => 'map', game_directory => 'tf', %strings );
	my $text   = sub ($name) { pack( 'a260', $fields{$name} ) };
	return join '', "HL2DEMO\0", pack( 'V V', 3, 24 ), map( { $text->($_) } qw(server_name client_name map_name game_directory) ), pack( 'f< V V V', 1.5, 100, 99, 0 );
}

1;
