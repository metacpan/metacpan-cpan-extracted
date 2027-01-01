package App::fperlcritic::Command 0.006;

# ABSTRACT: Check files as perlcritic does, through fperlcritic-server when it listens

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Getopt::Long ();
use IO::File     ();
use List::Util   ();
use Readonly     ();

use App::fperlcritic::Client ();


# The options of perlcritic that the server can answer for, in the
# specification of Getopt::Long that perlcritic gives them.
Readonly::Array my @SERVED => qw(
  5 4 3 2 1 brutal cruel harsh stern gentle
  exclude=s@ include=s@ force! only! noprofile profile|p=s quiet
  severity=i single-policy|s=s theme=s top:i verbose=s color|colour!
);

# The names of the severities, from the lowest, as perlcritic orders them.
Readonly::Array my @SEVERITY_NAMES => qw( brutal cruel harsh stern gentle );

# The options of perlcritic that go to Perl::Critic->new as they are.
Readonly::Array my @CRITIC_OPTIONS => qw( exclude include force only single-policy theme top verbose );

# How many violations --top reports when it is given no number.
Readonly::Scalar my $TOP => 20;

# The lowest and the highest severity.
Readonly::Scalar my $LOWEST  => 1;
Readonly::Scalar my $HIGHEST => 5;

# The exit status of a check that found violations.
Readonly::Scalar my $HAD_VIOLATIONS => 2;

# Check the files of a command line of perlcritic, through the server when
# it can answer, and in this process when it cannot.
# @param   @argv  Str  each word of the command line, as perlcritic takes it
# @returns Int  the exit status of perlcritic
# @example exit App::fperlcritic::Command->run( '--severity', 3, 'lib' );
sub run {
    my ( $class, @argv ) = @_;
    my $served = eval { $class->served(@argv) };
    return $served if defined $served;
    return $class->cold(@argv);
}

# Check the files of a command line through the server, and print the report.
# @param   @argv  Str  each word of the command line, as perlcritic takes it
# @returns Maybe[Int]  the exit status of perlcritic, or undef when the server cannot answer for the command line
# @throws  dies when the server cannot answer for a file
# @example my $status = App::fperlcritic::Command->served('lib/Foo.pm');
sub served {
    my ( $class, @argv ) = @_;
    return if -t *STDOUT;    ## no critic (InputOutput::ProhibitInteractiveTest) -- the test that perlcritic makes for its colors and its pager
    my ( $opts, $paths ) = served_options(@argv) or return;
    return if !@$paths || ( @$paths == 1 && $paths->[0] eq q{-} );
    return if List::Util::any { !-e } @$paths;

    my $client = App::fperlcritic::Client->new;
    my $critic = critic_options( $opts, $client );
    my @files  = ( List::Util::any { -d } @$paths ) ? @{ $client->perl_files( paths => $paths ) } : @$paths;
    return if !@files;

    my $report     = q{};
    my $violations = 0;
    foreach my $file (@files) {
        my $source = file_source($file);
        my $reply  = $client->critique(
            file          => $file,
            source        => $source,
            critic        => $critic,
            several_files => @files > 1             ? 1                          : 0,
            color         => defined $opts->{color} ? ( $opts->{color} ? 1 : 0 ) : undef,
        );
        return if !$reply->{policies};
        my $found = @{ $reply->{violations} };
        $violations += $found;
        $report .= $found || $opts->{quiet} ? $reply->{output} : "$file source OK\n";
    }
    print $report;
    return $violations ? $HAD_VIOLATIONS : 0;
}

# Check the files of a command line in this process, as perlcritic does, with
# the speedups of this distribution.
# @param   @argv  Str  each word of the command line, as perlcritic takes it
# @returns Int  the exit status of perlcritic
# @example my $status = App::fperlcritic::Command->cold('lib/Foo.pm');
sub cold {
    my ( $class, @argv ) = @_;

    # Loaded only here, because the load of Perl::Critic is what a check
    # through the server saves.
    require App::fperlcritic;
    require Perl::Critic::Command;
    'App::fperlcritic'->install;
    local @ARGV = @argv;
    return Perl::Critic::Command::run();
}

# The options and the paths of a command line, when the server can answer
# for every option and its value.
# @param   @argv  Str  each word of the command line, as perlcritic takes it
# @returns List  a reference to the options by name, without their dashes, and a reference to the paths, or an empty list
# @example my ( $opts, $paths ) = App::fperlcritic::Command::served_options( '-3', 'lib' );
sub served_options {
    my (@argv) = @_;
    my %opts;
    my $parser = Getopt::Long::Parser->new( config => ['no_ignore_case'] );

    # The cold check reports an option that the server does not take.
    local $SIG{__WARN__} = sub { };
    local @ARGV = @argv;
    $parser->getoptions( \%opts, @SERVED ) or return;
    return if exists $opts{noprofile} && defined $opts{profile};
    return if defined $opts{verbose}  && $opts{verbose} !~ m/(?:\d+|%[mfFlcCedrpPs])/xs;
    return if defined $opts{top}      && $opts{top} < 0;
    return if defined $opts{severity} && ( $opts{severity} < $LOWEST || $opts{severity} > $HIGHEST );
    return ( \%opts, [@ARGV] );
}

