#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Command.t - fperlcritic against perlcritic

=head1 DESCRIPTION

The contract of the command is that it prints what F<perlcritic> prints for
the same command line, with the same exit status, whether the server answers
or not.  The unit tests mock the client.  The last subtest starts a real
server and compares the report of each command line with the report of
L<Perl::Critic::Command>, which is F<perlcritic>.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use Capture::Tiny         ();
use Cwd                   ();
use File::Path            ();
use File::Slurper::Temp   ();
use File::Temp            ();
use IO::File              ();
use List::Util            ();
use Perl::Critic::Command ();
use Test::MockModule      ();

use FindBin::libs;
use FperlcriticTestServer ();

use App::fperlcritic::Command;

# The checks save the costs of the policies, by default in this directory.
my $cache = File::Temp->newdir;
local $ENV{XDG_CACHE_HOME} = "$cache";

my $tree = File::Temp->newdir;
File::Path::make_path("$tree/lib/Tree");
File::Slurper::Temp::write_text( "$tree/.perlcriticrc", <<'INI' );
only = 1
severity = 1
color = 1
[BuiltinFunctions::ProhibitStringyEval]
[ValuesAndExpressions::ProhibitMagicNumbers]
[Modules::RequireVersionVar]
[Modules::RequireEndWithOne]
INI
File::Slurper::Temp::write_text( "$tree/lib/Tree.pm",       "package Tree;\nmy \$magic = 42;\nmy \$code = eval \"1\";\n" );
File::Slurper::Temp::write_text( "$tree/lib/Tree/Clean.pm", "package Tree::Clean;\nour \$VERSION = 1;\n1;\n" );

# Run the code in the tree, and give what it printed and what it returned.
sub in_tree {
    my ($code) = @_;
    my $back = Cwd::getcwd();
    chdir "$tree" or die "chdir: $!";
    my ( $out, $err, $status ) = Capture::Tiny::capture( sub { $code->() } );
    chdir $back or die "chdir: $!";
    return ( $out, $status, $err );
}

subtest served_options => sub {
    my ( $opts, $paths ) = App::fperlcritic::Command::served_options(qw( -3 --profile x.ini --top --nocolor lib bin/foo ));
    is( $opts,                                                                                           { 3 => 1, profile => 'x.ini', top => 0, color => 0 },                 'the options of perlcritic that the server answers for' );
    is( $paths,                                                                                          [qw( lib bin/foo )],                                                  'and the paths after them' );
    is( [ ( App::fperlcritic::Command::served_options(qw( -p x.ini -s ProhibitStringyEval lib )) )[0] ], [ { profile => 'x.ini', 'single-policy' => 'ProhibitStringyEval' } ], 'with their short names' );

    my @cold = ( [qw( --statistics lib )], [qw( --count lib )], [qw( --noprofile --profile x.ini lib )], [qw( --verbose odd lib )], [qw( --top -1 lib )], [qw( --severity 0 lib )], [qw( --severity 6 lib )], );
    foreach my $argv (@cold) {
        is( [ App::fperlcritic::Command::served_options(@$argv) ], [], "the server does not answer for @$argv" );
    }
    is( [ ( App::fperlcritic::Command::served_options(qw( --severity 5 lib )) )[0] ], [ { severity => 5 } ], 'up to severity 5' );
    is( [ ( App::fperlcritic::Command::served_options(qw( --severity 1 lib )) )[0] ], [ { severity => 1 } ], 'from severity 1' );
};

