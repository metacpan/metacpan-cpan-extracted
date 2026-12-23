# Base library for tests

use strict;
use Data::Dumper;
use File::Copy;
use JSON;
use File::Temp qw/ tempdir /;
use IO::String;

use_ok('Lemonldap::NG::Manager::Cli::Lib');

our $tmpdir = tempdir( DIR => "t/", CLEANUP => 1 );

mkdir("$tmpdir/conf");
mkdir("$tmpdir/sessions");

copy_subst_file( "t/conf/lmConf-1.json",        "conf/lmConf-1.json" );
copy_subst_file( "t/lemonldap-ng.ini",          "lemonldap-ng.ini" );
copy_subst_file( "t/lemonldap-ng-DBI-conf.ini", "lemonldap-ng-DBI-conf.ini" );

sub substitute_io_handle {
    my ($filename) = @_;
    return get_conf_body_from_fixture($filename);
}

# Reads a configuration fixture file, replace TMPDIR by the current tmpdir, and
# apply optional transformation to the decoded JSON data structure
sub get_conf_body_from_fixture {
    my ( $filename, $transformation ) = @_;

    open( my $fh, "<", $filename );
    my $file_content = do { local $/; <$fh> };
    close($fh);
    $file_content =~ s/TMPDIR/$main::tmpdir/g;

    if ($transformation) {
        my $conf_data = decode_json($file_content);
        $transformation->($conf_data);
        $file_content = encode_json($conf_data);
    }

    return ( length($file_content), IO::String->new($file_content) );
}

sub copy_subst_file {
    my ( $ini_file, $destname ) = @_;

    open my $in, '<', $ini_file or die "Can't open input: $!";
    my $conf_content = do { local $/; <$in> };
    close $in;

    # Perform regex substitution
    $conf_content =~ s#TMPDIR#$main::tmpdir#g;

    # Write to output file
    open my $out, '>', "$main::tmpdir/$destname"
      or die "Can't open output: $!";
    print $out $conf_content;
    close $out;

}

# Legacy way to obtain a test Manager client
our $client;

sub client {
    if ( !$client ) {
        ok( $client = LLNG::Manager::Test->new, 'Client object' );
        count(1);
    }
    return $client;
}

our $count = 1;

sub count {
    my $c = shift;
    $count += $c if ($c);
    return $count;
}

# Returns the last stored configuration
sub lastConf {
    my ($last) = sort { $b <=> $a }
      map { /lmConf-(\d+)\.json$/ ? $1 : () }
      glob "$main::tmpdir/conf/lmConf-*.json";
    open my $fh, '<', "$main::tmpdir/conf/lmConf-$last.json" or die $!;
    my $conf = from_json( do { local $/; <$fh> } );
    close $fh;
    return $conf;
}

# Checks that an API request stored a new configuration with its metadata
sub checkConfStored {
    my ( $test, $cfgNum, $log, $author, $ip ) = @_;
    my $conf = lastConf();
    is( $conf->{cfgNum},      $cfgNum + 1, "$test: New configuration stored" );
    is( $conf->{cfgAuthor},   $author // 'anonymous', "$test: Author is set" );
    is( $conf->{cfgAuthorIP}, $ip // '127.0.0.1', "$test: Author IP is set" );
    ok( $conf->{cfgDate} >= time - 60, "$test: Date is updated" );
    is(
        $conf->{cfgVersion},
        $Lemonldap::NG::Manager::VERSION,
        "$test: Version is set"
    );
    is( $conf->{cfgLog}, $log, "$test: Log describes the API request" );
    count(6);
}

# Sends a request with additional headers, as a browser would do
# (Origin, Sec-Fetch-Site,...).
# Usage: browserRequest( $method, $path, $query, $type, $body, %headers )
sub browserRequest {
    my ( $method, $path, $query, $type, $body, %headers ) = @_;
    $query //= '';
    $body  //= '';
    return &client->app->( {
            'HTTP_ACCEPT'          => 'application/json, text/plain, */*',
            'SCRIPT_NAME'          => '',
            'SERVER_NAME'          => '127.0.0.1',
            'QUERY_STRING'         => $query,
            'PATH_INFO'            => $path,
            'REQUEST_METHOD'       => $method,
            'REQUEST_URI'          => $path . ( $query ? "?$query" : '' ),
            'SERVER_PORT'          => '8002',
            'SERVER_PROTOCOL'      => 'HTTP/1.1',
            'REMOTE_ADDR'          => '127.0.0.1',
            'HTTP_HOST'            => '127.0.0.1:8002',
            'psgix.input.buffered' => 1,
            'psgi.input'           => IO::String->new($body),
            'CONTENT_LENGTH'       => length($body),
            ( $type ? ( 'CONTENT_TYPE' => $type ) : () ),
            map { ( 'HTTP_' . uc(s/-/_/gr) => $headers{$_} ) }
              keys %headers
        }
    );
}

# Checks that a failed API request did not store a configuration
sub checkConfNotStored {
    my ( $test, $cfgNum ) = @_;
    is( lastConf()->{cfgNum}, $cfgNum, "$test: No configuration stored" );
    count(1);
}

1;

package LLNG::Manager::Test;

use strict;
use Mouse;
use IO::String;

extends 'Lemonldap::NG::Common::PSGI::Cli::Lib';

our $defaultIni = { protection => "none" };

has app => (
    is  => 'rw',
    isa => 'CodeRef',
);

has iniFile => ( is => 'ro', default => "$main::tmpdir/lemonldap-ng.ini" );

has ini => ( is => 'rw', );
has p   => ( is => 'rw', );

sub BUILD {
    my ($self) = @_;
    my $ini = $self->ini;
    foreach my $k ( keys %$defaultIni ) {
        $ini->{$k} //= $defaultIni->{$k};
    }
    if ( $ENV{DEBUG} ) {
        $ini->{logLevel} = 'debug';
    }
    if ( $ENV{LLNGLOGLEVEL} ) {
        $ini->{logLevel} = $ENV{LLNGLOGLEVEL};
    }

    $ini->{configStorage} = { confFile => $self->iniFile };
    $self->ini($ini);

    main::ok( $self->p( Lemonldap::NG::Manager->new($ini) ), 'Manager object' );
    main::ok( $self->p->init($ini),                          'Init' );
    main::ok( $self->app( $self->p->run() ),                 'Manager app' );
    main::count(3);
    return $self;
}

1;
