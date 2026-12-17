#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp             qw(tempdir);
use JSON                   ();
use MIME::Base64           qw(encode_base64 decode_base64);
use IO::Uncompress::Gunzip qw(gunzip);

# Runs the CLI in its own process, so what it prints can be checked as
# the bytes that reach a terminal or pipe, with the daemon replaced by
# canned replies.
my $dir = tempdir( CLEANUP => 1 );
open( my $script, '>', "$dir/run.pl" ) or die($OS_ERROR);
print $script <<'EOF';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON ();
use Monitoring::Sneck::DangerNoodle::App;

my $replies = do {
	open( my $fh, '<:raw', $ENV{REPLIES} ) or die($OS_ERROR);
	local $INPUT_RECORD_SEPARATOR;
	JSON->new->utf8->decode(<$fh>);
};
no warnings qw(redefine once);
*Monitoring::Sneck::DangerNoodle::App::Command::call = sub {
	my ( $self, $name, $args ) = @_;
	open( my $fh, '>>:raw', $ENV{CALLS} ) or die($OS_ERROR);
	print $fh JSON->new->utf8->canonical->encode( { name => $name, args => $args } ) . "\n";
	close($fh);
	return $replies->{$name} // die( 'no reply for ' . $name . "\n" );
};
Monitoring::Sneck::DangerNoodle::App->run;
EOF
close($script);

my $run = sub {
	my ( $replies, @argv ) = @_;
	open( my $fh, '>:raw', "$dir/replies.json" ) or die($OS_ERROR);
	print $fh JSON->new->utf8->encode($replies);
	close($fh);
	unlink("$dir/calls");
	local $ENV{REPLIES} = "$dir/replies.json";
	local $ENV{CALLS}   = "$dir/calls";
	open( my $out, '-|', $EXECUTABLE_NAME, '-Ilib', "$dir/run.pl", @argv ) or die($OS_ERROR);
	binmode($out);
	my $printed = do { local $INPUT_RECORD_SEPARATOR; <$out> };
	close($out);
	return $printed // '';
}; ## end $run = sub
my $calls = sub {
	open( my $fh, '<:raw', "$dir/calls" ) or return [];
	return [ map { JSON->new->utf8->decode($_) } <$fh> ];
};

# Latin-1 range text is what goes wrong without a UTF-8 layer, as perl
# then prints it as single bytes. Wider characters come out as UTF-8 with
# a warning either way.
my $cafe = "caf\x{e9}";
my $utf8 = "caf\xc3\xa9";

my $table = $run->(
	{ 'package.list' => { rows => [ { full_name => 'www:web:web-01', name => $cafe, version => '1' } ] } },
	'package', 'list'
);
like( $table, qr/\Q$utf8\E/, 'tables print UTF-8' );
unlike( $table, qr/\xc3\x83/, 'not encoded twice' );
like(
	$run->(
		{ 'package.list' => { rows => [ { full_name => 'www:web:web-01', name => "\x{2603}", version => '1' } ] } },
		'package',
		'list'
	),
	qr/\xe2\x98\x83/,
	'wider characters too'
);

my $json = $run->( { 'package.list' => { rows => [ { name => $cafe } ] } }, '--json', 'package', 'list' );
like( $json, qr/\Q$utf8\E/, '--json prints UTF-8' );

my $raw = "\xff\x00$utf8\n";
is( $run->( { 'task.output' => { data => encode_base64( $raw, '' ) } }, 'task', 'output', '5' ),
	$raw, 'task output is the bytes as they are' );

my $sbom = $run->(
	{
		'package.export' => {
			instances => [
				{
					full_name       => 'www:web:web-01',
					packages        => [ { name => $cafe, version => '1', manager => 'pkg' } ],
					vulnerabilities => []
				}
			]
		}
	},
	'package',
	'export',
	'--format',
	'cyclonedx'
);
like( $sbom, qr/\Q$utf8\E/, 'SBOM to standard output is UTF-8' );
unlike( $sbom, qr/\xc3\x83/, 'SBOM not encoded twice' );

my $export = { slugs => [ { name => 'www', description => $cafe } ] };
like( $run->( { 'config.export' => $export }, 'config', 'export' ), qr/\Q$utf8\E/, 'config export prints UTF-8' );
$run->( { 'config.export' => $export }, 'config', 'export', '-o', "$dir/export.json" );
my $file = do { open( my $fh, '<:raw', "$dir/export.json" ) or die($OS_ERROR); local $INPUT_RECORD_SEPARATOR; <$fh> };
like( $file, qr/\Q$utf8\E/, 'config export file is UTF-8' );
$run->( { 'config.import' => { dry_run => 1 } }, 'config', 'import', '--dry-run', "$dir/export.json" );
is( $calls->()[0]{args}{data}{slugs}[0]{description}, $cafe, 'config import reads it back as it was' );

my $compressed = $run->( { extend => { note => $cafe } }, 'extend', '-c' );
my $gunzipped;
gunzip( \decode_base64($compressed) => \$gunzipped ) or die('gunzip failed');
is( JSON->new->utf8->decode($gunzipped)->{data}{note}, $cafe, 'extend -c is gzipped UTF-8' );

done_testing;
