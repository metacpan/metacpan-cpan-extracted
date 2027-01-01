#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Server.t - the server against plain Perl::Critic

=head1 DESCRIPTION

The contract of the server is that its answer to a request gives what
C<< Perl::Critic->critique >> gives for the same source and options, and that
it answers no other user.  The parts of this test that start a server run it
with F<t/lib/FperlcriticTestServer.pm>, as C<start_server> would.

A policy of this test writes its process ID when it starts, and then waits for 30
seconds, so that a client can cancel a check while it runs.  Perl::Critic
finds its policies when it loads, so the policy is written into C<@INC>
before Perl::Critic loads.

=cut

use File::Path          ();
use File::Slurper::Temp ();
use File::Temp          ();

my $lib;
my $marks;

BEGIN {
    $lib   = File::Temp->newdir;
    $marks = File::Temp->newdir;
    File::Path::make_path("$lib/Perl/Critic/Policy/FperlcriticServerProbe");
    File::Slurper::Temp::write_text( "$lib/Perl/Critic/Policy/FperlcriticServerProbe/Slow.pm", <<"PERL" );
package Perl::Critic::Policy::FperlcriticServerProbe::Slow;
use strict;
use warnings;
use parent 'Perl::Critic::Policy';
use IO::File ();
use Time::HiRes ();
sub supported_parameters { return () }
sub default_severity     { return 5 }
sub default_themes       { return () }
sub applies_to           { return 'PPI::Document' }
sub violates {
    my \$started = IO::File->new( '$marks/started.tmp', '>' ) or die "started: \$!";
    print {\$started} \$\$;
    \$started->close;
    rename '$marks/started.tmp', '$marks/started' or die "rename: \$!";
    Time::HiRes::sleep(30);
    my \$mark = IO::File->new( '$marks/finished', '>' );
    return;
}
1;
PERL
    unshift @INC, "$lib";
}

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use Cpanel::JSON::XS    ();
use Cwd                 ();
use IO::Socket::UNIX    ();
use List::Util          ();
use POSIX               ();
use Perl::Critic        ();
use Perl::Critic::Utils ();
use Term::ANSIColor     ();
use Test::MockModule    ();
use Time::HiRes         ();

use FindBin::libs;
use FperlcriticPoll       ();
use FperlcriticTestServer ();

use App::fperlcritic::Server;

## no critic (Subroutines::ProtectPrivateSubs) -- these subtests are the unit tests of the private subs

my $cache = File::Temp->newdir;
local $ENV{XDG_CACHE_HOME} = "$cache";

my $profile = <<'INI';
only = 1
severity = 1
[BuiltinFunctions::ProhibitStringyEval]
[Miscellanea::ProhibitUselessNoCritic]
[ValuesAndExpressions::ProhibitMagicNumbers]
[CodeLayout::ProhibitHardTabs]
INI

my $fixture = <<"PERL";
my \$used = eval "1 + 1";    ## no critic (ProhibitStringyEval)
my \$magic = 42;
my \$small = 2;    ## no critic (ProhibitMagicNumbers)
my \$plain = eval "3";
\tmy \$tab = "text";
PERL

my $work = File::Temp->newdir;
File::Slurper::Temp::write_text( "$work/critic.ini", $profile );
File::Slurper::Temp::write_text( "$work/slow.ini",   "only = 1\nseverity = 1\n[FperlcriticServerProbe::Slow]\n" );

my $plain = do {
    my @rows;
    foreach my $violation ( Perl::Critic->new( -profile => "$work/critic.ini" )->critique( \$fixture ) ) {
        push @rows, { policy => $violation->policy, line => $violation->line_number, column => $violation->column_number, description => $violation->description };
    }
    \@rows;
};

my $object = sub {
    my $server = bless { server => { children => {} }, fperlcritic => { critics => {}, used => {}, uses => 0, stamps => {}, checked => 0 } }, 'App::fperlcritic::Server';
    return $server;
};

subtest default_values => sub {
    my $values = App::fperlcritic::Server->default_values;
    is( $values->{max_requests},        1,      'a child serves one request, so no policy keeps what it learned' );
    is( $values->{child_communication}, 1,      'a child can tell the parent what to load' );
    is( $values->{serialize},           'none', 'no lock around accept, for one socket' );
};