subtest critic_options => sub {
    my $client  = Test::MockModule->new('App::fperlcritic::Client')->redefine( profile => sub { return '/bogus/.perlcriticrc' } );
    my $options = sub { return App::fperlcritic::Command::critic_options( $_[0], App::fperlcritic::Client->new ) };
    is( $options->( {} ),                                                 { -profile => '/bogus/.perlcriticrc' },                             'the profile is always named, as the client finds it' );
    is( $options->( { profile => 'x.ini' } ),                             { -profile => 'x.ini' },                                            'or as the command line names it' );
    is( $options->( { noprofile => 1 } ),                                 { -profile => q{} },                                                'and --noprofile is the empty profile' );
    is( $options->( { severity => 4, harsh => 1, 2 => 1 } )->{-severity}, 4,                                                                  'an explicit severity wins over the shortcuts, as perlcritic gives it' );
    is( $options->( { gentle => 1, harsh => 1 } )->{-severity},           'harsh',                                                            'of the names of severities, the lowest wins' );
    is( $options->( { 5 => 1, 2 => 1 } )->{-severity},                    2,                                                                  'and of the numbers' );
    is( $options->( { top => 0 } ),                                       { -profile => '/bogus/.perlcriticrc', -severity => 1, -top => 20 }, '--top with no number is the top 20, of every severity' );
    is( $options->( { top => 5, severity => 3 } ),                        { -profile => '/bogus/.perlcriticrc', -severity => 3, -top => 5 },  'and --top keeps a severity that is given' );
    is(
        $options->( { exclude => ['Magic'], include => ['Eval'], force => 0, only => 1, 'single-policy' => 'Eval', theme => 'core', verbose => 8 } ),
        { -profile => '/bogus/.perlcriticrc', -exclude => ['Magic'], -include => ['Eval'], -force => 0, -only => 1, '-single-policy' => 'Eval', -theme => 'core', -verbose => 8 },
        'the other options go to Perl::Critic as they are'
    );
};

subtest file_source => sub {
    is( App::fperlcritic::Command::file_source("$tree/lib/Tree/Clean.pm"), "package Tree::Clean;\nour \$VERSION = 1;\n1;\n", 'file_source gives what the file holds' );
    like( dies { App::fperlcritic::Command::file_source("$tree/bogus.pm") }, qr/Cannot[ ]read/xs, 'and dies for a file that is not there' );
};

subtest served => sub {
    my ( @asked, %answer );
    my $client = Test::MockModule->new('App::fperlcritic::Client')->redefine(
        critique => sub {
            my ( undef, %request ) = @_;
            push @asked, \%request;
            return $answer{ $request{file} };
        }
    )->redefine( perl_files => sub { return [ 'lib/Tree.pm', 'lib/Tree/Clean.pm' ] } );
    %answer = (
        'lib/Tree.pm'       => { type => 'result', policies => 4, output => "found\n", violations => [ {} ] },
        'lib/Tree/Clean.pm' => { type => 'result', policies => 4, output => q{},       violations => [] },
    );

    my ( $out, $status ) = in_tree( sub { App::fperlcritic::Command->served('lib') } );
    is( $out,                                   "found\nlib/Tree/Clean.pm source OK\n",                       'served prints each report, and says that a file with no violation is OK' );
    is( $status,                                2,                                                            'and returns 2 for violations, as perlcritic exits' );
    is( [ map { $_->{several_files} } @asked ], [ 1, 1 ],                                                     'it says that it checks several files, for the format' );
    is( $asked[0]{source},                      "package Tree;\nmy \$magic = 42;\nmy \$code = eval \"1\";\n", 'it sends the bytes of each file' );
    is( $asked[0]{color},                       undef,                                                        'and leaves the colors to the profile when the command line does not say' );

    @asked = ();
    ( $out, $status ) = in_tree( sub { App::fperlcritic::Command->served(qw( --quiet --nocolor lib/Tree/Clean.pm )) } );
    is( [ $out, $status ],                             [ q{}, 0 ], 'with --quiet, nothing for a file with no violation, and 0' );
    is( [ @{ $asked[0] }{qw( several_files color )} ], [ 0,   0 ], 'for one file, with no colors' );

    $answer{'lib/Tree/Clean.pm'}{policies} = 0;
    ( $out, $status ) = in_tree( sub { App::fperlcritic::Command->served('lib') } );
    is( [ $out, $status ], [ q{}, undef ], 'a check with no policies is for the cold check, which dies as perlcritic does, and nothing is printed' );

    File::Slurper::Temp::write_text( "$tree/-", "1;\n" );
    $answer{q{-}} = { type => 'result', policies => 4, output => q{}, violations => [] };
    is( [ ( in_tree( sub { App::fperlcritic::Command->served('-') } ) )[1] ], [undef], 'so is a check of standard input, which - is to perlcritic, even when a file has that name' );
    unlink "$tree/-" or die "unlink: $!";
    is( [ ( in_tree( sub { App::fperlcritic::Command->served('lib/Bogus.pm') } ) )[1] ],         [undef], 'and of a path that is not there' );
    is( [ ( in_tree( sub { App::fperlcritic::Command->served(qw( --statistics lib )) } ) )[1] ], [undef], 'and an option that the server does not take' );
};

