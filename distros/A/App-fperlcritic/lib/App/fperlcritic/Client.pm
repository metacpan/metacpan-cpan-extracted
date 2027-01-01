package App::fperlcritic::Client 0.006;

# ABSTRACT: Ask fperlcritic-server for a check, without loading Perl::Critic

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Cpanel::JSON::XS ();
use Cwd              ();
use File::Spec       ();
use IO::Socket::UNIX ();


# Where the socket of the server is by default.
# @returns Maybe[Str]  F<$XDG_RUNTIME_DIR/fperlcritic.sock>, or undef when C<XDG_RUNTIME_DIR> is not set
# @example my $path = App::fperlcritic::Client->default_socket;
sub default_socket {
    my $dir = $ENV{XDG_RUNTIME_DIR} or return;
    return File::Spec->catfile( $dir, 'fperlcritic.sock' );
}

# A client of the server at a socket.
# @param   path  Maybe[Str]  the path of the socket, by default C<FPERLCRITIC_SOCKET> from the environment, or C<default_socket>
# @returns App::fperlcritic::Client  the client
# @example my $client = App::fperlcritic::Client->new( path => '/bogus/fperlcritic.sock' );
sub new {
    my ( $class, %opts ) = @_;
    my $path = $opts{path} // $ENV{FPERLCRITIC_SOCKET} // $class->default_socket;
    return bless { path => $path }, $class;
}

# The path of the socket that the client connects to.
# @returns Maybe[Str]  the path, or undef when there is none
# @example my $path = $client->path;
sub path {
    my ($self) = @_;
    return $self->{path};
}