subtest pre_bind => sub {
    my $mock = Test::MockModule->new('App::fperlcritic::Server')->redefine( fatal => sub { die "fatal: $_[1]\n" } );

    local $ENV{SERVER_STARTER_PORT} = '127.0.0.1:8080=5';
    like( dies { $object->()->pre_bind }, qr/listens[ ]only[ ]on[ ]a[ ]Unix[ ]socket/xs, 'pre_bind refuses a TCP port' );

    my $path   = "$work/bind.sock";
    my $listen = IO::Socket::UNIX->new( Local => $path, Listen => 1 ) or die "Cannot listen on $path: $!";
    local $ENV{SERVER_STARTER_PORT} = "$path=" . $listen->fileno;
    my $server = $object->();
    ok( $server->pre_bind, 'pre_bind takes a Unix socket' );
    my ($sock) = @{ $server->{server}{sock} };
    is( $sock->NS_proto, 'UNIX', 'as a Unix socket of Net::Server' );
    is( $sock->NS_port,  $path,  'at its path' );
};

subtest _check_request => sub {
    my %good = ( type => 'critique', bytes => 3, cwd => "$work" );
    ok( App::fperlcritic::Server::_check_request( {%good} ), 'a request with a type, bytes and an absolute directory is taken' );
    my @bad = (
        [ [], qr/JSON[ ]object/xs ],
        [ +{ %good, type   => 'shell' },                qr/type[ ]critique/xs ],
        [ +{ %good, bytes  => -1 },                     qr/bytes[ ]must/xs ],
        [ +{ %good, bytes  => 16_777_217 },             qr/bytes[ ]must/xs ],
        [ +{ %good, cwd    => 'relative' },             qr/cwd[ ]must/xs ],
        [ +{ %good, cwd    => '/bogus/missing' },       qr/cwd[ ]must/xs ],
        [ +{ %good, file   => [] },                     qr/file[ ]must/xs ],
        [ +{ %good, format => {} },                     qr/format[ ]must/xs ],
        [ +{ %good, critic => [] },                     qr/critic[ ]must/xs ],
        [ +{ %good, critic => { -allow_unsafe => 1 } }, qr/does[ ]not[ ]take[ ]the[ ]option[ ]-allow_unsafe/xs ],
        [ +{ %good, color  => {} },                     qr/color[ ]must/xs ],
    );
    my %files = ( type => 'files', cwd => "$work", paths => [ 'lib', 'bin/foo' ] );
    push @bad,
      [ +{ %files, cwd   => 'relative' }, qr/cwd[ ]must/xs ],
      [ +{ %files, paths => 'lib' },      qr/paths[ ]must/xs ],
      [ +{ %files, paths => [undef] }, qr/paths[ ]must/xs ],
      [ +{ %files, paths => [ ['lib'] ] }, qr/paths[ ]must/xs ],
      [ +{ %files, bytes => 3 }, qr/has[ ]no[ ]source/xs ];

    foreach my $case (@bad) {
        my ( $request, $error ) = @$case;
        like( dies { App::fperlcritic::Server::_check_request($request) }, $error, "a request is refused with $error" );
    }
    ok( App::fperlcritic::Server::_check_request( { %good, bytes => 16_777_216, critic => { -profile => 'x', -severity => 3 } } ), 'up to 16 MiB, with options of Perl::Critic' );
    ok( App::fperlcritic::Server::_check_request( { %good, color => Cpanel::JSON::XS::true() } ),                                  'a color of true or false is taken' );
    ok( App::fperlcritic::Server::_check_request( {%files} ),                                                                      'a request of type files with a list of paths is taken' );
    ok( App::fperlcritic::Server::_check_request( { %files, bytes => 0 } ),                                                        'with no bytes of source' );
};