subtest run => sub {
    my @called;
    my $command = Test::MockModule->new('App::fperlcritic::Command')->redefine( cold => sub { push @called, [ @_[ 1 .. $#_ ] ]; return 7 } );
    $command->redefine( served => sub { return 2 } );
    is( App::fperlcritic::Command->run('lib'), 2,  'run gives the status of the server when it answers' );
    is( \@called,                              [], 'with no cold check' );
    $command->redefine( served => sub { return } );
    is( App::fperlcritic::Command->run( '-3', 'lib' ), 7, 'and the status of the cold check when it cannot' );
    $command->redefine( served => sub { die "No fperlcritic-server listens\n" } );
    is( App::fperlcritic::Command->run( '-3', 'lib' ), 7,                                    'or when the server fails' );
    is( \@called,                                      [ [ '-3', 'lib' ], [ '-3', 'lib' ] ], 'which gets the whole command line' );
};

# What perlcritic prints for a command line, and its exit status.
sub perlcritic {
    my (@argv) = @_;
    return in_tree( sub { local @ARGV = @argv; Perl::Critic::Command::run() } );
}

my @command_lines = (
    ['lib/Tree.pm'],
    ['lib'],
    [qw( lib/Tree.pm lib/Tree/Clean.pm )],
    [qw( --nocolor -5 lib )],
    [qw( --quiet --top 1 lib )],
    [qw( --verbose %f:%l:%m\n lib/Tree.pm )],
    [qw( --single-policy ProhibitMagicNumbers lib/Tree/Clean.pm )],
);
my %plain = map { ( "@$_" => [ ( perlcritic(@$_) )[ 0, 1 ] ] ) } @command_lines;
like( $plain{'lib/Tree.pm'}[0], qr/\e\[/xs, 'perlcritic colors the report, as the profile asks' );

subtest cold => sub {
    local $ENV{FPERLCRITIC_SOCKET} = '/bogus/fperlcritic.sock';
    foreach my $argv (@command_lines) {
        is( [ ( in_tree( sub { App::fperlcritic::Command->run(@$argv) } ) )[ 0, 1 ] ], $plain{"@$argv"}, "with no server, fperlcritic @$argv prints what perlcritic prints" );
    }
};

subtest 'through a server' => sub {

    # A cold check here is a failure, which names why the server did not answer.
    my $command = Test::MockModule->new('App::fperlcritic::Command');
    my $served  = $command->original('served');
    my $why     = 'it did not say';
    $command->redefine(
        served => sub {
            my $status = eval { $served->(@_) };
            $why = $@ || 'served gave up';
            die $@ if $@;
            return $status;
        }
    );
    $command->redefine( cold => sub { die "a cold check, because $why\n" } );
    my ($dir) = FperlcriticTestServer::with_server(
        sub {
            my ( $server_dir, $path ) = @_;
            local $ENV{FPERLCRITIC_SOCKET} = $path;
            foreach my $argv (@command_lines) {
                is( [ ( in_tree( sub { App::fperlcritic::Command->run(@$argv) } ) )[ 0, 1 ] ], $plain{"@$argv"}, "through the server, fperlcritic @$argv prints what perlcritic prints" );
            }
            return $server_dir;
        }
    );
    my $log = IO::File->new( "$dir/server.log", '<' ) or die "Cannot read the log of the server: $!";
    my @log = $log->getlines;
    ok( ( List::Util::none { /died[ ]unexpectedly|error/xsi } @log ), 'the log of the server has no error' ) or diag @log;
};

done_testing;
