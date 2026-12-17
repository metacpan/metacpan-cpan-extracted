#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;

my $trivy = q{System::InvAndConf::Packages::Inventory::Security::scanners::Trivy};

my $json = <<'JSON';
{"SchemaVersion":2,"Results":[
 {"Target":"alpine 3.20.3","Class":"os-pkgs","Type":"alpine","Vulnerabilities":[
  {"VulnerabilityID":"CVE-2024-9143","PkgName":"libcrypto3","InstalledVersion":"3.3.2-r0","FixedVersion":"3.3.2-r1","Severity":"LOW","Title":"openssl: low-level invalid GF(2^m) parameters","PrimaryURL":"https://avd.aquasec.com/nvd/cve-2024-9143"}]},
 {"Target":"opt/app/lib/log4j-core-2.14.1.jar","Class":"lang-pkgs","Type":"jar","Vulnerabilities":[
  {"VulnerabilityID":"CVE-2021-44228","PkgName":"org.apache.logging.log4j:log4j-core","PkgPath":"opt/app/lib/log4j-core-2.14.1.jar","InstalledVersion":"2.14.1","FixedVersion":"2.15.0","Severity":"CRITICAL","Title":"log4j-core: Remote code execution in Log4j 2.x","PrimaryURL":"https://avd.aquasec.com/nvd/cve-2021-44228"},
  {"VulnerabilityID":"GHSA-xxxx-yyyy-zzzz","PkgName":"org.example:thing","InstalledVersion":"1.0","FixedVersion":"","Severity":"MEDIUM"}]}
]}
JSON
my $parsed = $trivy->can('parse_trivy')->($json);
is( scalar( @{$parsed} ), 3, 'trivy findings' );
is_deeply(
	$parsed->[1],
	{
		package       => 'org.apache.logging.log4j:log4j-core',
		version       => '2.14.1',
		vuln_id       => 'CVE-2021-44228',
		cves          => 'CVE-2021-44228',
		summary       => 'log4j-core: Remote code execution in Log4j 2.x',
		url           => 'https://avd.aquasec.com/nvd/cve-2021-44228',
		severity      => 'critical',
		fixed_version => '2.15.0',
		source        => 'trivy',
		target        => 'opt/app/lib/log4j-core-2.14.1.jar',
	},
	'language finding with its file'
);
is( $parsed->[0]{target},                 undef, 'OS finding has no target' );
is( $parsed->[2]{fixed_version},          undef, 'no fix is undef' );
is( $parsed->[2]{cves},                   undef, 'non CVE IDs have no cves' );
is( $trivy->can('parse_trivy')->('nope'), undef, 'not trivy JSON' );
is(
	$trivy->can('parse_db_time')
		->('{"Version":"0.56.2","VulnerabilityDB":{"Version":2,"UpdatedAt":"2026-10-22T06:13:01.123456Z"}}'),
	1792649581, 'database time'
);

# background scans and the cache, with a stand in trivy
my $bin  = tempdir( CLEANUP => 1 );
my $base = tempdir( CLEANUP => 1 );
open( my $fake, '>', "$bin/trivy" ) or die $OS_ERROR;
print $fake
	"#!/bin/sh\nif [ \"\$1\" = version ]; then echo '{\"VulnerabilityDB\":{\"UpdatedAt\":\"2026-10-22T00:00:00Z\"}}'; exit 0; fi\n";
print $fake "echo \"\$*\" >> $base/args\ncat <<'END'\n$json\nEND\n";
close($fake);
chmod( 0755, "$bin/trivy" );
local $ENV{PATH} = "$bin:$ENV{PATH}";