subtest _perl_files => sub {
    my $tree = File::Temp->newdir;
    File::Path::make_path( "$tree/lib/Foo", "$tree/bin" );
    File::Slurper::Temp::write_text( "$tree/lib/Foo.pm",     "1;\n" );
    File::Slurper::Temp::write_text( "$tree/lib/Foo/Bar.pm", "1;\n" );
    File::Slurper::Temp::write_text( "$tree/lib/notes.txt",  "text\n" );
    File::Slurper::Temp::write_text( "$tree/bin/foo",        "#!/usr/bin/perl\n1;\n" );
    my $back  = Cwd::getcwd();
    my $reply = App::fperlcritic::Server::_perl_files( { cwd => "$tree", paths => [ 'lib', 'bin/foo' ] } );
    my @plain = do { chdir "$tree" or die "chdir: $!"; ( Perl::Critic::Utils::all_perl_files('lib'), 'bin/foo' ) };
    chdir $back or die "chdir: $!";
    is( $reply, { type => 'files', files => \@plain }, 'the Perl files of a directory, as perlcritic finds them, in its order, and each file as it is' );
};

subtest _format => sub {
    my $default = Perl::Critic->new( -profile => "$work/critic.ini" );
    is( App::fperlcritic::Server::_format( $default, 0 ), Perl::Critic::Utils::verbosity_to_format(4), 'the default verbosity for one file' );
    is( App::fperlcritic::Server::_format( $default, 1 ), Perl::Critic::Utils::verbosity_to_format(5), 'with the name of the file for several, as perlcritic gives it' );
    my $eight = Perl::Critic->new( -profile => "$work/critic.ini", -verbose => 8 );
    is( App::fperlcritic::Server::_format( $eight, 1 ), Perl::Critic::Utils::verbosity_to_format(8), 'and the verbosity of the profile when it is not the default' );
};

subtest _colored => sub {
    my $critic = Perl::Critic->new( -profile => "$work/critic.ini", '-color-severity-highest' => 'bold red', '-color-severity-low' => q{} );
    Perl::Critic::Violation::set_format("%m\n");
    my %by_severity;
    foreach my $violation ( $critic->critique( \$fixture ) ) { $by_severity{ $violation->severity } = $violation }
    is( App::fperlcritic::Server::_colored( $by_severity{5}, $critic->config ), Term::ANSIColor::colored( 'Expression form of "eval"', 'bold red' ) . "\n", 'a violation in the color of its severity, with the newline after the color ends' );
    is( App::fperlcritic::Server::_colored( $by_severity{2}, $critic->config ), "$by_severity{2}",                                                          'and as it is when its severity has no color' );
};

subtest _key => sub {
    my $request = { cwd => "$work", critic => { -profile => 'critic.ini' } };
    my $key     = App::fperlcritic::Server::_key($request);
    ok( defined $key, 'a request that names a profile has a key' );
    is( App::fperlcritic::Server::_key( { cwd => "$work", critic => { -profile => "$work/critic.ini" } } ), $key, 'the same key for the same profile by an absolute path' );
    isnt( App::fperlcritic::Server::_key( { %$request, critic => { -profile => 'critic.ini', -severity => 2 } } ), $key, 'another key for other options' );
    is( App::fperlcritic::Server::_key( { cwd => "$work", critic => { -profile => 'missing.ini' } } ), undef, 'no key for a profile that is not there' );

    my $mtime = ( stat "$work/critic.ini" )[9];
    utime $mtime + 5, $mtime + 5, "$work/critic.ini" or die "utime: $!";
    isnt( App::fperlcritic::Server::_key($request), $key, 'another key after an edit of the profile' );

    local $ENV{PERLCRITIC} = undef;
    local $ENV{HOME}       = '/bogus/home';
    my $none = App::fperlcritic::Server::_key( { cwd => "$work" } );
    File::Slurper::Temp::write_text( "$work/.perlcriticrc", "severity = 5\n" );
    isnt( App::fperlcritic::Server::_key( { cwd => "$work" } ), $none, 'with no profile named, a .perlcriticrc in the directory changes the key' );
    unlink "$work/.perlcriticrc";
};

subtest _from_this_user => sub {
    my ($one) = IO::Socket::UNIX->socketpair( Socket::AF_UNIX(), Socket::SOCK_STREAM(), Socket::PF_UNSPEC() ) or die "socketpair: $!";
    ok( $object->()->_from_this_user($one), 'a client of this user is answered' );
  SKIP: {
        skip 'SO_PEERCRED is Linux only', 1 if !defined eval { Socket::SO_PEERCRED() };
        my $other = Test::MockModule->new('IO::Socket')->redefine( getsockopt => sub { return pack 'lll', 1, $< + 1, 1 } );
        ok( !$object->()->_from_this_user($one), 'a client of another user is not' );
    }
};

