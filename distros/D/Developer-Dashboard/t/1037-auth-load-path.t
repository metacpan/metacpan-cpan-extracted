use strict;
use warnings;

use Capture::Tiny qw(capture);
use Config ();
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;
use Test::More;

# Item 71, the product half: a d2 auth command must not carry the
# web stack. The staged auth helper execs _dashboard-core, whose
# require block loads Web::App and Web::Server alongside Auth;
# Web::Server loads IO::Socket::SSL at compile time, and with it
# Net::SSLeay - the dependency set's only libcrypto linker. On a
# machine where a second libcrypto is present, that unneeded load
# is the clash surface: the auth files abort, and d2 auth add-user
# dies at exit 134 with the user uncreated. These pins drive the
# real command path with a %INC witness (Local::IncSuspectDump,
# loaded into every perl of the chain through PERL5OPT) and assert
# both halves of the behaviour: the command works, and no process
# in its chain loaded the SSL or web stack to do it.

my $repo      = File::Spec->catdir( $FindBin::Bin, '..' );
my $perl      = $^X;
my $lib       = File::Spec->catdir( $repo, 'lib' );
my $tlib      = File::Spec->catdir( $FindBin::Bin, 'lib' );
my $dashboard = File::Spec->catfile( $repo, 'bin', 'd2' );
my $home      = tempdir( CLEANUP => 1 );
my $dump      = File::Spec->catfile( $home, 'inc-dump.txt' );

sub _run_auth {
    my (@args) = @_;
    my $status;
    my ( $stdout, $stderr ) = capture { $status = system $perl, "-I$lib", $dashboard, @args };
    return ( $stdout . $stderr, $status >> 8, $status & 127 );
}

my ( $add_out, $add_exit, $add_signal );
my ( $list_out, $list_exit, $list_signal );
{
    local $ENV{HOME}       = $home;
    local $ENV{PERL5LIB}   = join( $Config::Config{path_sep}, $tlib, defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : () );
    local $ENV{PERL5OPT}   = '-MLocal::IncSuspectDump';
    local $ENV{DD_INC_DUMP} = $dump;
    ( $add_out, $add_exit, $add_signal ) = _run_auth( 'auth', 'add-user', 'loadpath', 'load-pass-123' );
    ( $list_out, $list_exit, $list_signal ) = _run_auth( 'auth', 'list-users' );
}

is( $add_exit, 0, 'd2 auth add-user exits 0' );
is( $add_signal, 0, 'd2 auth add-user is not killed by a signal' );
like( $add_out, qr/"username"\s*:\s*"loadpath"/, 'add-user reports the created user' );
is( $list_exit, 0, 'd2 auth list-users exits 0' );
like( $list_out, qr/"username"\s*:\s*"loadpath"/, 'list-users shows the created user' );

my @suspects;
if ( open my $fh, '<', $dump ) {
    @suspects = <$fh>;
    close $fh;
}
chomp @suspects;
is( scalar @suspects, 0,
    'no process in the auth command chain loaded the SSL or web stack' )
  or diag("loaded unnecessarily: @suspects");

done_testing;

__END__

=pod

=head1 NAME

t/1037-auth-load-path.t - the d2 auth command path loads no SSL or web stack

=head1 PURPOSE

Drive the real d2 auth add-user and list-users commands with a
%INC witness loaded into every perl process of the chain, and
assert the command completes while no process in the chain loaded
IO::Socket::SSL, Net::SSLeay, Dancer2 or the product web stack -
the unneeded libcrypto surface behind the item 71 aborts.

=head1 WHY IT EXISTS

Item 71: on a machine with two libcrypto implementations present,
processes carrying both abort with signal 6. The Auth stack needs
no SSL and no web stack, yet the staged core loader required both
into every auth command process, so d2 auth add-user died at exit
134 with the user uncreated. The remedy is a load-path behaviour -
the auth command working without those loads - and this file is
its pin: the completion assertions guard the function, the
witness assertion guards the load.

=head1 WHEN TO USE

Run whenever the staged core loader's require set changes,
whenever a helper command's load path is touched, and on any
machine where an auth command aborts or prints the unsafe-load
libcrypto warning.

=head1 HOW TO USE

    prove -v t/1037-auth-load-path.t

The file runs bin/d2 in a fresh temporary HOME with
Local::IncSuspectDump loaded through PERL5OPT, so every perl in
the chain records any suspect module it loaded; the last
assertion reads that record.

=head1 WHAT USES IT

Nothing calls this file; it is a suite test. The witness module
it drives is t/lib/Local/IncSuspectDump.pm, and the behaviour it
pins belongs to share/private-cli/_dashboard-core and the
helpers staged from share/private-cli/.

=head1 EXAMPLES

On an unaffected machine before the load-path fix, the five
behaviour assertions pass and the witness assertion fails,
naming the loaded modules:

    IO/Socket/SSL.pm
    Net/SSLeay.pm
    Dancer2.pm
    Developer/Dashboard/Web/App.pm
    Developer/Dashboard/Web/Server.pm

After the fix the witness record is empty and the file passes
in full.

=cut