# The options for Perl::Critic->new that perlcritic builds from its options.
# The profile is always named, as the client finds it when the command line
# names none.
# @param   opts    HashRef  the options of the command line, by name, without their dashes
# @param   client  App::fperlcritic::Client  the client that finds the profile
# @returns HashRef  the options, with their dashes
# @example my $critic = App::fperlcritic::Command::critic_options( { severity => 3 }, $client );
sub critic_options {
    my ( $opts, $client ) = @_;
    my %critic   = map { ( "-$_" => $opts->{$_} ) } grep { defined $opts->{$_} } @CRITIC_OPTIONS;
    my $severity = $opts->{severity} || ( List::Util::first { exists $opts->{$_} } @SEVERITY_NAMES ) || ( List::Util::first { exists $opts->{$_} } $LOWEST .. $HIGHEST );
    if ( exists $opts->{top} ) {
        $severity ||= $LOWEST;
        $critic{-top} ||= $TOP;
    }
    $critic{-severity} = $severity if $severity;
    $critic{-profile}  = exists $opts->{noprofile} ? q{} : $opts->{profile} // $client->profile;
    return \%critic;
}

# The bytes of a file.
# @param   file  Str  the path of the file
# @returns Str  what the file holds
# @throws  dies when the file cannot be read
# @example my $source = App::fperlcritic::Command::file_source('lib/Foo.pm');
sub file_source {
    my ($file) = @_;
    my $fh = IO::File->new( $file, '<' ) or die "Cannot read $file: $!\n";
    $fh->binmode;
    local $/ = undef;
    return $fh->getline // q{};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Command - Check files as perlcritic does, through fperlcritic-server when it listens

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use App::fperlcritic::Command ();
    exit App::fperlcritic::Command->run(@ARGV);

=head1 DESCRIPTION

F<fperlcritic> takes the command line of F<perlcritic>, and prints what
F<perlcritic> prints, with the same exit status.  When
L<fperlcritic-server|App::fperlcritic::Server> listens, the server checks
each file, and the program loads no part of Perl::Critic.  Otherwise the
program checks in its own process, as F<perlcritic> does, with the speedups
of L<App::fperlcritic>.  That is the cold check.

The program asks the server only for what the server can give exactly as
F<perlcritic> gives it.  For everything else, it runs the cold check:

=over

=item *

an option that the server does not take, such as C<--statistics>, C<--count>
or C<--list>, or an option whose value F<perlcritic> warns about,

=item *

output to a terminal, where F<perlcritic> colors the violations by default
and can start a pager,

=item *

a profile that selects no policies,

=item *

source on standard input, or a path that does not exist,

=item *

a server that does not listen, that cannot read a profile or parse a file, or
that answers with an error.

=back

The program asks the server about every file before it prints anything.  So
when the server cannot answer for one of them, the cold check prints the
whole report, and nothing is printed twice.

C<FPERLCRITIC_SOCKET> in the environment names the socket of the server.
Without it, the socket is the one that
L<App::fperlcritic::Client/default_socket> names.

=head1 METHODS

=head2 cold(argv)

Check the files of a command line in this process, as perlcritic does, with the speedups of this distribution.

=over 4

=item @argv

Str - each word of the command line, as perlcritic takes it

=back

Returns Int, the exit status of perlcritic.

    my $status = App::fperlcritic::Command->cold('lib/Foo.pm');

=head2 critic_options(opts, client)

The options for Perl::Critic->new that perlcritic builds from its options. The profile is always named, as the client finds it when the command line names none.

=over 4

=item opts

HashRef - the options of the command line, by name, without their dashes

=item client

InstanceOf["App::fperlcritic::Client"] - the client that finds the profile

=back

Returns HashRef, the options, with their dashes.

    my $critic = App::fperlcritic::Command::critic_options( { severity => 3 }, $client );

=head2 file_source(file)

The bytes of a file.

=over 4

=item file

Str - the path of the file

=back

Returns Str, what the file holds.

Dies when the file cannot be read.

    my $source = App::fperlcritic::Command::file_source('lib/Foo.pm');

=head2 run(argv)

Check the files of a command line of perlcritic, through the server when it can answer, and in this process when it cannot.

=over 4

=item @argv

Str - each word of the command line, as perlcritic takes it

=back

Returns Int, the exit status of perlcritic.

    exit App::fperlcritic::Command->run( '--severity', 3, 'lib' );

=head2 served(argv)

Check the files of a command line through the server, and print the report.

=over 4

=item @argv

Str - each word of the command line, as perlcritic takes it

=back

Returns Maybe[Int], the exit status of perlcritic, or undef when the server cannot answer for the command line.

Dies when the server cannot answer for a file.

    my $status = App::fperlcritic::Command->served('lib/Foo.pm');

=head2 served_options(argv)

The options and the paths of a command line, when the server can answer for every option and its value.

=over 4

=item @argv

Str - each word of the command line, as perlcritic takes it

=back

Returns a List object, a reference to the options by name, without their dashes, and a reference to the paths, or an empty list.

    my ( $opts, $paths ) = App::fperlcritic::Command::served_options( '-3', 'lib' );

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::fperlcritic|App::fperlcritic>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