subtest process_request => sub {
    my ( $near, $far ) = IO::Socket::UNIX->socketpair( Socket::AF_UNIX(), Socket::SOCK_STREAM(), Socket::PF_UNSPEC() ) or die "socketpair: $!";
    my $server = $object->();
    $server->{server}{client} = $near;
    my $mock = Test::MockModule->new('App::fperlcritic::Server');
    $mock->redefine( _from_this_user => sub { return 1 } );
    $mock->redefine( _request        => sub { return { type => 'critique' } } );
    my $during;
    $mock->redefine(
        _critique => sub {
            $during = $SIG{HUP};
            kill 'HUP', $$ or die "kill: $!";
            return { type => 'result', output => 'checked' };
        }
    );

    my $hups    = 0;
    my $handler = sub { $hups++ };    # as the HUP handler of a child of Net::Server::PreFork does
    local $SIG{HUP} = $handler;
    $server->process_request;
    my $reply = Cpanel::JSON::XS->new->decode( $far->getline );
    is( $reply,    { type => 'result', output => 'checked' }, 'a child answers a request' );
    is( $during,   'IGNORE',                                  'and ignores HUP while it checks, so that App::fperlcritic::Isolated keeps it ignored for MCE' );
    is( $hups,     0,                                         'so a HUP from the parent then does not reach the handler of the child' );
    is( $SIG{HUP}, $handler,                                  'and the child has its handler back after the request' );
};

subtest 'the modules' => sub {
    my $file   = "$work/Module.pm";
    my $module = IO::File->new( $file, '>' ) or die "Cannot write $file: $!";
    print {$module} "1;\n";
    $module->close;

    my $server = $object->();
    local $INC{'FperlcriticServerProbe/Module.pm'} = $file;
    $server->_stamp_modules;
    is( $server->changed_module, undef, 'no module changed after its stamp' );

    my $asked = 0;
    my $mock  = Test::MockModule->new('App::fperlcritic::Server')->redefine( ask_for_restart => sub { $asked++; return 1 } )->redefine( log => sub { return } );
    $server->idle_loop_hook;
    is( $asked, 0, 'idle_loop_hook asks for no restart while nothing changed' );

    my $mtime = ( stat $file )[9];
    utime $mtime + 5, $mtime + 5, $file or die "utime: $!";
    is( $server->changed_module, $file, 'changed_module names a module that changed on disk' );
    $server->{fperlcritic}{checked} = 0;
    $server->idle_loop_hook;
    is( $asked, 1, 'idle_loop_hook then asks Server::Starter for a new server' );
    $server->{fperlcritic}{checked} -= 60;
    $server->idle_loop_hook;
    is( $asked, 1, 'once, and not again a minute later, while Server::Starter starts the new one' );
};

subtest child_is_talking_hook => sub {
    my $server = $object->();
    my @learned;
    my $mock = Test::MockModule->new('App::fperlcritic::Server')->redefine(
        _learn => sub {
            my ( $self, $key ) = @_;
            push @learned, $key;
            $self->{fperlcritic}{critics}{$key} = 1;
            return 1;
        }
    );
    my $tell = sub {
        my ( $one, $two ) = IO::Socket::UNIX->socketpair( Socket::AF_UNIX(), Socket::SOCK_STREAM(), Socket::PF_UNSPEC() ) or die "socketpair: $!";
        $two->syswrite( Cpanel::JSON::XS->new->encode( $_[0] ) . "\n" );
        $two->close;
        return $server->child_is_talking_hook($one);
    };
    my $request = { cwd => "$work", critic => { -profile => 'critic.ini' } };
    $tell->( { type => 'learn', key => 'ignored', request => $request } );
    is( \@learned, [ App::fperlcritic::Server::_key($request) ], 'the parent learns the profile of a request, by the key that it works out itself' );
    $tell->( { type => 'learn', request => $request } );
    is( scalar @learned, 1, 'and not again' );
    $tell->( { type => 'learn', request => { cwd => "$work", critic => { -profile => 'missing.ini' } } } );
    is( scalar @learned, 1, 'nor a profile that is not there' );

    $tell->( { type => 'used', key => 'some key' } );
    is( $server->{fperlcritic}{used}{'some key'}, 1, 'a child that used a profile marks it' );

    my ($one) = IO::Socket::UNIX->socketpair( Socket::AF_UNIX(), Socket::SOCK_STREAM(), Socket::PF_UNSPEC() ) or die "socketpair: $!";
    $one->close;
    ok( $server->child_is_talking_hook($one), 'a closed socket of a child that exited is no error' );
};