# The profile that perlcritic reads in a directory, found as
# Perl::Critic::UserProfile finds it: C<PERLCRITIC> from the environment, then
# F<.perlcriticrc> in the directory, then F<.perlcriticrc> in the home
# directory.
# @param   cwd  Maybe[Str]  the directory, by default the current directory
# @returns Str  the path of the profile, or the empty string for none
# @example my $profile = $client->profile('/bogus/checkout');
sub profile {
    my ( $self, $cwd ) = @_;
    return $ENV{PERLCRITIC} if exists $ENV{PERLCRITIC};
    my $here = File::Spec->catfile( $cwd // Cwd::getcwd(), '.perlcriticrc' );
    return $here if -e $here;
    my ($home) = <~>;
    my $there = defined $home ? File::Spec->catfile( $home, '.perlcriticrc' ) : undef;
    return $there if defined $there && -e $there;
    return q{};
}

# Ask the server to check a source.
# @param   source  Str  the bytes of the source, as UTF-8
# @param   cwd     Maybe[Str]  the directory that the check runs in, by default the current directory
# @param   file    Maybe[Str]  the name of the file that the source is
# @param   critic  Maybe[HashRef]  the options for Perl::Critic->new
# @param   format  Maybe[Str]  the format of each violation in the output
# @param   several_files  Maybe[Bool]  true when the caller checks more than one file
# @returns HashRef  the answer of the server, of type result
# @throws  dies when no server listens, or when the server answers with an error
# @example my $reply = $client->critique( source => $bytes, file => 'lib/Foo.pm' );
sub critique {
    my ( $self, %opts ) = @_;
    my $source  = delete $opts{source} // die "A source is required\n";
    my %request = ( %opts, type => 'critique', bytes => length $source, cwd => $opts{cwd} // Cwd::getcwd() );
    delete $request{$_} for grep { !defined $request{$_} } keys %request;
    return $self->_ask( \%request, $source, 'result' );
}

# Ask the server which files perlcritic checks for some paths.
# @param   paths  ArrayRef[Str]  files and directories, relative to the directory
# @param   cwd    Maybe[Str]  the directory, by default the current directory
# @returns ArrayRef[Str]  each path that is not a directory, and the Perl files under each directory
# @throws  dies when no server listens, or when the server answers with an error
# @example my $files = $client->perl_files( paths => [ 'lib', 'bin/foo' ] );
sub perl_files {
    my ( $self, %opts ) = @_;
    my $reply = $self->_ask( { type => 'files', cwd => $opts{cwd} // Cwd::getcwd(), paths => $opts{paths} }, q{}, 'files' );
    return $reply->{files};
}

# Send one request and read its answer.  A child of the server can exit after
# it accepts the connection and before it reads, when its parent stops it as
# a spare, so a request that gets no answer is sent once more.
sub _ask {
    my ( $self, $request, $source, $type ) = @_;
    my $path = $self->path // die "No socket for fperlcritic-server: XDG_RUNTIME_DIR is not set\n";
    local $SIG{PIPE} = 'IGNORE';
    my $json  = Cpanel::JSON::XS->new->canonical;
    my $bytes = $json->encode($request) . "\n" . $source;
    my $line  = _answer( $path, $bytes ) // _answer( $path, $bytes ) // die "fperlcritic-server at $path closed with no answer\n";
    my $reply = $json->decode($line);
    die "fperlcritic-server at $path did not answer with an object\n"                                         if ref $reply ne 'HASH';
    die "fperlcritic-server at $path answered with an error: " . ( $reply->{message} // 'no message' ) . "\n" if ( $reply->{type} // q{} ) ne $type;
    return $reply;
}

# The line that the server answers a request with, or undef when the server
# closes first.  The client keeps its side of the connection open for
# writing, because the server cancels a check at the end of the input from
# the client.
sub _answer {
    my ( $path, $bytes ) = @_;
    my $sock = IO::Socket::UNIX->new( Peer => $path ) or die "No fperlcritic-server listens on $path: $!\n";
    $sock->print($bytes) or return;
    return $sock->getline;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Client - Ask fperlcritic-server for a check, without loading Perl::Critic

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use App::fperlcritic::Client ();

    my $client = App::fperlcritic::Client->new;
    my $reply  = $client->critique(
        file   => 'lib/Foo.pm',
        source => "package Foo;\n1;\n",
        critic => { -profile => $client->profile, -severity => 3 },
    );
    print $reply->{output};

=head1 DESCRIPTION

A client of L<App::fperlcritic::Server>, which keeps Perl::Critic loaded.
This module loads no part of Perl::Critic, so a program that uses it starts
in a few milliseconds.  Each call connects to the server, sends one request,
and reads the answer, as L<App::fperlcritic::Server/THE PROTOCOL> says.

A call dies when no server listens, or when the server answers with an
error.  The caller can then check in its own process, with Perl::Critic, as
L<App::fperlcritic::Command> does.

The server has its own environment and its own home directory.  So the
client finds the profile in its own, with C<profile>, and names it in each
request.  Otherwise the server finds the profile that C<PERLCRITIC> names in
the environment of the server.

=head1 METHODS

=head2 critique(source, cwd)

Ask the server to check a source.

=over 4

=item source

Str - the bytes of the source, as UTF-8

=item cwd

Maybe[Str] - the directory that the check runs in, by default the current directory

=back

Returns HashRef, the answer of the server, of type result.

Dies when no server listens, or when the server answers with an error.

    my $reply = $client->critique( source => $bytes, file => 'lib/Foo.pm' );

=head2 default_socket

Where the socket of the server is by default.

Returns Maybe[Str], F<$XDG_RUNTIME_DIR/fperlcritic.sock>, or undef when C<XDG_RUNTIME_DIR> is not set.

    my $path = App::fperlcritic::Client->default_socket;

=head2 new(path)

A client of the server at a socket.

=over 4

=item path

Maybe[Str] - the path of the socket, by default C<FPERLCRITIC_SOCKET> from the environment, or C<default_socket>

=back

Returns a App::fperlcritic::Client object, the client.

    my $client = App::fperlcritic::Client->new( path => '/bogus/fperlcritic.sock' );

=head2 path

The path of the socket that the client connects to.

Returns Maybe[Str], the path, or undef when there is none.

    my $path = $client->path;

=head2 perl_files(cwd, paths)

Ask the server which files perlcritic checks for some paths.

=over 4

=item cwd

Maybe[Str] - the directory, by default the current directory

=item paths

ArrayRef[Str] - files and directories, relative to the directory

=back

Returns ArrayRef[Str], each path that is not a directory, and the Perl files under each directory.

Dies when no server listens, or when the server answers with an error.

    my $files = $client->perl_files( paths => [ 'lib', 'bin/foo' ] );

=head2 profile(cwd)

The profile that perlcritic reads in a directory, found as Perl::Critic::UserProfile finds it: C<PERLCRITIC> from the environment, then F<.perlcriticrc> in the directory, then F<.perlcriticrc> in the home directory.

=over 4

=item cwd

Maybe[Str] - the directory, by default the current directory

=back

Returns Str, the path of the profile, or the empty string for none.

    my $profile = $client->profile('/bogus/checkout');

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