is( $trivy->host( state_dir => $base, enabled => 0 ), undef, 'trivy off' );
is( $trivy->host( state_dir => $base ),               undef, 'nothing until the first scan finishes' );
my $waited = 0;
sleep(1) while !-e "$base/trivy.json" && $waited++ < 20;
my $scan = $trivy->host( state_dir => $base );
is( scalar( @{ $scan->{items} } ), 3,          'scan cached' );
is( $scan->{db_time},              1792627200, 'database time cached' );
like(
	scalar(
		do { local ( @ARGV, $INPUT_RECORD_SEPARATOR ) = "$base/args"; <> }
	),
	qr/--pkg-types library .*--skip-dirs \/proc,/,
	'language packages only by default'
);
is( $trivy->host( state_dir => $base, os => 1 ), undef, 'asking for OS packages too needs a new scan' );
$waited = 0;
sleep(1) while $waited++ < 20 && (
	(
		do { local ( @ARGV, $INPUT_RECORD_SEPARATOR ) = "$base/args"; <> }
	) !~ /--pkg-types os,library/
	|| -e "$base/trivy.json.pid"
);
sleep(1);
ok( defined( $trivy->host( state_dir => $base, os => 1 ) ), 'OS scan cached' );

# OSLVM roots, scanned one after another in one background run
my $roots = tempdir( CLEANUP => 1 );
mkdir("$roots/$_") foreach (qw(web db));
my %targets = ( 'lxc/web' => "$roots/web", 'lxc/db' => "$roots/db" );
unlink("$base/args");
is_deeply( $trivy->roots( state_dir => $base, targets => \%targets ), {}, 'nothing until scanned' );
$waited = 0;
sleep(1) while $waited++ < 30 && ( !-e "$base/trivy-oslvms.json" || -e "$base/trivy-oslvms.json.pid" );
my $oslvm_scans = $trivy->roots( state_dir => $base, targets => \%targets );
is_deeply( [ sort( keys( %{$oslvm_scans} ) ) ], [ 'lxc/db', 'lxc/web' ], 'each root scanned' );
is( scalar( @{ $oslvm_scans->{'lxc/web'}{items} } ), 3, 'OSLVM scan cached' );
my $oslvm_args = do { local ( @ARGV, $INPUT_RECORD_SEPARATOR ) = "$base/args"; <> };
like( $oslvm_args, qr/--pkg-types os,library .*\Q$roots\E\/web$/m, 'OS packages too, on the root' );
like( $oslvm_args, qr/--skip-dirs \Q$roots\E\/web\/proc,proc,/,    'skip dirs inside the root' );
is_deeply( [ keys( %{ $trivy->roots( state_dir => $base, targets => { 'lxc/web' => "$roots/web" } ) } ) ],
	['lxc/web'], 'only the targets asked for' );
is( $trivy->roots( state_dir => $base, targets => \%targets, enabled => q{false} ), undef, 'trivy off' );

# packages from an image scan
my $image_json = <<'JSON';
{"SchemaVersion":2,"Results":[
 {"Target":"debian 12.7","Class":"os-pkgs","Type":"debian","Packages":[
  {"Name":"libssl3","Version":"3.0.15","Release":"1~deb12u1","Arch":"amd64","SrcName":"openssl"},
  {"Name":"tzdata","Version":"2024a","Release":"0+deb12u1","Arch":"all","SrcName":"tzdata","Epoch":0},
  {"Name":"libc6","Version":"2.36","Release":"9+deb12u8","Epoch":1,"Arch":"amd64","SrcName":"glibc"}],
  "Vulnerabilities":[
  {"VulnerabilityID":"CVE-2024-9143","PkgName":"libssl3","InstalledVersion":"3.0.15-1~deb12u1","FixedVersion":"3.0.15-1~deb12u2","Severity":"LOW"}]},
 {"Target":"app/package-lock.json","Class":"lang-pkgs","Type":"npm","Packages":[{"Name":"lodash","Version":"4.17.20"}]}
]}
JSON
is_deeply(
	$trivy->can('parse_trivy_packages')->($image_json),
	[
		{
			name      => 'libssl3',
			version   => '3.0.15-1~deb12u1',
			arch      => 'amd64',
			origin    => 'openssl',
			manager   => 'debian',
			repo      => undef,
			automatic => undef,
		},
		{
			name      => 'tzdata',
			version   => '2024a-0+deb12u1',
			arch      => 'all',
			origin    => 'tzdata',
			manager   => 'debian',
			repo      => undef,
			automatic => undef
		},
		{
			name      => 'libc6',
			version   => '1:2.36-9+deb12u8',
			arch      => 'amd64',
			origin    => 'glibc',
			manager   => 'debian',
			repo      => undef,
			automatic => undef
		},
	],
	'image OS packages, language ones left out'
);
is( $trivy->can('parse_trivy_packages')->('nope'), undef, 'not trivy JSON' );