subtest _learn => sub {
    my $server = $object->();
    my @hup;
    my $mock = Test::MockModule->new('App::fperlcritic::Server')->redefine( _replace_waiting => sub { push @hup, 1; return 1 } );
    my @keys;
    foreach my $severity ( 1 .. 9 ) {
        my $request = { cwd => "$work", critic => { -profile => 'critic.ini', -severity => ( $severity % 5 ) + 1, -theme => "t$severity" } };
        my $key     = App::fperlcritic::Server::_key($request);
        push @keys, $key;
        ok( $server->_learn( $key, $request ), "_learn loads profile $severity" ) if $severity == 1;
        $server->_learn( $key, $request )                                         if $severity > 1;
    }
    ok( $server->{fperlcritic}{critics}{ $keys[-1] }->isa('Perl::Critic'), 'the parent keeps the Perl::Critic of each profile' );
    is( scalar keys %{ $server->{fperlcritic}{critics} }, 8, 'up to eight' );
    ok( !exists $server->{fperlcritic}{critics}{ $keys[0] }, 'and drops the one that was used least lately' );
    is( scalar @hup, 9, 'and replaces the children that wait, after each' );
};

subtest _document => sub {
    my @shared;
    my $mock   = Test::MockModule->new('Perl::Critic::Distribution')->redefine( use_document => sub { push @shared, [ @_[ 1, 2 ] ]; return 1 } );
    my $critic = Perl::Critic->new( -profile => "$work/critic.ini" );
    my $doc    = App::fperlcritic::Server::_document( $critic, $fixture, 'lib/Fixture.pm', '/bogus' );
    is( $doc->filename,         'lib/Fixture.pm',        'the document has the name of the file as the request gives it' );
    is( scalar @shared,         1,                       'and is given to Perl::Critic::Distribution, which then reads it in place of the file on disk' );
    is( $shared[0][0],          '/bogus/lib/Fixture.pm', 'for that file, in the directory of the request' );
    is( $shared[0][1]->content, $fixture,                'with the source of the request' );
    my ($violation) = $critic->critique($doc);
    is( $violation->logical_filename, 'lib/Fixture.pm', 'a violation names the file as perlcritic does, for %f' );

    @shared = ();
    App::fperlcritic::Server::_document( $critic, $fixture, undef, '/bogus' );
    is( \@shared, [], 'a source with no file is not given to it' );
};

subtest _replace_waiting => sub {
    my %children;
    my ( $ready, $tell ) = IO::Socket::UNIX->socketpair( Socket::AF_UNIX(), Socket::SOCK_STREAM(), Socket::PF_UNSPEC() ) or die "socketpair: $!";
    foreach my $status (qw( waiting processing )) {
        my $pid = fork // die "fork: $!";
        if ( !$pid ) {
            local $SIG{HUP} = sub { POSIX::_exit(0) };
            $tell->syswrite("\n");
            Time::HiRes::sleep(30);
            POSIX::_exit(1);
        }
        $children{$pid} = { status => $status };
    }
    foreach my $pid ( keys %children ) { $ready->getline // die "A child ended before it had its handler of HUP: $pid\n" }
    my $server = $object->();
    $server->{server}{children} = \%children;
    $server->_replace_waiting;
    my %by_status = map { ( $children{$_}{status} => $_ ) } keys %children;
    is( waitpid( $by_status{waiting}, 0 ),                   $by_status{waiting}, 'a child that waits is asked to exit' );
    is( $?,                                                  0,                   'by HUP, and not after its 30 seconds' );
    is( waitpid( $by_status{processing}, POSIX::WNOHANG() ), 0,                   'a child that checks a request is not' );
    kill 'KILL', $by_status{processing};
    waitpid $by_status{processing}, 0;
};

# Send one request and give the connection and a sub that reads the answer.
my $ask = sub {
    my ( $path, %request ) = @_;
    my $source = delete $request{source} // $fixture;
    my $client = IO::Socket::UNIX->new( Peer => $path ) or die "Cannot connect to $path: $!";
    $client->syswrite( Cpanel::JSON::XS->new->encode( { type => 'critique', bytes => length $source, cwd => "$work", %request } ) . "\n" . $source );
    return ( $client, sub { my $line = $client->getline; return defined $line ? Cpanel::JSON::XS->new->decode($line) : undef } );
};

my $rows = sub {
    my ($reply) = @_;
    return [ map { { policy => $_->{policy}, line => $_->{line}, column => $_->{column}, description => $_->{description} } } @{ $reply->{violations} // [] } ];
};

subtest 'a server' => sub {
    my ($dir) = FperlcriticTestServer::with_server(
        sub {
            my ( $server_dir, $path ) = @_;

            my %request = ( file => 'lib/Fixture.pm', critic => { -profile => 'critic.ini' }, format => "%l:%c:%p\n" );
            my ( undef, $answer ) = $ask->( $path, %request );
            my $first = $answer->();
            is( $first->{type},  'result', 'the server answers a request' );
            is( $rows->($first), $plain,   'with what Perl::Critic gives' );
            ok( !$first->{loaded}, 'and says that it had to load the profile' );
            like( $first->{output}, qr/\A2:13:ValuesAndExpressions::ProhibitMagicNumbers\n/xs, 'in the format of the request' );
            is( $first->{policies}, 4, 'and says how many policies ran' );

            my ( undef, $colored ) = $ask->( $path, %request, color => Cpanel::JSON::XS::true() );
            like( $colored->()->{output}, qr/\e\[/xs, 'a request for color gets the colors of the severities' );

            my $lister = IO::Socket::UNIX->new( Peer => $path ) or die "Cannot connect to $path: $!";
            $lister->syswrite( Cpanel::JSON::XS->new->encode( { type => 'files', cwd => "$work", paths => ['critic.ini'] } ) . "\n" );
            is( Cpanel::JSON::XS->new->decode( $lister->getline ), { type => 'files', files => ['critic.ini'] }, 'a request of type files gets the files' );

            my $later = FperlcriticPoll::poll(
                sub {
                    my ( undef, $again ) = $ask->( $path, %request );
                    my $reply = $again->();
                    return $reply->{loaded} ? $reply : undef;
                },
                30
            );
            ok( $later, 'a later request finds the profile loaded' );
            is( $rows->($later), $plain, 'and gives the same violations' );

            my ( undef, $refused ) = $ask->( $path, %request, critic => { -allow_unsafe => 1 } );
            like( $refused->()->{message}, qr/does[ ]not[ ]take[ ]the[ ]option/xs, 'a request that the server does not take gets an error' );

            my $client = IO::Socket::UNIX->new( Peer => $path ) or die "Cannot connect: $!";
            $client->syswrite("not json\n");
            is( Cpanel::JSON::XS->new->decode( $client->getline )->{type}, 'error', 'so does a line that is not JSON' );

            my ( $slow, undef ) = $ask->( $path, critic => { -profile => 'slow.ini' } );
            ok( FperlcriticPoll::poll( sub { -e "$marks/started" } ), 'a check starts that runs for 30 seconds' );
            my $started = IO::File->new( "$marks/started", '<' ) or die "Cannot read $marks/started: $!";
            my $checker = $started->getline;
            $slow->close;
            ok( FperlcriticPoll::poll( sub { !kill 0, $checker } ), 'a client that closes the connection stops its check' );
            ok( !-e "$marks/finished",                              'before the check finishes' );

            my ( undef, $after ) = $ask->( $path, %request );
            is( $rows->( $after->() ), $plain, 'and the server answers the next request' );

            return $server_dir;
        }
    );
    my $log = IO::File->new( "$dir/server.log", '<' );
    my @log = $log ? $log->getlines : ();
    ok( ( List::Util::none { /readline|died unexpectedly/xs } @log ), 'the log of the server has no error' ) or diag @log;
};

done_testing;