# image scans, by ID, then from an export when trivy will not take the ID
{
	my $image_bin  = tempdir( CLEANUP => 1 );
	my $image_base = tempdir( CLEANUP => 1 );
	open( my $fake_trivy, '>', "$image_bin/trivy" ) or die $OS_ERROR;
	print $fake_trivy "#!/bin/sh\n"
		. "if [ \"\$1\" = version ]; then echo '{}'; exit 0; fi\n"
		. "echo \"\$*\" >> $image_base/args\n"
		. "case \"\$*\" in *--image-src*2b2b*) exit 1;; esac\n"
		. "cat <<'END'\n$image_json\nEND\n";
	close($fake_trivy);
	open( my $fake_docker, '>', "$image_bin/docker" ) or die $OS_ERROR;
	print $fake_docker "#!/bin/sh\necho \"\$*\" >> $image_base/docker_args\n: > \"\$4\"\n";
	close($fake_docker);
	chmod( 0755, "$image_bin/trivy", "$image_bin/docker" );
	local $ENV{PATH} = "$image_bin:$ENV{PATH}";

	my %images = ( 'sha256:' . ( '1a' x 32 ) => 'docker', 'sha256:' . ( '2b' x 32 ) => 'docker' );
	is_deeply( $trivy->images( state_dir => $image_base, images => \%images ), {}, 'nothing until scanned' );
	my $image_wait = 0;
	sleep(1)
		while $image_wait++ < 30 && ( !-e "$image_base/trivy-images.json" || -e "$image_base/trivy-images.json.pid" );
	my $image_scans = $trivy->images( state_dir => $image_base, images => \%images );
	is( scalar( keys( %{$image_scans} ) ),                                    2, 'each image scanned' );
	is( scalar( @{ $image_scans->{ 'sha256:' . ( '1a' x 32 ) }{packages} } ), 3, 'image packages cached' );
	is( scalar( @{ $image_scans->{ 'sha256:' . ( '1a' x 32 ) }{items} } ),    1, 'image vulnerabilities cached' );
	my $image_args = do { local ( @ARGV, $INPUT_RECORD_SEPARATOR ) = "$image_base/args"; <> };
	like( $image_args, qr/--list-all-pkgs --image-src docker \Q${\( '1a' x 32 )}\E$/m, 'scanned by ID' );
	like(
		$image_args,
		qr/--input \Q$image_base\E\/trivy-image-\Q${\( '2b' x 32 )}\E\.tar$/m,
		'export used when the ID fails'
	);
	ok( !-e "$image_base/trivy-image-" . ( '2b' x 32 ) . '.tar', 'export removed' );
	like(
		do { local ( @ARGV, $INPUT_RECORD_SEPARATOR ) = "$image_base/docker_args"; <> },
		qr/\Aimage save -o \S+ \Q${\( '2b' x 32 )}\E$/m,
		'docker image save'
	);
}

# the detached scan lets go of the caller's output at once
{
	my $pid_dir = tempdir( CLEANUP => 1 );
	my $script
		= 'use POSIX qw(_exit); use System::InvAndConf::Packages::Inventory::Security::scanners::Trivy;'
		. ' if ( System::InvAndConf::Packages::Inventory::Security::scanners::Trivy::_detach( $ARGV[0] ) ) { sleep(5); _exit(0) }'
		. ' print "caller done\n";';
	my $started = time();
	my $output  = System::InvAndConf::Util::run_command( $EXECUTABLE_NAME, ( map { '-I' . $_ } @INC ),
		'-e', $script, $pid_dir . '/scan.pid' );
	is( $output, "caller done\n", 'the caller finished' );
	ok( time() - $started < 4, 'and its output was not held open by the scan' );
}

done_testing;
